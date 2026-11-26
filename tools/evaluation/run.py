"""Run or reproduce the TG-056 engineering report using local generated media."""

import argparse
from hashlib import sha256
from dataclasses import asdict
from datetime import datetime, timezone
from itertools import combinations, product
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
from themegrade_worker.contracts import SCHEMA, SRGB, WorkerError, canonical_digest, canonical_json
from themegrade_worker.images import srgb_decode, srgb_encode
from themegrade_worker.mask_track import MASK_U16, track_masks
from themegrade_worker.preference import FrozenEvidence, SEED, SourceContext, TrainingRow, extract_outcome, features
from themegrade_worker.preference_validation import validate_preference
from themegrade_worker.reference import fit
from themegrade_worker.retrieval import describe, retrieve

from fixtures import CADENCE, ENGINE, FACETS, FRAME_COUNT, HEIGHT, THEME, THEME_BOUNDS, THEME_VERSION, WIDTH
from fixtures import digest, freeze_split, generate, json_bytes, ops, time, uid, write
from metrics import binary_predictions, local_change, masks, temporal, workflow
from report import METHOD_IDS, evidence_inventory, regenerate, write_json

REFERENCE_STRENGTHS = (.55, .80, 1)
FIXED_LUT_EV = .30
LOCAL_EXPOSURE_EV = (.58, .26, .62, .34, .62, .28)
TEMPORAL_CURRENT_WEIGHT = .35


def no_cancel():
    pass


def capture(*command):
    return subprocess.run(command, check=True, text=True, capture_output=True).stdout.strip()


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
        return {"recipe": recipe_blob, "frames": rows}, pixels

    def make_lut(self):
        # Manually specified and frozen before fitting. No held-out shot influences this preset.
        coordinates = np.linspace(0, 1, 17)
        b, g, r = np.meshgrid(coordinates, coordinates, coordinates, indexing="ij")
        inputs = np.stack((r, g, b), axis=-1)
        vertices = srgb_encode(np.clip(srgb_decode(inputs) * (2 ** FIXED_LUT_EV), 0, 1)).astype("<f4")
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
        # This closer foreign-theme example would sort ahead by distance/ID if the scope filter failed.
        foreign_id = uid(0xE000)
        foreign = {"approved_example_id": foreign_id, "theme_id": uid(0xE001), "theme_version_id": THEME_VERSION,
                   "explicit_theme_approval": True, "revoked": False, "available": True, "descriptor": query}
        routed = retrieve({"query_descriptor": query, "examples": [*rows, foreign], "selected_example_id": None},
                          source.scope(directory_job), None, no_cancel)
        eligible = [row["approved_example_id"] for row in rows]
        if any(row["approved_example_id"] not in eligible for row in routed["examples"]):
            raise ValueError("Retrieval returned a foreign-theme or ineligible example")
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
        return candidates, eligible


def dot(weights, vector):
    return sum(weight * feature for weight, feature in zip(weights, vector, strict=True))


def oracle_rows(source, candidates):
    def exposure(candidate):
        return candidate["recipe"]["global_ops"][0]["params"]["ev"]

    rows = []
    for index, (a, b) in enumerate(combinations(candidates, 2)):
        errors = [abs(exposure(candidate) - source.oracle_ev) for candidate in (a, b)]
        # Equal exposure errors give the solver a tie, with the same half weight as a product tie.
        target = .5 if abs(errors[0] - errors[1]) <= 1e-12 else float(errors[0] < errors[1])
        weight = .5 if target == .5 else 1.0
        vector = tuple(x - y for x, y in zip(a["engine_feature_vector"], b["engine_feature_vector"], strict=True))
        rows.append((a, b, target, TrainingRow(uid(0xF4000 + 10 * source.number + index),
                     source.group, source.source["sha256"], vector, target, weight)))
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
    source_linear = [srgb_decode(frame[:, :, :3]) for frame in source.frames]
    pool_reference = []
    for index, strength in enumerate(REFERENCE_STRENGTHS):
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
        linear = [srgb_decode(frame[:, :, :3]) for frame in encoded]
        method_cases[label] = {**metadata, **data, "clipping": clipping(encoded, source),
                               "temporal": temporal(source_linear, linear, source)}
        return linear

    identity_pixels = render("B0", baseline, {"candidate_ids": [], "reference_ids": []})
    identity_error = float(np.max(np.abs(np.asarray(identity_pixels) - np.asarray(source_linear))))
    if identity_error > 2e-6:
        raise ValueError(f"B0 exceeded the analytic identity tolerance: {identity_error:g}")
    method_cases["B0"]["linear_identity_max_error"] = identity_error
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
    noisy = list(LOCAL_EXPOSURE_EV)
    smooth = []
    for index, ev in enumerate(noisy):
        reset = (not index or index in source.cuts or visible[index] != "visible" or visible[index - 1] != "visible")
        smooth.append(ev if reset else TEMPORAL_CURRENT_WEIGHT * ev + (1 - TEMPORAL_CURRENT_WEIGHT) * smooth[-1])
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
            "foreign_theme_retrieval_canaries_rejected": 1,
            "reference_candidates": pool_reference, "shared_candidates": pool, "eligible_reference_ids": eligible,
            "tracking": {"manifest_artifacts": manifests, "segments": tracker,
                         "corrected_control": "analytic ground-truth substitution, no human mask repair"}}


def reference_target(frame, ev):
    target = frame.copy()
    target[:, :, :3] = srgb_encode(np.clip(srgb_decode(frame[:, :, :3]) * 2 ** ev, 0, 1))
    return target


def experiment(root, renderer):
    import cv2

    renderer = renderer.resolve(strict=True)
    root.mkdir(parents=True, exist_ok=False)
    started = datetime.now(timezone.utc).isoformat()
    timer = perf_counter()
    evaluation = Evaluation(root, renderer)
    protocol = {
        "experiment_id": "tg-056-synthetic-engineering-v1",
        "seed": SEED, "source_profile": SRGB, "display_profile": SRGB, "backend": "cpu",
        "width": WIDTH, "height": HEIGHT, "frames_per_source": FRAME_COUNT, "frames_per_second": CADENCE,
        "reference_candidate_budget": 3, "foreign_theme_canary_per_candidate_pool": 1, "reference_fit_facets": FACETS, "structured_theme_bounds": THEME_BOUNDS,
        "theme_id": THEME, "theme_version_id": THEME_VERSION,
        "oracle": "Smaller absolute error to generated exposure wins, equal errors within 1e-12 EV tie",
        "retrieval_probability": "Bradley-Terry score based on negative retrieval distance / 0.1",
        "fixed_theme_lut_exposure_ev": FIXED_LUT_EV,
        "shared_reference_strengths": list(REFERENCE_STRENGTHS),
        "local_exposure_schedule": list(LOCAL_EXPOSURE_EV),
        "temporal_current_weight": TEMPORAL_CURRENT_WEIGHT,
        "primary_description": "Held-out fixture log loss, B4 vs B4-retrieval, lower is better",
        "uncertainty": "Exhaustive paired session-resampling percentile interval, descriptive for these fixtures only",
        "visual_rule": "First source with a B5 tracking loss and its first lost frame, else first source and frame 0",
        "human_budget_seconds": 180,
    }
    protocol_ref = write(root, "protocol/protocol.json", json_bytes(protocol))
    fixtures = list(generate(root))
    split_ref = freeze_split(root, fixtures)
    sources = [source for source, _ in fixtures]
    development = [source for source in sources if source.partition == "development"]
    evaluation_sources = [source for source in sources if source.partition == "test"]
    descriptors = {source.group: evaluation.describe(source) for source in sources}
    write_json(root, "protocol/source-descriptors.json", descriptors)
    targets = {}
    examples = []
    for source in development:
        example_id = uid(0xE0000 + source.number)
        target = reference_target(source.frames[0], source.oracle_ev)
        targets[example_id] = target
        examples.append({"reference_id": example_id, "source_group_id": source.group, "session_id": source.session,
                         "theme_id": THEME, "theme_version_id": THEME_VERSION, "origin": "generated fixture example",
                         "target": write(root, f"protocol/references/{example_id}.rgba", target.tobytes())})
    write_json(root, "protocol/development-references.json", examples)
    # Fix a shared reference from development data before either fit or held-out selection.
    manual_exposure_ev = .30
    manual_reference = reference_target(development[0].frames[0], manual_exposure_ev)
    manual_ref = write(root, f"protocol/references/{uid(0xE1000)}.rgba", manual_reference.tobytes())
    write_json(root, "protocol/shared-reference.json", {
        "reference_id": uid(0xE1000), "source_group_id": development[0].group,
        "session_id": development[0].session, "target_exposure_ev": manual_exposure_ev, "target": manual_ref,
    })
    lut_ref, lut = evaluation.make_lut()

    rows = []
    calibration_pools = []
    for source in sources:
        if source.partition == "test":
            continue
        pool, eligible = evaluation.route(source, development, descriptors, targets, 10)
        pairs = oracle_rows(source, pool)
        rows.extend(row for _, _, _, row in pairs)
        calibration_pools.append({"source_group_id": source.group, "session_id": source.session,
                                  "partition": source.partition, "eligible_reference_ids": eligible,
                                  "candidates": pool, "pairs": [asdict(row) for _, _, _, row in pairs]})
    write_json(root, "ranker/calibration-pools.json", calibration_pools)
    evidence = FrozenEvidence(THEME, THEME_VERSION, tuple(rows), (), ())
    ranked = validate_preference(evidence)
    splits = ranked.report.fit.split
    if set(splits.train_groups) != {source.group for source in development} or set(splits.validation_groups) != {
        source.group for source in sources if source.partition == "validation"
    }:
        raise ValueError("Solver fit and validation groups do not match the frozen session split")
    model = write(root, "ranker/model.json", ranked.model.artifact_bytes())
    validation = write(root, "ranker/validation.json", ranked.report.artifact_bytes())
    if ranked.report.activation_eligible or not ranked.report.reproducible or ranked.model.weights is None:
        raise ValueError(f"Fixture ranker violates the offline solver contract: {ranked.report.failures}")

    cases = []
    for source in evaluation_sources:
        try:
            pool, eligible = evaluation.route(source, development, descriptors, targets, 10)
            case = compare_case(evaluation, source, pool, eligible, ranked.model.weights, manual_reference, lut_ref, lut)
        except (OSError, ValueError, subprocess.SubprocessError, WorkerError) as error:
            message = str(error)
            if isinstance(error, subprocess.CalledProcessError):
                message = (error.stderr or "Native render command failed").strip()
            case = {"source_group_id": source.group, "session_id": source.session, "scenario": source.scenario,
                    "status": "failed", "reason": f"{type(error).__name__}: {message}"}
        cases.append(case)
    completed = [case for case in cases if case["status"] == "completed"]
    by_session = []
    all_pairs = []
    for case in completed:
        pairs = case["fixture_pairwise"]
        all_pairs.extend(pairs)
        model_metrics = binary_predictions([(p["model_probability_left"], p["oracle_target"]) for p in pairs])
        retrieval_metrics = binary_predictions([(p["retrieval_probability_left"], p["oracle_target"]) for p in pairs])
        delta = (model_metrics["log_loss"] - retrieval_metrics["log_loss"]
                 if model_metrics["decisive_pairs"] else None)
        by_session.append({"session_id": case["session_id"], "model": model_metrics, "retrieval": retrieval_metrics,
                           "log_loss_delta": delta})
    deltas = [row["log_loss_delta"] for row in by_session if row["log_loss_delta"] is not None]
    intervals = [sum(sample) / len(deltas) for sample in product(deltas, repeat=len(deltas))] if deltas else []
    uncertainty = np.quantile(intervals, [.025, .975]).tolist() if intervals else None
    summary = {}
    for label in METHOD_IDS:
        methods = [case["methods"][label] for case in completed]
        temporal_values = [m["temporal"]["edit_residual"] for m in methods]
        mask_values = [m["mask"]["mean_iou"] for m in methods if m.get("mask")]
        summary[label] = {"clips": len(methods), "frames": sum(len(m["frames"]) for m in methods),
                          "newly_clipped_pixels": sum(m["clipping"]["newly_clipped_pixels"] for m in methods),
                          "eligible_pixels": sum(m["clipping"]["source_eligible_pixels"] for m in methods),
                          "macro_edit_residual": float(np.mean(temporal_values)) if temporal_values else None,
                          "macro_mask_iou": float(np.mean(mask_values)) if mask_values else None}

    contact_sheet = None
    if completed:
        case = next((item for item in completed if item["methods"]["B5"]["mask"]["track_loss_events"]),
                    completed[0])
        losses = case["methods"]["B5"]["mask"]["frames"]
        index = next((row["sample_index"] for row in losses if row["lost"]), 0)
        tiles = []
        for label in METHOD_IDS:
            rgba = np.frombuffer(artifact_read(root, case["methods"][label]["frames"][index]),
                                 dtype="<f4").reshape(HEIGHT, WIDTH, 4)
            tile = cv2.resize(np.rint(rgba[:, :, [2, 1, 0]] * 255).astype("uint8"), (128, 128),
                              interpolation=cv2.INTER_NEAREST)
            tile = cv2.copyMakeBorder(tile, 0, 24, 0, 0, cv2.BORDER_CONSTANT)
            cv2.putText(tile, label, (4, 145), cv2.FONT_HERSHEY_SIMPLEX, .42, (255, 255, 255), 1, cv2.LINE_AA)
            tiles.append(tile)
        ok, png = cv2.imencode(".png", np.vstack([np.hstack(tiles[i:i + 3]) for i in range(0, 9, 3)]))
        if not ok:
            raise ValueError("Could not encode the example contact sheet")
        contact_sheet = {"source_group_id": case["source_group_id"], "sample_index": index,
                         "image": write(root, "example.png", png.tobytes())}

    library = ROOT / "tools/dev-requirements.lock"
    hardware = capture("sysctl", "-n", "machdep.cpu.brand_string") if platform.system() == "Darwin" else platform.machine()
    peak_rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    results = {
        "schema_version": SCHEMA, "experiment_id": protocol["experiment_id"], "protocol": protocol_ref,
        "split": split_ref, "split_counts": {key: sum(source.partition == key for source in sources)
                                            for key in ("development", "validation", "test")},
        "engine": ENGINE, "git_commit": capture("git", "-C", ROOT, "rev-parse", "HEAD"),
        "git_tracked_changes": bool(capture("git", "-C", ROOT, "status", "--porcelain", "--untracked-files=no")),
        "renderer_sha256": sha256(renderer.read_bytes()).hexdigest(), "python": platform.python_version(),
        "numpy": np.__version__, "opencv": cv2.__version__, "dependency_lock_sha256": digest(library.read_bytes()),
        "hardware": hardware, "os": platform.platform(), "started_utc": started,
        "finished_utc": datetime.now(timezone.utc).isoformat(),
        "performance": {"elapsed_seconds": perf_counter() - timer, "renderer_commands": len(evaluation.timings),
                        "renderer_wall_p50_ms": float(np.quantile(evaluation.timings, .5)),
                        "renderer_wall_p95_ms": float(np.quantile(evaluation.timings, .95)),
                        "python_peak_rss_bytes": peak_rss if platform.system() == "Darwin" else peak_rss * 1024,
                        "scope": "Sequential fresh CPU process per 64x64 render, including launch and fixture I/O. "
                                 "No thermal or power control and no separate GPU or export measurement."},
        "ranker": {"active": False, "activation_eligible": ranked.report.activation_eligible,
                   "failures": ranked.report.failures, "converged": ranked.report.fit.status == "converged",
                   "reproducible": ranked.report.reproducible, "coefficient_delta": ranked.report.max_coefficient_delta,
                   "model": model, "validation": validation,
                   "changed_held_out_selections": sum(
                       item["methods"]["B4"]["selected_candidate_id"] !=
                       item["methods"]["B4-retrieval"]["selected_candidate_id"] for item in completed),
                   "fixture_decisive_pairs": sum(p["oracle_target"] != .5 for p in all_pairs), "development_pairs": len(splits.train_groups) * 3,
                   "validation_pairs": len(splits.validation_groups) * 3,
                   "calibration_decisive_pairs": ranked.report.fit.decisive_comparisons,
                   "calibration_ties": len(rows) - ranked.report.fit.decisive_comparisons,
                   "held_out_model": binary_predictions([(p["model_probability_left"], p["oracle_target"]) for p in all_pairs]),
                   "held_out_retrieval": binary_predictions([(p["retrieval_probability_left"], p["oracle_target"]) for p in all_pairs]),
                   "paired_by_session": by_session, "log_loss_delta_interval": uncertainty},
        "human": workflow([], [], protocol["human_budget_seconds"]),
        "unrun": ["Real moving footage and manual mask repair", "User tasks and perceptual preferences",
                  "Personal preference activation or incremental benefit", "Generalisation to new users",
                  "Protected fixture validation for ranker activation", "Export/preview performance and editor round trip"],
        "references": {"fixed_lut": list(lut), "shared_reference": manual_ref},
        "cases": cases, "summary": summary, "representative_example": contact_sheet,
        "test_counts": {"started": len(cases), "completed": len(completed), "failed": len(cases) - len(completed)},
    }
    write_json(root, "results.json", results)
    write_json(root, "evidence.json", evidence_inventory(root))
    regenerate(root)
    return results["test_counts"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="mode", required=True)
    run = commands.add_parser("run", help="run the frozen generated fixture protocol into a new directory")
    run.add_argument("--renderer", type=Path, required=True)
    run.add_argument("--out", type=Path, required=True)
    report = commands.add_parser("report", help="verify evidence and regenerate the Markdown report")
    report.add_argument("directory", type=Path)
    options = parser.parse_args()
    if options.mode == "report":
        print(regenerate(options.directory.resolve()))
        return 0
    counts = experiment(options.out.resolve(), options.renderer)
    print(f"{counts['completed']}/{counts['started']} held-out cases complete. Report saved to {options.out.resolve() / 'report.md'}")
    return int(counts["failed"] != 0)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, WorkerError, subprocess.SubprocessError) as error:
        print(f"TG-056: {error}", file=sys.stderr)
        sys.exit(1)
