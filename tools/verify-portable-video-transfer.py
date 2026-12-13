#!/usr/bin/env python3
"""Exercise linked and embedded tracked-video replay at relocated paths on one Mac."""

import argparse
from fractions import Fraction
from hashlib import file_digest, sha256
import json
from pathlib import Path
import shutil
import subprocess
import sys


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def digest(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def executable(app):
    return app / "Contents/MacOS/ThemeGrade"


def invoke(app, trial, label, *arguments):
    environment = {"PATH": "/usr/bin:/bin"}
    for key in ("HOME", "TMPDIR"):
        scratch = trial / f"{label}-{key.lower()}"
        scratch.mkdir()
        environment[key] = str(scratch)
    log_path = trial / f"{label}.log"
    with log_path.open("x") as log:
        result = subprocess.run([executable(app), *arguments], cwd=trial, env=environment,
                                stdout=log, stderr=subprocess.STDOUT, timeout=300)
    require(result.returncode == 0, f"Native {label} failed with status {result.returncode}. See {log_path}.")


def video_probe(path):
    payload = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_frames",
        "-show_entries", "stream=codec_name,profile,width,height,pix_fmt,color_range,color_space,"
        "color_primaries,color_transfer,time_base:stream_side_data=rotation:frame=best_effort_timestamp,duration,pkt_duration",
        "-of", "json", str(path),
    ], timeout=60)
    report = json.loads(payload)
    stream, = report["streams"]
    time_base = Fraction(stream["time_base"])
    intervals = [(int(frame["best_effort_timestamp"]) * time_base,
                  int(frame.get("duration") or frame["pkt_duration"]) * time_base)
                 for frame in report["frames"]]
    require(intervals and all(duration > 0 for _, duration in intervals), f"No exact video intervals in {path}.")
    return stream, intervals


def rotation(stream):
    return [item["rotation"] for item in stream.get("side_data_list", []) if "rotation" in item]


def audio(path):
    payload = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "a", "-show_streams",
        "-show_entries", "stream=codec_name,sample_rate,channels,time_base,start_pts,duration_ts", "-of", "json", str(path),
    ], timeout=60)
    stream, = json.loads(payload)["streams"]
    require((stream["codec_name"], int(stream["sample_rate"]), stream["channels"]) == ("pcm_s24le", 48000, 1)
            and stream["start_pts"] == 0 and stream["duration_ts"] * Fraction(stream["time_base"]) == 1,
            f"Wrong audio layout, start or duration in {path}.")
    decoded = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(path), "-map", "0:a:0",
        "-c:a", "pcm_s24le", "-f", "s24le", "-",
    ], timeout=60)
    require(len(decoded) == 48_000 * 3 and any(decoded), f"Wrong sample count or silent PCM in {path}.")
    return decoded


def frames(path):
    manifest = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(path), "-map", "0:v:0",
        "-fps_mode", "passthrough", "-c:v", "rawvideo", "-threads", "1", "-pix_fmt", "yuv422p10le",
        "-f", "framehash", "-hash", "sha256", "-",
    ], text=True, timeout=60)
    return [line.rsplit(",", 1)[1].strip() for line in manifest.splitlines() if line and not line.startswith("#")]


def compare(source, masters):
    stream, source_intervals = video_probe(source)
    require(rotation(stream) in ([90], [-90]) and stream["width"] > stream["height"] and
            len({duration for _, duration in source_intervals}) > 1, "Expected a rotated VFR fixture.")
    origin = source_intervals[0][0]
    end, final_duration = source_intervals[-1]
    require(origin == 0 and end + final_duration == 1, "Expected coincident one-second picture and PCM spans.")
    expected = [(start - origin, duration) for start, duration in source_intervals]
    expected_size = stream["height"], stream["width"]
    original_pcm = audio(source)
    reference = None
    reports = {}
    for master in masters:
        output, intervals = video_probe(master)
        require(intervals == expected and (output["width"], output["height"]) == expected_size
                and all(angle == 0 for angle in rotation(output)), f"Wrong orientation or video timing in {master}.")
        require((output["codec_name"], output["profile"], output["pix_fmt"], output["color_range"])
                == ("prores", "HQ", "yuv422p10le", "tv")
                and all(output.get(field) == "bt709" for field in ("color_space", "color_primaries", "color_transfer")),
                f"Expected Rec.709 ProRes HQ in {master}.")
        pcm = audio(master)
        require(pcm == original_pcm, f"Decoded PCM or sync differs from the source in {master}.")
        decoded = frames(master)
        require(len(decoded) == len(expected) and len(set(decoded)) > 1, f"Missing or repeated pictures in {master}.")
        if reference is None:
            reference = decoded
        require(decoded == reference, f"Decoded pictures differ from the sender in {master}.")
        reports[master.stem] = {"sha256": digest(master), "picture_sha256": decoded,
                                "pcm_sample_count": len(pcm) // 3, "pcm_sha256": sha256(pcm).hexdigest()}
    return {"source_sha256": digest(source), "oriented_size": list(expected_size),
            "intervals": [[str(start), str(duration)] for start, duration in expected], "masters": reports}


def verify(app, fixture, trial):
    trial.mkdir(parents=True)
    sender, receiver = trial / "Sender", trial / "Relocated Receiver"
    sender.mkdir()
    receiver.mkdir()
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True, timeout=60)
    original_app_digest = digest(executable(app))
    build = json.loads((app / "Contents/Resources/BuildInfo.json").read_bytes())
    provenance = Path(__file__).resolve().with_name("package-provenance.py")
    catalogue = trial / "package-checksums.json"
    subprocess.run([sys.executable, provenance, "checksums", app, catalogue], check=True, timeout=60)
    prepared = trial / "Rotated Source With PCM.mov"
    subprocess.run([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(fixture), "-f", "lavfi", "-i",
        "sine=frequency=997:sample_rate=48000:duration=1", "-map", "0:v:0", "-map", "1:a:0",
        "-map_metadata", "0", "-c:v", "copy", "-c:a", "pcm_s24le", str(prepared),
    ], check=True, timeout=60)
    invoke(app, trial, "sender", "--verify-video-tracking", sender, prepared, "--bundled",
           "--prepare-portable-video-transfer")
    original = receiver / "Original.mov"
    (sender / "TrackingSource.mov").rename(original)
    require(digest(original) == digest(prepared), "The sender source changed during tracking or relocation.")
    wrong = bytearray(original.read_bytes())
    wrong[0] ^= 1
    (receiver / "Wrong Original.mov").write_bytes(wrong)
    for name in ("Included.themegrade", "Linked.themegrade", "video-transfer.json"):
        (sender / name).rename(receiver / name)
    copied_app = receiver / "ThemeGrade.app"
    subprocess.run(["ditto", "--norsrc", "--noextattr", app, copied_app], check=True, timeout=120)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", copied_app], check=True, timeout=60)
    subprocess.run([sys.executable, provenance, "verify-bytes", copied_app, catalogue], check=True, timeout=60)
    invoke(copied_app, trial, "receiver", "--verify-video-tracking", receiver, "--replay-portable-video-transfer")
    require(digest(original) == digest(prepared), "The recipient modified the relocated source.")

    return {"test_id": "T-DATA-07", "scope": "same-host tracked video transfer", "build": build,
            "executable_sha256": original_app_digest, "package_catalogue_sha256": digest(catalogue),
            "linked_relink": "wrong digest refused; relocated original accepted",
            **compare(original, [sender / "Author.mov", receiver / "Included.mov", receiver / "Linked.mov"])}

def require_verification_modes(bundle):
    info = bundle / "Contents/Resources/BuildInfo.json"
    if info.is_file() and json.loads(info.read_bytes()).get("verificationModes") is False:
        raise ValueError(f"{bundle} is a public package without verification modes. "
                         "Build a development package with tools/themegrade package.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("fixture", type=Path, help="one-second rotated VFR tracking fixture")
    parser.add_argument("evidence", type=Path, help="new directory for the transfer and report")
    args = parser.parse_args()
    trial = args.evidence.resolve()
    require_verification_modes(args.app)
    report = verify(args.app.resolve(strict=True), args.fixture.resolve(strict=True), trial)
    (trial / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    print(f"Verified linked and embedded tracked-video replay, including exact PCM and timing. Evidence: {trial}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
