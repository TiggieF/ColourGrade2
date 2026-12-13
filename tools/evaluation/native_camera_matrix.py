"""Exercise both native fitters and verify 36 developed-media routes in an isolated folder.

Use the matrix.json and references.json produced by CameraDevelopmentTests.
This measures technical replay with generated camera inputs. It does not
measure creative preference or qualify the named cameras for distribution.
"""

import argparse
from collections import Counter
from fractions import Fraction
from functools import lru_cache
from hashlib import sha256
from itertools import product
import json
from pathlib import Path
import subprocess

from match_look import COMMON_FACETS, VERSIONS, digest_field, hash_file, read_json, require, verify_candidate
from match_look_review import reference_object


ROUTES = ("sdrPhoto", "sdrVideo", "logPhoto", "logVideo", "rawPhoto", "rawVideo")


def development(path, route, digest):
    receipt = path.with_name("Development.json")
    record, receipt_hash = read_json(receipt)
    transform = record["transform"]
    require(transform["route"] == route and record["version"] == 1
            and record["outputSHA256"] == digest, f"{route} development receipt mismatch")
    # Hash the exact canonical Swift bytes. Re-encoding a float through Python
    # can change the spelling of an exponent and therefore the digest.
    raw = receipt.read_text()
    index = raw.index('"transform":') + len('"transform":')
    decoded, end = json.JSONDecoder().raw_decode(raw, index)
    require(decoded == transform and sha256(raw[index:end].encode()).hexdigest() == record["transformSHA256"]
            and hash_file(receipt) == receipt_hash, f"{route} transform or record changed")
    binding = {"original": digest_field(record, "originalSHA256"), "transform": record["transformSHA256"],
               "receipt": receipt_hash, "profile": transform["profile"], "output_encoding": transform["outputEncoding"]}
    if route.startswith("log"):
        cube = path.with_name("Technical.cube")
        require(digest_field(transform, "cubeSHA256") == hash_file(cube), f"{route} technical cube changed")
        binding["cube"] = transform["cubeSHA256"]
    else:
        sensor = transform["sensor"]
        binding.update(model=sensor["model"], decoder=sensor["decoder"], exposure=sensor["exposure"])
    if "decoderBuildSHA256" in transform:
        binding["decoder_build"] = digest_field(transform, "decoderBuildSHA256")
    if route.endswith("Video"):
        binding["frame_index"] = digest_field(record, "frameIndexSHA256")
    return binding


def inputs(manifest, photo, video):
    media, _ = read_json(manifest)
    require(set(media) == set(ROUTES[2:]), "Supply all four developed media types.")
    media.update(sdrPhoto=photo, sdrVideo=video)
    result = {}
    for route, value in media.items():
        path = Path(value).resolve(strict=True)
        item = {"kind": "video" if route.endswith("Video") else "photo", "path": str(path)}
        if item["kind"] == "video":
            item["sample_index"] = 1
        identity = {"sha256": hash_file(path)}
        if not route.startswith("sdr"):
            identity.update(development(path, route, identity["sha256"]))
        result[route] = (item, identity)
    return result


@lru_cache(maxsize=160)
def probe(path):
    payload = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-show_entries",
        "stream=codec_type,codec_name,pix_fmt,color_primaries,color_transfer,color_space,color_range,"
        "width,height,time_base,channels,sample_rate,start_pts,duration_ts:stream_side_data=rotation:"
        "frame=media_type,pts,duration",
        "-of", "json", str(path)
    ], timeout=120))
    video, = [s for s in payload["streams"] if s["codec_type"] == "video"]
    metadata = video.pop("side_data_list", [])
    video["rotation"] = next((value["rotation"] for value in metadata if "rotation" in value), 0)
    audio = [(s["channels"], int(s["sample_rate"]), s["start_pts"] * Fraction(s["time_base"]),
              s["duration_ts"] * Fraction(s["time_base"])) for s in payload["streams"] if s["codec_type"] == "audio"]
    base = Fraction(video["time_base"])
    times = [(f["pts"] * base, f["duration"] * base) for f in payload.get("frames", []) if f["media_type"] == "video"]
    return video, audio, times


def check_export(path, source, shape):
    video, audio, times = probe(path)
    if source["kind"] == "photo":
        require(video["codec_name"] == "png" and video["pix_fmt"] in ("rgba64be", "rgb48be")
                and all(shape[key] == video[key] for key in ("width", "height")),
                f"{path} expected full-size PNG16")
        require("srgb" in subprocess.check_output(["sips", "-g", "profile", path], text=True).lower(),
                f"{path} expected an embedded sRGB profile")
        return
    original, channels, before = probe(source["path"])
    require(video["codec_name"] == "prores" and video["pix_fmt"] == "yuv422p10le" and video["color_range"] == "tv"
            and all(video[key] == "bt709" for key in ("color_primaries", "color_transfer", "color_space")),
            f"{path} expected 10-bit limited-range Rec.709 ProRes")
    require(times and len(times) == shape["frame_count"]
            and times == [(start - before[0][0], duration) for start, duration in before],
            f"{path} frame timing changed")
    require(channels == audio and all(video[k] == original[k] for k in ("width", "height")),
            f"{path} audio configuration or geometry changed")
    samples = audio[0][1] * audio[0][3] if audio else None
    require(len(audio) <= 1 and (str(samples) if audio else None) == shape["audio_samples"],
            f"{path} audio duration differs from the export receipt")


def verify_selection(item, selected_time, selected_index):
    require(item.get("sample_index") == selected_index, "Wrong sample selected.")
    if item["kind"] == "video":
        _, _, times = probe(item["path"])
        require(0 <= selected_index < len(times)
                and times[selected_index][0] == Fraction(int(selected_time["ticks"]), selected_time["timescale"]),
                "Selected time differs from the indexed presentation frame.")


def run_pair(app, folder, source, reference, build, check_pixels):
    (left, source_id), (right, ref_id) = source, reference
    require(source_id["sha256"] != ref_id["sha256"], "Use distinct subjects or renditions for both roles.")
    request = {"version": 1, "source": left, "reference": right,
               "allowed_facets": sorted(COMMON_FACETS), "strength": 1}
    folder.mkdir()
    case = folder / "pair.json"
    case.write_text(json.dumps(request, sort_keys=True))
    out = folder / "exports"
    out.mkdir()
    with (folder / "native.log").open("w") as log:
        subprocess.run([app, "--verify-reference-match", out, "--study-case", case],
                       stdout=log, stderr=subprocess.STDOUT, timeout=480, check=True)
    result = {}
    previous = None
    for name, version in VERSIONS.items():
        selected, conditions, artifact = verify_candidate(out / name, version, left["kind"], right["kind"],
                                                           source_id["sha256"], ref_id["sha256"])
        require(previous is None or previous == (selected, conditions), "Pair did not hold inputs and viewing conditions fixed")
        previous = selected, conditions
        require(conditions["build_info"] == build, "Unexpected app or worker identity.")
        fit = conditions["study_fit"]
        verify_selection(left, fit["source_time"], fit["source_sample_index"])
        verify_selection(right, selected["time"], fit["reference_sample_index"])
        frame = reference_object(artifact, selected["frame_sha256"])
        require(hash_file(frame) == selected["frame_sha256"], "Saved reference sample changed.")
        check_export(artifact["export_path"], left, conditions["native_output"])
        result[name] = {**{k: artifact[k] for k in ("export_sha256", "recipe_sha256", "evidence_sha256")},
                        "outcome": artifact["study_fit"]["outcome"], "status": artifact["study_fit"]["status"]}
        result[name].update(reference_sample=selected, source_time=fit["source_time"],
                            recipe_profiles=conditions["recipe_profiles"])
        if check_pixels:
            from camera_pixel_replay import verify_pixels, verify_sample
            result[name]["pixels"] = verify_pixels(left, source_id["sha256"], artifact, probe)
            result[name]["reference_error"] = verify_sample(right, ref_id, frame, probe)
    return result

def require_verification_modes(bundle):
    info = bundle / "Contents/Resources/BuildInfo.json"
    if info.is_file() and json.loads(info.read_bytes()).get("verificationModes") is False:
        raise ValueError(f"{bundle} is a public package without verification modes. "
                         "Build a development package with tools/themegrade package.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, default=Path("dist/ThemeGrade.app"))
    parser.add_argument("--check-pixels", action="store_true",
                        help="Replay all decoded outputs and synthetic Log conversions on the small Stage 11 fixtures.")
    for key in ("developed", "photo", "video", "reference-photo", "reference-video", "out"):
        parser.add_argument("--" + key, type=Path, required=True)
    args = parser.parse_args()
    require_verification_modes(args.bundle)
    app = (args.bundle / "Contents/MacOS/ThemeGrade").resolve(strict=True)
    build_path = args.bundle / "Contents/Resources/BuildInfo.json"
    build, build_digest = read_json(build_path)
    sources = inputs(args.developed / "matrix.json", args.photo, args.video)
    references = inputs(args.developed / "references.json", args.reference_photo, args.reference_video)
    root = args.out.resolve()
    root.mkdir(parents=True, exist_ok=False)
    report = {"application_sha256": hash_file(app), "build": build, "customer_judgments": 0,
              "sources": {k: v[1] for k, v in sources.items()},
              "references": {k: v[1] for k, v in references.items()}, "pairs": {}, "failures": {}}
    if args.check_pixels:
        from camera_pixel_replay import LIMITS, verify_log
        report["signal_limits"] = LIMITS
        report["synthetic_log"] = {}
        alternate = Path(__file__).resolve().parents[2] / "apps/macos/ThemeGrade/Tests/Fixtures/portrait-reference-vfr.mov"
        for role, media, name, video in [("source", sources, "Log.png", args.video),
                                         ("reference", references, "Alternate.png", alternate)]:
            photo, identity = media["logPhoto"]
            original = next((p for p in args.developed.glob("*/" + name) if hash_file(p) == identity["original"]), None)
            require(original is not None, "Supply the original synthetic Log stills with the matrix.")
            movie, movie_id = media["logVideo"]
            report["synthetic_log"][role] = {
                "photo": verify_log(original, photo["path"], identity, "photo", probe),
                "video": verify_log(video, movie["path"], movie_id, "video", probe, probe(video)[0]["rotation"])}
    for left, right in product(ROUTES, repeat=2):
        key = f"{left}-with-{right}"
        try:
            pair = run_pair(app, root / key, sources[left], references[right], build, args.check_pixels)
            report["pairs"][key] = pair
            print(key, *(r["outcome"] for r in pair.values()), flush=True)
        except (OSError, subprocess.SubprocessError, ValueError, KeyError) as exc:
            report["failures"][key] = str(exc)
            print(key, "FAILED", exc, flush=True)
        (root / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True))
    report["complete"] = (len(report["pairs"]) == 36 and hash_file(app) == report["application_sha256"]
                          and hash_file(build_path) == build_digest
                          and sources == inputs(args.developed / "matrix.json", args.photo, args.video)
                          and references == inputs(args.developed / "references.json", args.reference_photo, args.reference_video))
    (root / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True))
    require(report["complete"],
            "Matrix failed or build changed. Inspect report.json and individual native.log files.")
    for name in VERSIONS:
        print(name, dict(Counter(p[name]["outcome"] for p in report["pairs"].values())))


if __name__ == "__main__":
    main()
