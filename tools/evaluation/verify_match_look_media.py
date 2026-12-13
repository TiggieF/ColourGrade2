"""Run both packaged Match Look fitters against tagged high-depth media."""

import argparse
from fractions import Fraction
import json
from pathlib import Path
import re
import struct
import subprocess
import sys

import numpy as np

from match_look import hash_file, prepare, require
from match_look_review import reference_object


COLOR_FIELDS = ("color_primaries", "color_transfer", "color_space")
BAR_X = (14, 24, 34, 44, 54)
BAR_Y = 16
PAIRINGS = ("photo-with-photo", "photo-with-video", "video-with-photo", "video-with-video")


def command(args, timeout=60):
    return subprocess.check_output(args, timeout=timeout)


def make_video(root, role, size, rate, interval, rotation):
    base = root / f"{role}-unrotated.mov"
    target = root / f"{role}.mov"
    filters = ["hue=h=36:s=.6", "eq=brightness=.12"] if role == "Reference" else []
    filters.append("drawbox=x=8:y=8:w=53:h=17:color=black:t=fill")
    filters.append("drawbox=x=8:y=22:w=53:h=3:color=white:t=fill")
    for bit, x in enumerate(BAR_X):
        filters.append(f"drawbox=x={x - 3}:y=11:w=6:h=11:color=white:t=fill:enable='bitand(n,{1 << bit})'")
    filters.append(f"setpts='PTS+floor(N/{interval})'")
    args = ["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", f"testsrc2=s={size}:r={rate}:d=1"]
    if role == "Source":
        args.extend(["-f", "lavfi", "-i", "aevalsrc=0.21*sin(2*PI*351*t)|0.15*sin(2*PI*823*t):s=48000:d=1.29166666667"])
    command(args + ["-vf", ",".join(filters), "-fps_mode", "passthrough", "-c:v", "prores_ks", "-profile:v",
                    "3" if role == "Source" else "2", "-pix_fmt", "yuv422p10le", "-c:a", "pcm_s24le", base])
    command(["ffmpeg", "-nostdin", "-v", "error", "-display_rotation", str(rotation), "-i", base,
             "-map", "0:v", "-map", "0:a?", "-c", "copy", "-bsf:v",
             "prores_metadata=color_primaries=bt709:color_trc=bt709:colorspace=bt709",
             "-colorspace", "bt709", "-color_trc", "bt709", "-color_primaries", "bt709", "-color_range", "tv",
             "-movflags", "+write_colr", target])
    return target


def probe_video(path):
    probe = json.loads(command(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_frames",
                                "-show_entries", "frame=pts,duration:stream=codec_name,profile,pix_fmt,width,height,"
                                "color_range,color_primaries,color_transfer,color_space,time_base:stream_side_data=rotation",
                                "-of", "json", path]))
    stream, = probe["streams"]
    scale = Fraction(stream["time_base"])
    intervals = [(int(frame["pts"]) * scale, int(frame["duration"]) * scale) for frame in probe["frames"]]
    return stream, intervals


def decode(path, pix_fmt):
    return command(["ffmpeg", "-nostdin", "-v", "error", "-i", path, "-map", "0:v:0", "-fps_mode", "passthrough",
                    "-c:v", "rawvideo", "-threads", "1", "-pix_fmt", pix_fmt, "-f", "rawvideo", "-"])


def stereo_pcm(path, expected_duration):
    probe = json.loads(command(["ffprobe", "-v", "error", "-select_streams", "a", "-show_streams",
                                "-show_entries", "stream=codec_name,channels,sample_rate,time_base,start_pts,duration_ts",
                                "-of", "json", path]))
    stream, = probe["streams"]
    require((stream["codec_name"], stream["channels"], stream["sample_rate"]) == ("pcm_s24le", 2, "48000") and
            stream["start_pts"] == 0 and stream["duration_ts"] * Fraction(stream["time_base"]) == expected_duration,
            f"Unexpected PCM format, start or duration in {path}.")
    return command(["ffmpeg", "-nostdin", "-v", "error", "-i", path, "-map", "0:a:0",
                    "-acodec", "pcm_s24le", "-f", "s24le", "-"])


def png_pixels(path, expected_size):
    signature, size, chunk, width, height, depth, kind = struct.unpack(">8sI4sIIBB", path.read_bytes()[:26])
    require((signature, size, chunk, (width, height), depth, kind) ==
            (b"\x89PNG\r\n\x1a\n", 13, b"IHDR", expected_size, 16, 6), f"Unexpected PNG geometry or type in {path}.")
    profile = command(["sips", "-g", "profile", path]).decode()
    require(re.search(r"profile: .*srgb", profile, re.IGNORECASE), f"No sRGB profile in {path}.")
    return np.frombuffer(decode(path, "rgba64le"), dtype="<u2").reshape(height, width, 4)


def picture_codes(grayscale, coded_width, coded_height, rotation):
    if rotation == 90:
        coords = [(coded_width - 1 - x, BAR_Y) for x in BAR_X]
        off, on = (coded_width - 1 - BAR_X[0], BAR_Y - 7), (coded_width - 1 - BAR_X[-1], BAR_Y + 7)
    else:
        coords = [(x, coded_height - 1 - BAR_Y) for x in BAR_X]
        off, on = (BAR_X[0], coded_height - 1 - (BAR_Y - 7)), (BAR_X[-1], coded_height - 1 - (BAR_Y + 7))
    # The fixed strip has black at the top and white at the bottom.
    dark = grayscale[:, off[0], off[1]].astype(np.float64)
    light = grayscale[:, on[0], on[1]].astype(np.float64)
    require(np.all(light - dark >= 30), "Picture code orientation or contrast anchor is wrong.")
    threshold = (dark + light) / 2
    return sum((grayscale[:, y, x] > threshold).astype(np.uint8) << bit for bit, (y, x) in enumerate(coords)).tolist()


def fixture_case(root, kind, direction, source_still, reference_still, source_video, reference_video):
    name = f"{kind}-with-{direction}"
    return {"task_id": name, "source_group": kind, "creator_id": "format-fixtures", "session_id": kind,
            "partition": "development", "source_kind": kind, "reference_kind": direction,
            "brief": {"match": "Apply the selected fixture look", "preserve": "Geometry, alpha and source audio"},
            "source": str(source_still if kind == "photo" else source_video),
            "reference": str(reference_still if direction == "photo" else reference_video),
            "baseline": str(root / "baseline" / name), "enhanced": str(root / "enhanced" / name)}


def verify_unknown_profile_refusal(root, executable, source_still, reference_still, source_video, reference_video):
    unknown = root / "Unknown Profile.mov"
    command(["ffmpeg", "-nostdin", "-v", "error", "-i", reference_video, "-map", "0:v", "-c", "copy", "-bsf:v",
             "prores_metadata=color_primaries=unknown:color_trc=unknown:colorspace=unknown",
             "-color_primaries", "unknown", "-color_trc", "unknown", "-colorspace", "unknown",
             "-movflags", "+write_colr", unknown])
    stream, _ = probe_video(unknown)
    require(stream["codec_name"] == "prores" and any(stream.get(field) != "bt709" for field in COLOR_FIELDS),
            "The refusal fixture must be ProRes without a verified Rec.709 colour profile.")
    refusal = root / "refusal"
    refusal.mkdir()
    result = subprocess.run([executable, "--verify-reference-match", refusal, source_still, reference_still,
                             source_video, unknown], timeout=60, capture_output=True)
    (root / "refusal.log").write_bytes(result.stdout + result.stderr)
    require(result.returncode != 0 and b"Use verified SDR Rec.709 video" in result.stderr and
            not (refusal / "photo-with-video/matched.png").exists(), "The unknown-profile reference was not refused.")
    return hash_file(unknown)


def verify_single_case_pairs(root, executable, photo, source_video, reference_video, source_times, reference_times,
                             manifest, build, editable_follow_up):
    specs = [
        ("identity-photo", {"kind": "photo", "path": photo.name}, {"kind": "photo", "path": photo.name},
         ["exposure"], "kept_base"),
        ("selected-video-frames", {"kind": "video", "path": source_video.name, "sample_index": 11},
         {"kind": "video", "path": reference_video.name, "sample_index": 4}, ["exposure", "contrast"], "applied"),
    ]
    cases, results = [], []
    for name, source, reference, facets, outcome in specs:
        request_path = root / f"{name}.json"
        request = {"version": 1, "source": source, "reference": reference, "allowed_facets": facets, "strength": 1}
        if editable_follow_up:
            request["editable_follow_up"] = True
        request_path.write_text(json.dumps(request) + "\n")
        output = root / name
        output.mkdir()
        with (root / f"{name}.log").open("wb") as log:
            subprocess.run([executable, "--verify-reference-match", output, "--study-case", request_path],
                           check=True, timeout=180, stdout=log, stderr=subprocess.STDOUT)
        require(hash_file(output / "case-request.json") == hash_file(request_path),
                f"{name}: completed pair did not retain the exact request.")
        exports, starters = {}, {}
        for method in ("baseline", "enhanced"):
            evidence = json.loads((output / method / "evidence.json").read_bytes())
            receipt = evidence["study_fit"]
            require(evidence["build_info"] == build and receipt["outcome"] == outcome
                    and receipt["options"] == {"allowed_facets": sorted(facets), "strength": 1},
                    f"{name}: unexpected study receipt for {method}.")
            exports[method] = evidence["export_sha256"]
            if editable_follow_up:
                starter = evidence["editable_starter"]
                checksums = output / method / "starter.themegrade/checksums.json"
                require(hash_file(checksums) == starter["checksums_sha256"],
                        f"{name}: editable starter receipt differs for {method}.")
                starters[method] = starter
            if source["kind"] == "video":
                for spec, field, timing in ((source, receipt["source_time"], source_times),
                                            (reference, evidence["reference_time"], reference_times)):
                    require(Fraction(int(field["ticks"]), field["timescale"]) == timing[spec["sample_index"]][0],
                            f"{name}: the requested video presentation sample changed.")
                _, actual = probe_video(output / method / "matched.mov")
                require(actual == source_times, f"{name}: changed video output timing.")
        if outcome == "kept_base":
            require(exports["baseline"] == exports["enhanced"], "Unchanged photo exports are not identical.")
        cases.append({"task_id": name, "source_group": name, "creator_id": "single-case-fixtures", "session_id": name,
                      "partition": "development", "source_kind": source["kind"], "reference_kind": reference["kind"],
                      "brief": {"match": "Use the chosen fixture exposure", "preserve": "Source geometry and timing"},
                      "source": source["path"], "reference": reference["path"], "baseline": f"{name}/baseline",
                      "enhanced": f"{name}/enhanced"})
        row = {"case": name, "outcome": outcome, "reference_sample": reference.get("sample_index"),
               "source_sample": source.get("sample_index"), "export_sha256": exports}
        if editable_follow_up:
            row["editable_starters"] = starters
        results.append(row)
    study = root / "single-case-study.json"
    study.write_text(json.dumps(manifest | {"study_id": "match-look-single-case", "cases": cases}) + "\n")
    prepare(study, root / "single-case-audit")

    # A rejected sample must not publish the final case request, even after an output folder was opened.
    invalid = root / "invalid-study-sample"
    invalid.mkdir()
    request_path = root / "invalid-study-sample.json"
    request = json.loads((root / "selected-video-frames.json").read_bytes())
    request["reference"]["sample_index"] = len(reference_times)
    request_path.write_text(json.dumps(request) + "\n")
    result = subprocess.run([executable, "--verify-reference-match", invalid, "--study-case", request_path],
                            timeout=60, capture_output=True)
    (root / "invalid-study-sample.log").write_bytes(result.stdout + result.stderr)
    require(result.returncode != 0 and b"outside the video index" in result.stderr
            and not (invalid / "case-request.json").exists(), "An invalid sample appeared to complete a study pair.")
    return results


def verify(bundle, root, editable_follow_up=False):
    root.mkdir()
    command(["xcrun", "swift", Path(__file__).resolve().parents[1] / "reference-media-fixtures.swift", root])
    source_still, reference_still = root / "Source.tiff", root / "Reference.png"
    source_video = make_video(root, "Source", "160x96", 24, 3, 90)
    reference_video = make_video(root, "Reference", "192x108", 30, 2, -90)
    build = json.loads((bundle / "Contents/Resources/BuildInfo.json").read_bytes())
    command(["codesign", "--verify", "--deep", "--strict", bundle])
    executable = bundle / "Contents/MacOS/ThemeGrade"
    for method in ("baseline", "enhanced"):
        output = root / method
        output.mkdir()
        args = [executable, "--verify-reference-match", output, source_still, reference_still, source_video, reference_video]
        with (root / f"{method}.log").open("wb") as log:
            subprocess.run(args + (["--enhanced"] if method == "enhanced" else []), check=True, timeout=180,
                           stdout=log, stderr=subprocess.STDOUT)

    conditions = {medium: {"presentation_mode": presentation, "display_conditions": "Generated technical media",
                           "held_out_case_target": 1, "participant_target": 1, "edit_budget_seconds": 0,
                           "minimum_preference_share": 0.55, "uncertainty_rule": "No customer ratings",
                           "exclusion_rule": "Report failures"}
                  for medium, presentation in (("photo", "full_resolution_still"), ("video", "full_at_source_cadence"))}
    request = {"version": 1, "study_id": "match-look-typed-media", "seed": "typed-media", "holdout_unit": "source_group",
               "conditions": conditions,
               "cases": [fixture_case(root, source, ref, source_still, reference_still, source_video, reference_video)
                         for source in ("photo", "video") for ref in ("photo", "video")]}
    manifest = root / "study.json"
    manifest.write_text(json.dumps(request, indent=2) + "\n")
    prepare(manifest, root / "audit")

    source_stream, source_timing = probe_video(source_video)
    reference_stream, reference_timing = probe_video(reference_video)
    require(all(len({duration for _, duration in timing}) > 1 for timing in (source_timing, reference_timing)),
            "Both inputs must contain variable picture intervals.")
    for stream, profile, angle in ((source_stream, "HQ", 90), (reference_stream, "Standard", -90)):
        require((stream["codec_name"], stream["profile"], stream["pix_fmt"]) == ("prores", profile, "yuv422p10le") and
                all(stream.get(field) == "bt709" for field in COLOR_FIELDS) and
                any(item.get("rotation") == angle for item in stream.get("side_data_list", [])),
                "The input format or rotation tag does not match the fixture.")
    expected_duration = sum((duration for _, duration in source_timing), Fraction(0))
    audio = stereo_pcm(source_video, expected_duration)
    require(len(audio) == expected_duration * 48_000 * 6, "The source must have continuous PCM through its last frame.")
    source_gray = np.frombuffer(decode(source_video, "gray"), dtype=np.uint8).reshape(-1, 160, 96).astype(np.int16)
    expected_alpha = np.repeat(np.repeat(np.array([[65535, 32768], [0, 49152]]), 23, axis=0), 36, axis=1)
    expected_alpha = np.rot90(expected_alpha, -1)
    level = 12_000 + np.arange(72) * 230 + np.arange(46)[:, None] * 120
    expected_rgb = np.rot90(np.stack((level, level + 4_000, level + 11_000), axis=-1), -1)
    visible = expected_alpha > 0
    warm_reference = png_pixels(reference_still, (92, 54)).astype(np.int32)
    target_tone = float(np.median(warm_reference[:, :, 0] - warm_reference[:, :, 2]))
    source_tone = float(np.median((expected_rgb[:, :, 0] - expected_rgb[:, :, 2])[visible]))
    rows = []
    for method, routes in (("baseline", PAIRINGS), ("enhanced", (*PAIRINGS, "video-selected-shots"))):
        for route in routes:
            directory = root / method / route
            evidence = json.loads((directory / "evidence.json").read_bytes())
            require(evidence["build_info"] == build, f"Marked build differs in {directory}.")
            frame_digest = evidence["reference_frame_sha256"]
            reference = reference_object({"evidence_path": directory / "evidence.json"}, frame_digest)
            require(hash_file(reference) == frame_digest, f"Reference bytes differ in {directory}.")
            row = {"route": route, "method": method, "reference_sha256": frame_digest, "export_sha256": evidence["export_sha256"]}
            if route.endswith("with-video"):
                time = evidence["reference_time"]
                require(Fraction(int(time["ticks"]), time["timescale"]) == reference_timing[7][0],
                        f"Wrong saved reference timestamp in {directory}.")
                pixels = png_pixels(reference, (108, 192))
                gray = (pixels[None, :, :, :3].mean(axis=-1) / 257).astype(np.uint8)
                require(picture_codes(gray, 192, 108, -90) == [7], f"Wrong saved reference picture in {directory}.")
                row["reference_frame"] = 7
            if route.startswith("photo"):
                output = directory / "matched.png"
                pixels = png_pixels(output, (46, 72))
                error = int(np.abs(pixels[:, :, 3].astype(np.int32) - expected_alpha).max())
                require(error <= 1, f"Transparency changed or orientation is wrong in {directory}.")
                delta = np.abs(pixels[visible, :3].astype(np.int32) - expected_rgb[visible]).max(axis=-1)
                changed = np.count_nonzero(delta > 655)
                require(changed > delta.size / 4, f"The still export lacks the fitted colour change in {directory}.")
                row.update(max_alpha_error_codes=error, visible_pixels_changed_by_more_than_one_percent=changed)
                if route == "photo-with-photo":
                    colours = pixels[visible].astype(np.int32)
                    result_tone = float(np.median(colours[:, 0] - colours[:, 2]))
                    require(abs(result_tone - target_tone) < abs(source_tone - target_tone),
                            f"The still fit moves away from its warm reference in {directory}.")
                    row["median_red_minus_blue"] = {"source": source_tone, "reference": target_tone, "result": result_tone}
            else:
                output = directory / "matched.mov"
                stream, timing = probe_video(output)
                require(timing == source_timing and (stream["width"], stream["height"]) == (96, 160) and
                        all(item.get("rotation", 0) == 0 for item in stream.get("side_data_list", [])),
                        f"Wrong master geometry or exact intervals in {directory}.")
                require((stream["codec_name"], stream["profile"], stream["pix_fmt"], stream["color_range"]) ==
                        ("prores", "HQ", "yuv422p10le", "tv") and all(stream.get(field) == "bt709" for field in COLOR_FIELDS),
                        f"Wrong master codec or profile in {directory}.")
                gray = np.frombuffer(decode(output, "gray"), dtype=np.uint8).reshape(-1, 160, 96)
                require(picture_codes(gray, 160, 96, 90) == list(range(24)), f"Wrong ordered source pictures in {directory}.")
                require(stereo_pcm(output, expected_duration) == audio, f"Stereo PCM changed in {directory}.")
                changed = np.count_nonzero(np.abs(gray.astype(np.int16) - source_gray) > 8)
                require(changed > gray.size / 4, f"The video export lacks the fitted colour change in {directory}.")
                row.update(pictures=len(timing), stereo_samples=len(audio) // 6, samples_changed_by_more_than_eight_luma_codes=changed)
            require(hash_file(output) == row["export_sha256"], f"Export receipt changed in {directory}.")
            rows.append(row)
    refusal_digest = verify_unknown_profile_refusal(root, executable, source_still, reference_still, source_video, reference_video)
    study = verify_single_case_pairs(root, executable, reference_still, source_video, reference_video,
                                     source_timing, reference_timing, request, build, editable_follow_up)
    report = {"build": build, "fixture_sha256": {path.name: hash_file(path) for path in
               (source_still, reference_still, source_video, reference_video)}, "results": rows,
              "unknown_profile_reference_refused_sha256": refusal_digest, "single_case_study_exports": study}
    (root / "independent.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"Independently verified {len(rows)} typed-media Match Look exports.")

def require_verification_modes(bundle):
    info = bundle / "Contents/Resources/BuildInfo.json"
    if info.is_file() and json.loads(info.read_bytes()).get("verificationModes") is False:
        raise ValueError(f"{bundle} is a public package without verification modes. "
                         "Build a development package with tools/themegrade package.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--editable-follow-up", action="store_true",
                        help="also verify native editable study starters and their typed replays")
    args = parser.parse_args()
    try:
        require_verification_modes(args.bundle)
        verify(args.bundle.resolve(strict=True), args.evidence.resolve(), args.editable_follow_up)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
