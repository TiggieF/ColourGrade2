"""Controlled lighting replay on the archived NASA/JPL-Caltech/ASU/MSSS Ingenuity excerpt.

Use prepare with the previously tagged BT.709 engineering copy and the archived
Apollo photograph. Fit control.json and shifted.json with --verify-reference-match
DIR --study-case FILE, using the respective control/ and shifted/ folders. Run
ArchivedLightingTests with THEMEGRADE_TEST_LIGHTING_MOTION set to this directory.
Then run score. This measures correction error against a clean graded control.
"""

import argparse
from fractions import Fraction
import hashlib
import json
from pathlib import Path
import subprocess

import numpy as np

SOURCE = "925845164c5805225ec558345490212173eb98d0eaff7af6a12272e76bfe85cb"
REFERENCE = "83a4a11f58dc1ef12162b009c7601704f01eb96bd235a491b420265f3684998e"
SIZE = (1280, 720)
N = 66
LUMA = np.array([0.2126, 0.7152, 0.0722])
# Regions are in the oriented 1280 x 720 source. Only the first drives correction.
METER = (256, 108, 320, 144)
TERRAIN = (768, 108, 832, 144)
# Centres of the previously archived visual checkpoints, on the 512 x 288 annotation grid.
FUSELAGE = {8: (250, 235), 10: (252, 222.5), 12: (253.5, 201.5), 16: (261.5, 136.5),
            20: (267.5, 56.5), 21: (268.5, 32.5), 22: (268.5, 20), 48: (259, 96.5),
            52: (254, 187.5), 56: (252, 236.5), 60: (252, 236.5)}
LIMITS = {"held_out_peak_ev": 0.10, "held_out_peak_channel_ratio_stops": 0.08,
          "minimum_coverage": 1, "moving_probe_peak_ev": 0.15}


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write(path, value):
    with path.open("x") as stream:
        json.dump(value, stream, allow_nan=False, indent=2)
        stream.write("\n")


def verify_movie(path, master=True):
    data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-show_entries",
        "stream=codec_name,profile,pix_fmt,width,height,color_space,color_transfer,color_primaries,"
        "color_range,time_base:frame=pts,duration", "-of", "json", str(path)]))
    video, = data["streams"]  # All inputs and outputs must remain silent.
    required = {"width": SIZE[0], "height": SIZE[1], "color_space": "bt709", "color_transfer": "bt709",
                "color_primaries": "bt709", "color_range": "tv"}
    if master:
        required.update(codec_name="prores", profile="HQ", pix_fmt="yuv422p10le")
    if not required.items() <= video.items():
        raise ValueError(f"Unexpected stream for {path}: {video}")
    scale = Fraction(video["time_base"])
    times = [(f["pts"] * scale, f["duration"] * scale) for f in data["frames"]]
    if times != [(i * Fraction(25, 168), Fraction(25, 168)) for i in range(N)]:
        raise ValueError(f"Presentation grid changed for {path}")
    return {"sha256": digest(path), "verified_intervals": len(times), "video": video}


def decode(path):
    command = ["ffmpeg", "-nostdin", "-v", "error", "-threads", "2", "-i", str(path),
               "-vf", "scale=in_range=tv:out_range=pc:in_color_matrix=bt709", "-fps_mode", "passthrough",
               "-pix_fmt", "rgb48le", "-f", "rawvideo", "pipe:1"]
    with subprocess.Popen(command, stdout=subprocess.PIPE) as reader:
        for _ in range(N):
            raw = reader.stdout.read(SIZE[0] * SIZE[1] * 6)
            yield (np.frombuffer(raw, "<u2").reshape(SIZE[1], SIZE[0], 3) / 65535) ** 2.4
        if reader.stdout.read() or reader.wait() != 0:
            raise ValueError(f"Decode failure for {path}")


def generate(source, destination, shifted):
    command = ["ffmpeg", "-nostdin", "-v", "error", "-n", "-f", "rawvideo", "-pixel_format", "rgb48le",
               "-video_size", "1280x720", "-framerate", "168/25", "-i", "pipe:0", "-vf",
               "scale=in_range=pc:out_range=tv:out_color_matrix=bt709,"
               "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
               "-movflags", "+write_colr", "-pix_fmt", "yuv422p10le", "-c:v", "prores_ks", "-profile:v", "hq",
               "-threads", "2", "-color_range", "tv", "-colorspace", "bt709", "-color_trc", "bt709",
               "-color_primaries", "bt709", "-bsf:v",
               "prores_metadata=color_primaries=bt709:color_trc=bt709:colorspace=bt709", str(destination)]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
        for i, rgb in enumerate(decode(source)):
            if shifted:
                amount = np.interp(i, [4, 18, 47, 61], [0, 1, 1, 0])
                gains = np.exp2(np.array([0.08, -0.03, -0.08]) * amount)
                rgb *= gains * np.exp2(-0.75 * amount) / (gains @ LUMA)
            if not np.isfinite(rgb).all() or rgb.max() > 1:
                raise ValueError("Unexpected clipping in a controlled input")
            encoder.stdin.write(np.rint(rgb ** (1 / 2.4) * 65535).astype("<u2").tobytes())
        encoder.stdin.close()
        if encoder.wait() != 0:
            raise ValueError("ProRes encoding failed")
    return verify_movie(destination)


def prepare(folder, source, reference):
    if digest(source) != SOURCE or digest(reference) != REFERENCE:
        raise ValueError("Expected the previously verified tagged excerpt and Apollo 17 photo")
    folder.mkdir(parents=True, exist_ok=False)
    inputs = {"archive": verify_movie(source, master=False), "reference_sha256": REFERENCE}
    for name in ["control", "shifted"]:
        movie = folder / f"{name}.mov"
        inputs[name] = generate(source, movie, name == "shifted")
        (folder / name).mkdir()
        write(folder / f"{name}.json", {
            "version": 1, "source": {"kind": "video", "path": movie.name, "sample_index": 0},
            "reference": {"kind": "photo", "path": str(reference.resolve())}, "strength": 1,
            "allowed_facets": ["contrast", "exposure", "highlight_softness", "palette", "saturation", "shadow_depth"]})
    write(folder / "inputs.json", {"scope": "Real motion with controlled synthetic exposure and white balance",
          "credit": "NASA/JPL-Caltech/ASU/MSSS, PIA24583", "profile": "Assumed limited-range BT.709",
          "limits": LIMITS, "inputs": inputs, "meter": METER, "held_out_terrain": TERRAIN,
          "fuselage_checkpoints": FUSELAGE, "illumination": {"samples": [4, 18, 47, 61],
          "ev": [0, -0.75, -0.75, 0], "peak_rgb_stops_before_luma_normalization": [0.08, -0.03, -0.08]}})


def observe(movie):
    measurements = []
    for i, rgb in enumerate(decode(movie)):
        rectangles = {"meter": METER, "held_out_terrain": TERRAIN}
        if i in FUSELAGE:
            cx, cy = (round(v * 2.5) for v in FUSELAGE[i])
            rectangles["moving_fuselage"] = (cx - 3, cy - 3, cx + 4, cy + 4)
        row = {}
        for name, (x, y, right, bottom) in rectangles.items():
            patch = rgb[y:bottom, x:right]
            if patch.min() <= 0 or patch.max() >= 1:
                raise ValueError(f"Clipped probe at {movie.name} {name} {i}")
            red, green, blue = patch.transpose(2, 0, 1)
            row[name] = np.log2([np.median(patch @ LUMA), np.median(red / green), np.median(blue / green)])
        measurements.append(row)
    return measurements


def compare(control, corrected):
    summary = {}
    for name in ("meter", "held_out_terrain", "moving_fuselage"):
        deltas = {i: after[name] - before[name] for i, (before, after) in
                  enumerate(zip(control, corrected, strict=True)) if name in before}
        values = np.abs(np.stack(list(deltas.values())))
        summary[name] = {"count": len(deltas), "peak_abs_ev": float(values[:, 0].max()),
                         "p95_abs_ev": float(np.quantile(values[:, 0], 0.95)),
                         "peak_abs_channel_ratio_stops": float(values[:, 1:].max()),
                         "errors_ev_redGreen_blueGreen": {i: v.tolist() for i, v in deltas.items()}}
        if len(deltas) == N:
            plateau = np.array([deltas[i][0] for i in range(18, 48)])
            summary[name]["hold_mean_ev"] = float(plateau.mean())
            summary[name]["hold_sd_ev"] = float(plateau.std())
    return summary


def score(folder):
    metadata = json.loads((folder / "inputs.json").read_text())
    if (metadata["limits"] != LIMITS or metadata["meter"] != list(METER)
            or metadata["held_out_terrain"] != list(TERRAIN)
            or metadata["fuselage_checkpoints"] != {str(i): list(p) for i, p in FUSELAGE.items()}):
        raise ValueError("The thresholds or measured regions changed since preparation")
    records, recipes, measurements = {}, {}, {}
    for name in ("control", "shifted", "adaptive"):
        root = folder / name if name == "adaptive" else folder / name / "enhanced"
        movie = root / "matched.mov"
        records[name] = verify_movie(movie)
        recipes[name] = json.loads((root / "recipe.json").read_text())
        records[name]["recipe_sha256"] = digest(root / "recipe.json")
        if name == "adaptive":
            receipt = json.loads((root / "receipt.json").read_text())
            if receipt["output_sha256"] != records[name]["sha256"] or receipt["frame_count"] != N:
                raise ValueError("Native adaptive receipt differs from exported movie")
        else:
            evidence = json.loads((root / "evidence.json").read_text())
            if (evidence["source_sha256"] != metadata["inputs"][name]["sha256"]
                    or digest(folder / f"{name}.mov") != evidence["source_sha256"]
                    or evidence["reference_sha256"] != REFERENCE or evidence["study_fit"]["outcome"] != "applied"
                    or evidence["recipe_sha256"] != records[name]["recipe_sha256"]
                    or evidence["study_fit"]["case_sha256"] != digest(folder / f"{name}.json")
                    or evidence["study_fit"]["source_sample_index"] != 0
                    or evidence["export_sha256"] != records[name]["sha256"]
                    or evidence["study_fit"]["worker_result_sha256"] != digest(root / "fit-result.json")):
                raise ValueError("Source, fit, recipe or export digest mismatch")
            records[name]["fit"] = evidence
        measurements[name] = observe(movie)
    if recipes["control"]["global_keyframes"] != recipes["shifted"]["global_keyframes"]:
        raise ValueError("The clean and shifted reference fits differ")
    original, = recipes["shifted"]["global_keyframes"]
    keys = recipes["adaptive"]["global_keyframes"]
    # The first key keeps the saved look. It may now start a ramp.
    if (not keys or any(keys[0][part] != original[part] for part in ("source_time", "ops"))
            or {**recipes["shifted"], "global_keyframes": keys} != recipes["adaptive"]):
        raise ValueError("Adaptation changed the anchor or a non-keyframe property")
    for key in keys:
        stamp = key["source_time"]
        index = Fraction(int(stamp["ticks"]), stamp["timescale"]) * Fraction(168, 25)
        if (index not in range(N) or key["interpolation"] not in ("hold", "linear")
                or key["ops"][2:] != original["ops"][2:]):
            raise ValueError("Adaptation changed creative controls or used a non-indexed key")
    corrections = json.loads((folder / "adaptive/corrections.json").read_text())
    if [point["index"] for point in corrections] != list(range(N)):
        raise ValueError("Missing or repeated corrections")
    coverage = sum(point["skipped"] is None for point in corrections) / N
    fixed = compare(measurements["control"], measurements["shifted"])
    adaptive = compare(measurements["control"], measurements["adaptive"])
    terrain = adaptive["held_out_terrain"]
    passed = (coverage >= LIMITS["minimum_coverage"]
              and terrain["peak_abs_ev"] <= LIMITS["held_out_peak_ev"]
              and terrain["peak_abs_channel_ratio_stops"] <= LIMITS["held_out_peak_channel_ratio_stops"]
              and adaptive["moving_fuselage"]["peak_abs_ev"] <= LIMITS["moving_probe_peak_ev"]
              and fixed["held_out_terrain"]["peak_abs_ev"] > LIMITS["held_out_peak_ev"])
    result = {"pass": passed, "scope": metadata["scope"], "credit": metadata["credit"],
              "adaptive_keyframes": len(keys), "inputs_sha256": digest(folder / "inputs.json"),
              "corrections_sha256": digest(folder / "adaptive/corrections.json"),
              "profile": metadata["profile"], "blind_judgements": 0,
              "limitations": ["No natural lighting transition or verified camera colour transform.",
                              "Samples are 25/168 seconds apart, so this says little about fast flicker.",
                              "Fuselage probes are coarse archived annotations. No subject tracker tested.",
                              "No face, skin, brand-colour or mixed-light conclusions."],
              "limits": LIMITS, "coverage": coverage, "limited": sum(point["limited"] for point in corrections),
              "outputs": records, "fixed_grade": fixed, "adapted_grade": adaptive}
    write(folder / "report.json", result)
    for name, measurement in (("fixed", fixed), ("adapted", adaptive)):
        for probe, metrics in measurement.items():
            print(name, probe, {key: value for key, value in metrics.items() if not key.startswith("errors_")})
    if not passed:
        raise SystemExit("Controlled lighting thresholds failed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(required=True, dest="mode")
    setup = modes.add_parser("prepare")
    setup.add_argument("folder", type=Path)
    setup.add_argument("source", type=Path)
    setup.add_argument("reference", type=Path)
    modes.add_parser("score").add_argument("folder", type=Path)
    args = parser.parse_args()
    if args.mode == "prepare":
        prepare(args.folder, args.source, args.reference)
    else:
        score(args.folder)
