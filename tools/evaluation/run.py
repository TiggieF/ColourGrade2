"""Run or reproduce the TG-056 engineering report using local generated media."""

import argparse
from dataclasses import asdict
from datetime import datetime, timezone
from itertools import combinations
import json
from pathlib import Path
import platform
import resource
import subprocess
import sys
from time import perf_counter

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "services/analysis"))

import numpy as np
from themegrade_worker.artifacts import ArtifactAccess
from themegrade_worker.contracts import SCHEMA, SRGB, canonical_digest, canonical_json
from themegrade_worker.images import srgb_decode, srgb_encode
from themegrade_worker.mask_track import MASK_U16, track_masks
from themegrade_worker.preference import FrozenEvidence, SEED, SourceContext, TrainingRow, extract_outcome, features
from themegrade_worker.preference_validation import validate_preference
from themegrade_worker.reference import fit
from themegrade_worker.retrieval import describe, retrieve

from fixtures import CADENCE, ENGINE, FACETS, FRAME_COUNT, HEIGHT, THEME, THEME_BOUNDS, THEME_VERSION, WIDTH
from fixtures import digest, freeze_split, generate, json_bytes, ops, time, uid, validate_split, write
from metrics import binary_predictions, local_change, masks, temporal, workflow


def no_cancel():
    pass


def capture(*command):
    return subprocess.check_output(command, text=True).strip()


def artifact_read(root, entry):
    data = (root / entry["path"]).read_bytes()
    if len(data) != entry["bytes"] or digest(data) != entry["sha256"]:
        raise ValueError(f"Evidence digest or size mismatch for {entry['path']}")
    return data


class Evaluation:
    def __init__(self, root, renderer):
        self.root = root
        self.renderer = renderer
        self.staging = root / "worker"
        self.timings = []

    def stage(self, scope, items):
        relative = f"worker/{scope['job_id']}/{scope['attempt_id']}"
        refs = []
        for name, data, media_type, role in items:
            ref = write(self.root, f"{relative}/inputs/{name}", data)
            refs.append({"relative_path": f"inputs/{name}", "sha256": ref["sha256"],
                         "byte_length": str(ref["bytes"]), "media_type": media_type, "role": role})
        write(self.root, f"{relative}/capability.json", json_bytes(
            {"schema_version": SCHEMA, "readable_artifacts": refs, "writable_subtree": "outputs"}))
        attempt = self.root / relative
        (attempt / "outputs").mkdir()
        return ArtifactAccess(self.staging, scope), attempt, refs

    @staticmethod
    def image(ref, sample=None, source=None):
        result = {"artifact": ref, "width": WIDTH, "height": HEIGHT, "profile_id": SRGB,
                  "sample_encoding": "working_linear" if source else "encoded"}
        if sample is not None:
            result["source_time"] = time(sample)
        if source:
            result["linear_provenance"] = {"source_sha256": source.source["sha256"], "conversion_version": ENGINE,
                                           "source_time": time(sample)}
        return result

    @staticmethod
    def image_input(name, rgba, role):
        return name, rgba.tobytes(), "application/x-themegrade-rgbaf32le", role

    def describe(self, source):
        scope = source.scope(1)
        access, _, refs = self.stage(scope, [self.image_input("source.rgba", source.frames[0], "source")])
        return describe({"image": self.image(refs[0], 0)}, scope, access, no_cancel)["descriptor"]

    def fit(self, source, ref_id, target, strength, bounds, job):
        scope = source.scope(job)
        inputs = [self.image_input("source.rgba", source.frames[0], "source"),
                  self.image_input("target.rgba", target, "reference")]
        access, _, refs = self.stage(scope, inputs)
        recipe = source.recipe()
        payload = {"source_image": self.image(refs[0], 0), "reference_image": self.image(refs[1]),
                   "base_recipe": recipe, "base_recipe_digest": canonical_digest(recipe), "reference_id": ref_id,
                   "options": {"allowed_facets": FACETS, "strength": strength}, "fit_bounds": bounds,
                   "source_time": time(0), "global_lut_vertices": None}
        return fit(payload, scope, access, no_cancel)

    def render(self, source, recipe, label, *, samples=range(FRAME_COUNT), preclamp=False, lut=None, spatial=None):
        base = f"{source.prefix}/render/{label}"
        recipe_blob = write(self.root, f"{base}/recipe.json", canonical_json(recipe).encode())
        rows, pixels = [], []
        elapsed = []
        for sample in samples:
            input_path = self.root / f"{source.prefix}/frame-{sample}.rgba"
            if not input_path.exists():
                write(self.root, f"{source.prefix}/frame-{sample}.rgba", source.frames[sample].tobytes())
            output_relative = f"{base}/{sample}.rgba"
            output = self.root / output_relative
            command = [self.renderer, self.root / recipe_blob["path"], input_path,
                       str(WIDTH), str(HEIGHT), SRGB, SRGB, output,
                       "--source-time", str(sample), str(CADENCE)]
            if preclamp:
                command.append("--pre-clamp")
            if lut:
                if json.loads(artifact_read(self.root, lut[0]))["vertex_blob_sha256"] != lut[1]["sha256"]:
                    raise ValueError("LUT manifest does not pin its vertex blob")
                artifact_read(self.root, lut[1])
                command.extend(["--lut", lut[0]["sha256"], self.root / lut[1]["path"]])
            if spatial:
                plane, local_ev = spatial[sample]
                mask_path = write(self.root, f"{base}/{sample}.mask", plane.tobytes())["path"]
                local_ops = write(self.root, f"{base}/{sample}.ops.json", json_bytes(ops(local_ev)))["path"]
                command.extend(["--local-layer", self.root / local_ops, self.root / mask_path])
            started = perf_counter()
            diagnostics = json.loads(capture(*command))
            elapsed.append(1000 * (perf_counter() - started))
            data = output.read_bytes()
            rgba = np.frombuffer(data, dtype="<f4").reshape(HEIGHT, WIDTH, 4)
            finite = np.isfinite(rgba)
            nan = int(np.isnan(rgba).sum())
            infinite = int(np.isinf(rgba).sum())
            if not finite.all() or not np.array_equal(rgba[:, :, 3], source.frames[sample][:, :, 3]):
                raise ValueError("Nonfinite output or alpha changed for a generated opaque source")
            pixels.append(rgba)
            rows.append({"sample_index": sample, "path": output_relative, "sha256": digest(data),
                         "bytes": len(data), "diagnostics": diagnostics, "nan_channels": nan,
                         "infinite_channels": infinite})
        self.timings.extend(elapsed)
        return {"recipe": recipe_blob, "frames": rows, "timing_ms": elapsed}, pixels

    def make_lut(self):
        # Manually specified and frozen before fitting. No held-out shot influences this preset.
        coordinates = np.linspace(0, 1, 17)
        b, g, r = np.meshgrid(coordinates, coordinates, coordinates, indexing="ij")
        inputs = np.stack((r, g, b), axis=-1)
        vertices = srgb_encode(np.clip(srgb_decode(inputs) * (2 ** .30), 0, 1)).astype("<f4")
        vertex = write(self.root, "protocol/fixed-lut.rgb", vertices.tobytes())
        manifest = {"schema_version": SCHEMA, "artifact_type": "lut3d", "size": 17,
                    "input_domain": "srgb_encoded_v1", "output_domain": "srgb_encoded_v1",
                    "vertex_order": "r_fastest", "vertex_format": "rgb_float32le",
                    "source_file_sha256": None, "vertex_blob_sha256": vertex["sha256"]}
        record = write(self.root, "protocol/fixed-lut.json", canonical_json(manifest).encode())
        return {"sha256": record["sha256"], "size": 17, "strength": 1,
                "input_domain": "srgb_encoded_v1"}, (record, vertex)

    def track(self, source):
        # Split at a known hard cut before invoking the actual worker. Approval is never synthesized.
        planes, visibility, diagnostics, manifests = [], [], [], []
        edges = (0, *source.cuts, FRAME_COUNT)
        for segment, (start, end) in enumerate(zip(edges, edges[1:])):
            scope = source.scope(100 + segment)
            scope["source_range"] = {"start": time(start), "end": time(end)}
            segment_frames = []
            for index in range(start, end):
                rgba = source.frames[index].copy()
                rgba[:, :, :3] = srgb_decode(rgba[:, :, :3])
                segment_frames.append(self.image_input(f"frame-{index}.rgba", rgba, "preview"))
            anchor = source.truth[start].astype("<u2") * 65535
            access, attempt, refs = self.stage(
                scope, [*segment_frames, ("anchor.mask", anchor.tobytes(), MASK_U16, "mask")])
            rows = [{"sample_index": index, "pts": time(index), "duration": time(1),
                     "image": self.image(ref, index, source)} for index, ref in zip(
                         range(start, end), refs[:-1], strict=True)]
            payload = {"frames": rows, "frame_index_digest": source.frame_index["sha256"],
                       "orientation_transform_digest": source.orientation["sha256"],
                       "mask_track_id": uid(0xD0000 + source.number), "revision_id": uid(0xD1000 + 2 * source.number + segment),
                       "source_width": WIDTH, "source_height": HEIGHT, "width": WIDTH, "height": HEIGHT,
                       "feather_radius_px": 0, "tracker": {"adapter_id": "farneback_v1"},
                       "invisible_spans": [], "anchors": [{"sample_index": start, "review_event_id": None, "mask": refs[-1]}]}
            result = track_masks(payload, scope, access, no_cancel)
            ref = result["manifest"]
            manifest_path = attempt / ref["relative_path"]
            manifest_data = manifest_path.read_bytes()
            if digest(manifest_data) != ref["sha256"]:
                raise ValueError("Tracking manifest digest mismatch")
            manifest = json.loads(manifest_data)
            if (manifest["frame_index_digest"] != source.frame_index["sha256"]
                    or manifest["orientation_transform_digest"] != source.orientation["sha256"]
                    or manifest["source_media_digest"] != source.source["sha256"]):
                raise ValueError("Tracking source provenance mismatch")
            for index, row in zip(range(start, end), manifest["samples"], strict=True):
                if row["sample_index"] != index or row["pts"] != time(index):
                    raise ValueError("Worker sample does not correspond to the frozen frame index")
                verified = {}
                for key in ("mask_blob_sha256", "confidence_blob_sha256"):
                    expected = row[key]
                    data = (attempt / result["planes_directory"] / f"{expected}.u16le").read_bytes()
                    if digest(data) != expected or len(data) != 2 * WIDTH * HEIGHT:
                        raise ValueError("Tracking plane digest or extent mismatch")
                    verified[key] = data
                planes.append(np.frombuffer(verified["mask_blob_sha256"], dtype="<u2").reshape(HEIGHT, WIDTH))
                visibility.append(row["visibility_state"])
            manifests.append({"path": str(manifest_path.relative_to(self.root)), "sha256": ref["sha256"],
                              "bytes": len(manifest_data), "review_state": manifest["review_state"]})
            diagnostics.append({"review_spans": result["review_spans"], "tracker": result["tracker"]})
        return planes, visibility, manifests, diagnostics

    def route(self, source, dev, descriptors, targets, directory_job):
        rows = [{"approved_example_id": uid(0xE0000 + other.number), "theme_id": THEME,
                 "theme_version_id": THEME_VERSION, "explicit_theme_approval": True, "revoked": False,
                 "available": True, "descriptor": descriptors[other.group]} for other in dev if other.group != source.group]
        candidates = []
        query = descriptors[source.group]
        routed = retrieve({"query_descriptor": query, "examples": rows, "selected_example_id": None},
                          source.scope(directory_job), None, no_cancel)
        for index, entry in enumerate(routed["examples"]):
            ref_id = entry["approved_example_id"]
            fitted = self.fit(source, ref_id, targets[ref_id], 1, THEME_BOUNDS, directory_job + 1 + index)
            candidate_id = uid(0xF0000 + 10 * source.number + index)
            recipe = source.recipe(fitted["candidate_ops"])
            evidence, pixels = self.render(source, recipe, f"features-{index}", preclamp=True)
            vector = features(SourceContext.from_descriptor(query), extract_outcome([im[:, :, :3] for im in pixels]))
            candidates.append({"candidate_id": candidate_id, "reference_id": ref_id, "distance": entry["distance"],
                               "engine_feature_vector": list(vector), "fit": fitted, "render": evidence, "recipe": recipe})
        if len(candidates) != 3:
            raise ValueError("The frozen candidate budget is three")
        return candidates, [row["approved_example_id"] for row in rows]


def dot(weights, vector):
    return sum(weight * feature for weight, feature in zip(weights, vector, strict=True))


def oracle_rows(source, candidates):
    def exposure(candidate):
        return candidate["recipe"]["global_ops"][0]["params"]["ev"]

    rows = []
    for index, (a, b) in enumerate(combinations(candidates, 2)):
        errors = [abs(exposure(candidate) - source.oracle_ev) for candidate in (a, b)]
        # Fixture utility prefers distance to the generator's predeclared exposure target.
        # A deterministic candidate ID tie-break makes equal recipes a solver exercise.
        left = (errors[0], a["candidate_id"]) < (errors[1], b["candidate_id"])
        vector = tuple(x - y for x, y in zip(a["engine_feature_vector"], b["engine_feature_vector"], strict=True))
        rows.append((a, b, float(left), TrainingRow(uid(0xF4000 + 10 * source.number + index),
                     source.group, source.source["sha256"], vector, float(left), 1.0)))
    return rows


def clipping(outputs, source):
    # Newly clipped iff a channel crosses outer [0, 1] from an entirely in-domain source pixel.
    source_rgb = [frame[:, :, :3] for frame in source.frames]
    denom = sum(int(((item > 0) & (item < 1)).all(axis=2).sum()) for item in source_rgb)
    newly = 0
    for rgba, original in zip(outputs, source_rgb, strict=True):
        out = rgba[:, :, :3]
        newly += int((((out <= 0) | (out >= 1)).any(axis=2) & ((original > 0) & (original < 1)).all(axis=2)).sum())
    return {"newly_clipped_pixels": newly, "source_eligible_pixels": denom,
            "newly_clipped_fraction": newly / denom if denom else None}


def compare_case(evaluation, source, pool, eligible, weights, manual_reference, lut_ref, lut):
    baseline = source.recipe()
    candidates = [item["candidate_id"] for item in pool]
    scored = [dot(weights, item["engine_feature_vector"]) for item in pool]
    selected = max(range(len(pool)), key=lambda index: (scored[index], -index))
    method_cases = {}
    pool_reference = []
    for index, strength in enumerate((.55, .80, 1)):
        fitted = evaluation.fit(source, uid(0xE1000), manual_reference, strength, {}, 41 + index)
        recipe = source.recipe(fitted["candidate_ops"])
        candidate_id = uid(0xF2000 + 10 * source.number + index)
        evidence, _ = evaluation.render(source, recipe, f"reference-candidate-{index}", preclamp=True)
        pool_reference.append({"candidate_id": candidate_id, "strength": strength, "fit": fitted,
                               "render": evidence, "recipe": recipe})
    best = min(pool_reference, key=lambda candidate: (candidate["fit"]["final_objective"], candidate["candidate_id"]))
    local_ref = pool[selected]["recipe"]

    def render(label, recipe, metadata, *, params=None):
        data, encoded = evaluation.render(source, recipe, label, **(params or {}))
        source_linear = [srgb_decode(frame[:, :, :3]) for frame in source.frames]
        linear = [srgb_decode(frame[:, :, :3]) for frame in encoded]
        method_cases[label] = {**metadata, **data, "clipping": clipping(encoded, source),
                               "temporal": temporal(source_linear, linear, source)}
        return linear

    render("B0", baseline, {"candidate_ids": [], "reference_ids": []})
    render("B1", source.recipe(lut=lut_ref), {"candidate_ids": [], "reference_ids": [], "fixed_lut": list(lut)},
           params={"lut": lut})
    render("B2", best["recipe"], {"candidate_ids": [item["candidate_id"] for item in pool_reference],
                                  "selected_candidate_id": best["candidate_id"], "reference_ids": [uid(0xE1000)]})
    shared_pool = {"candidate_ids": candidates, "reference_ids": [item["reference_id"] for item in pool]}
    render("B3", pool[0]["recipe"], {**shared_pool, "selected_candidate_id": candidates[0],
                                     "selection": "deterministic structured-memory reference routing"})
    render("B4-retrieval", pool[0]["recipe"], {**shared_pool, "selected_candidate_id": candidates[0],
                                               "selection": "minimum retrieval distance"})
    global_pixels = render("B4", local_ref, {**shared_pool, "selected_candidate_id": candidates[selected],
                                            "candidate_scores": scored, "selection": "offline fixture model only"})

    tracked, visible, manifests, tracker = evaluation.track(source)
    corrected = [plane.astype("<u2") * 65535 for plane in source.truth]
    corrected_visible = ["visible" if plane.any() else "invisible" for plane in source.truth]
    # Controlled correction demand perturbed by a declared workbench schedule. Use exactly the same tracking
    # buffers for the temporal ablation, and reset the filter at cuts and on tracker-reported invisibility.
    noisy = [.58, .26, .62, .34, .62, .28]
    smooth = []
    for index, ev in enumerate(noisy):
        reset = (not index or index in source.cuts or visible[index] != "visible" or visible[index - 1] != "visible")
        smooth.append(ev if reset else .35 * ev + .65 * smooth[-1])
    for label, planes, visibility, exposure in (("B5", tracked, visible, smooth),
                                                 ("B5-no-temporal", tracked, visible, noisy),
                                                 ("B5-corrected", corrected, corrected_visible, smooth)):
        local = render(label, local_ref, {**shared_pool, "selected_candidate_id": candidates[selected],
                                          "mask_sha256": [digest(plane.tobytes()) for plane in planes],
                                          "local_exposure_ev": exposure},
                       params={"spatial": list(zip(planes, exposure, strict=True))})
        mask_metrics = masks(planes, source.truth, visibility)
        mask_metrics["track_loss_events_per_minute_of_fixture"] = (
            mask_metrics["track_loss_events"] / (FRAME_COUNT / CADENCE / 60))
        method_cases[label]["mask"] = mask_metrics
        method_cases[label]["local_change"] = local_change(local, global_pixels, source.truth)

    pairs = []
    for a, b, target, row in oracle_rows(source, pool):
        score = dot(weights, row.difference)
        pairs.append({"left": a["candidate_id"], "right": b["candidate_id"], "oracle_target": target,
                      "model_probability_left": float(1 / (1 + np.exp(-score))),
                      "retrieval_probability_left": float(1 / (1 + np.exp(-(b["distance"] - a["distance"]) / .1)))})
    return {"source_group_id": source.group, "session_id": source.session, "scenario": source.scenario,
            "status": "completed", "frame_count": FRAME_COUNT, "methods": method_cases, "fixture_pairwise": pairs,
            "reference_candidates": pool_reference, "shared_candidates": pool, "eligible_reference_ids": eligible,
            "tracking": {"manifest_artifacts": manifests, "segments": tracker,
                         "corrected_control": "analytic ground-truth substitution, no human mask repair"}}
