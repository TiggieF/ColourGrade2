"""Measure Match Look against known exposure, with optional paired-region checks."""

import argparse
from fractions import Fraction
from hashlib import file_digest, sha256
import json
from pathlib import Path
import subprocess

import numpy as np

from run import Evaluation, no_cancel
from fixtures import ENGINE, SCHEMA, SRGB, json_bytes, ops, uid, write
from themegrade_worker.contracts import BT1886, canonical_digest
from themegrade_worker.reference import LOOK_FIT_VERSION, fit


EXPOSURE_EV = -0.5
CLEAN_TOLERANCE_EV = 0.15
CONDITIONS = ("aligned", "unrelated_bright_band")
METHODS = ("baseline", "enhanced")
PAIRED_METHOD = "enhanced_paired_regions"
PAIRED_BOUNDS = [0, 250_000, 1_000_000, 1_000_000]
MEDIA_TYPE = "application/x-themegrade-rgbaf32le"
LUMA = np.array([0.2126, 0.7152, 0.0722])


def call(*command):
    return subprocess.run(command, check=True, capture_output=True).stdout


def read_media(path, movie):
    entries = "stream=width,height,time_base:frame=best_effort_timestamp" if movie else "stream=width,height"
    probe = json.loads(call("ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", entries,
                            "-of", "json", str(path)))
    stream = probe["streams"][0]
    width, height = stream["width"], stream["height"]
    target_width = 160
    target_height = max(2, round(target_width * height / width / 2) * 2)
    presentation_times = [None]
    filters = []
    if movie:
        frames = probe["frames"]
        indices = sorted({round((len(frames) - 1) * i / 3) for i in range(4)})
        base = Fraction(stream["time_base"])
        presentation_times = [int(frames[index]["best_effort_timestamp"]) * base for index in indices]
        filters.append("select=" + "+".join(f"eq(n\\,{index})" for index in indices))
    else:
        indices = [0]
    filters.append(f"scale={target_width}:{target_height}:flags=area,format=rgb48le")
    raw = call("ffmpeg", "-v", "error", "-nostdin", "-i", str(path), "-map", "0:v:0", "-vf", ",".join(filters),
               "-frames:v", str(len(indices)), "-fps_mode", "passthrough", "-f", "rawvideo", "pipe:1")
    rgb = np.frombuffer(raw, dtype="<u2").reshape((len(indices), target_height, target_width, 3)) / 65535
    linear = rgb**2.4 if movie else np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055)**2.4)
    return zip(indices, presentation_times, linear, strict=True)


def rational(value):
    return None if value is None else {"ticks": str(value.numerator), "timescale": value.denominator}


def image_bytes(rgb):
    return np.concatenate((rgb, np.ones_like(rgb[:, :, :1])), axis=-1).astype("<f4").tobytes()


def synthetic_stills():
    """Use independently constructed tonal zones of different shapes and distributions."""
    y, x = np.mgrid[0:96, 0:128] / np.array([96, 128])[:, None, None]
    interior = (0.07 + 0.19 * x + 0.035 * y)[..., None] * [1.3, 1, 0.8]
    interior[(x > 0.72) & (y > 0.13) & (y < 0.56)] += [0.25, 0.23, 0.20]
    portrait = (0.055 + 0.08 * x + 0.035 * y)[..., None] * [0.8, 0.92, 1.15]
    face = ((x - 0.56) / 0.22)**2 + ((y - 0.53) / 0.31)**2 < 1
    portrait[face] += (0.15 + 0.18 * x[face, None]) * [1.15, 0.85, 0.65]
    outdoor = np.where(
        (y < 0.40 + 0.1 * x)[..., None],
        (0.33 + 0.20 * y)[..., None] * [0.8, 1, 1.45],
        (0.075 + 0.25 * x + 0.025 * y)[..., None] * [1, 1.15, 0.65],
    )
    return (("warm_interior", interior), ("portrait_lighting", portrait), ("outdoor_sky", outdoor))


def evaluate_frame(evaluation, ordinal, source, source_digest, presentation_time, profile, methods=METHODS):
    source_id, clip = uid(ordinal + 10_000), uid(ordinal + 20_000)
    desired = source * 2**EXPOSURE_EV
    clean_luma = desired @ LUMA
    height, width = source.shape[:2]
    recipe = {
        "schema_version": SCHEMA, "engine_version": ENGINE, "source_asset_id": source_id, "clip_instance_id": clip,
        "input_profile_id": profile, "working_space_id": "linear_rec709_d65", "output_profile_id": profile,
        "global_ops": ops(0), "global_keyframes": [], "global_lut": None, "local_layers": [], "appearance_locks": [],
    }
    results = {}
    for condition_index, condition in enumerate(CONDITIONS):
        reference = desired.copy()
        if condition == "unrelated_bright_band":
            reference[:height // 4] = [0.35, 0.58, 0.78]
        fits = {}
        for method_index, method in enumerate(methods):
            number = (ordinal * len(CONDITIONS) + condition_index) * len(methods) + method_index
            scope = {"job_id": uid(number + 30_000), "attempt_id": uid(number + 40_000), "source_asset_id": source_id,
                     "clip_instance_id": clip, "source_sha256": source_digest, "source_range": None}
            access, attempt, (source_input, reference_input) = evaluation.stage(scope, [
                ("source.rgba", image_bytes(source), MEDIA_TYPE, "source"),
                ("reference.rgba", image_bytes(reference), MEDIA_TYPE, "reference"),
            ])
            image = {"width": width, "height": height, "profile_id": profile, "sample_encoding": "working_linear"}
            derivative = {"source_sha256": source_digest, "conversion_version": ENGINE,
                          "source_time": rational(presentation_time)}
            request = {
                "source_image": image | {"artifact": source_input, "source_time": rational(presentation_time),
                                         "linear_provenance": derivative},
                "reference_image": image | {"artifact": reference_input, "linear_provenance": derivative},
                "base_recipe": recipe, "base_recipe_digest": canonical_digest(recipe),
                "reference_id": uid(condition_index + 50_000 + ordinal * 2),
                "options": {"allowed_facets": ["exposure"], "strength": 1}, "fit_bounds": {},
                "source_time": rational(presentation_time or Fraction(0)), "global_lut_vertices": None,
            }
            # A reference frame's provenance does not inherit the source input's presentation binding.
            request["reference_image"]["linear_provenance"] = derivative | {"source_time": None}
            if method != "baseline":
                request["fit_version"] = LOOK_FIT_VERSION
            if method == PAIRED_METHOD:
                request["paired_regions"] = {
                    "source": {"image_sha256": source_input["sha256"], "bounds_ppm": PAIRED_BOUNDS},
                    "reference": {"image_sha256": reference_input["sha256"], "bounds_ppm": PAIRED_BOUNDS},
                }
            result = fit(request, scope, access, no_cancel)
            if (method == PAIRED_METHOD
                    and result.get("paired_regions_sha256") != canonical_digest(request["paired_regions"])):
                raise ValueError("The fitter result does not bind the evaluated regions.")
            if result["candidate_ops"][1:] != recipe["global_ops"][1:]:
                raise ValueError("An exposure-only fit changed an unselected operation.")
            record = write(evaluation.root, f"{attempt.relative_to(evaluation.root)}/result.json", json_bytes(result))
            ev = result["candidate_ops"][0]["params"]["ev"]
            rendered = (source * 2**ev).clip(0, 1)
            fits[method] = {"exposure_ev": ev, "absolute_error_ev": abs(ev - EXPOSURE_EV),
                            "linear_luma_mae_to_aligned_target": float(np.mean(np.abs(rendered @ LUMA - clean_luma))),
                            "candidate_clipped_fraction": result["diagnostics"]["final"]["pre_clamp_clipped_pixel_fraction"],
                            "fit_status": result.get("fit_status"), "worker_result": record}
        results[condition] = fits
    if PAIRED_METHOD in methods:
        aligned, perturbed = (results[condition][PAIRED_METHOD] for condition in CONDITIONS)
        if any(aligned[key] != perturbed[key] for key in aligned if key != "worker_result"):
            raise ValueError("Changing pixels outside the selected regions changed the paired fit.")
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--photo", type=Path, action="append", required=True)
    parser.add_argument("--video", type=Path, action="append", required=True)
    parser.add_argument("--paired-regions", action="store_true",
                        help="Also evaluate the unchanged lower three quarters and synthetic stills.")
    parser.add_argument("--out", type=Path, required=True)
    options = parser.parse_args()
    root = options.out.resolve()
    root.mkdir()
    evaluation = Evaluation(root, renderer=None)
    rows = []
    methods = (*METHODS, PAIRED_METHOD) if options.paired_regions else METHODS
    for kind, paths in (("photo", options.photo), ("video", options.video)):
        for path in paths:
            with path.open("rb") as stream:
                source_digest = file_digest(stream, "sha256").hexdigest()
            for index, presentation_time, pixels in read_media(path, movie=kind == "video"):
                rows.append({"media_kind": kind, "input": str(path.resolve()), "input_sha256": source_digest,
                             "sample_index": index, "sample_time": rational(presentation_time),
                             "proxy_width": pixels.shape[1], "proxy_height": pixels.shape[0],
                             "conditions": evaluate_frame(evaluation, len(rows), pixels, source_digest, presentation_time,
                                                          BT1886 if kind == "video" else SRGB, methods)})
    if options.paired_regions:
        for name, pixels in synthetic_stills():
            source_digest = sha256(image_bytes(pixels)).hexdigest()
            rows.append({"media_kind": "synthetic_still", "input": name, "input_sha256": source_digest,
                         "sample_index": 0, "sample_time": None, "proxy_width": pixels.shape[1],
                         "proxy_height": pixels.shape[0], "conditions": evaluate_frame(
                             evaluation, len(rows), pixels, source_digest, None, SRGB, methods)})
    summary = {}
    for kind in dict.fromkeys(row["media_kind"] for row in rows):
        selected = [row for row in rows if row["media_kind"] == kind]
        summary[kind] = {condition: {method: {
            "median_absolute_error_ev": float(np.median([row["conditions"][condition][method]["absolute_error_ev"]
                                                         for row in selected])),
            "within_tolerance": sum(row["conditions"][condition][method]["absolute_error_ev"] <= CLEAN_TOLERANCE_EV
                                    for row in selected),
            "sample_count": len(selected),
        } for method in methods} for condition in CONDITIONS}
    report = {"scope": "engineering_known_exposure", "target_exposure_ev": EXPOSURE_EV,
              "clean_tolerance_ev": CLEAN_TOLERANCE_EV, "judgments": 0,
              "decode": "FFmpeg rgb48le, area-resized to 160 pixels wide; sRGB photo and BT.1886 video decode",
              "reference_perturbation": "Replace the upper quarter with linear RGB [0.35, 0.58, 0.78]",
              "worker_commit": call("git", "rev-parse", "HEAD").decode().strip(),
              "ffmpeg_version": call("ffmpeg", "-version").decode().splitlines()[0],
              "summary": summary, "samples": rows}
    if options.paired_regions:
        report["paired_regions"] = {
            "bounds_ppm": PAIRED_BOUNDS,
            "selection": "Use the known unchanged lower three quarters of both inputs.",
            "synthetic_stills": "Linear RGB tonal zones constructed by synthetic_stills.",
        }
    write(root, "report.json", json.dumps(report, indent=2, sort_keys=True, allow_nan=False).encode() + b"\n")
    print(root / "report.json")


if __name__ == "__main__":
    main()
