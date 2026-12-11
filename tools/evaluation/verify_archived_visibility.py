#!/usr/bin/env python3
"""Check timing and decoded pictures from the archived native visibility verifier."""

import argparse
from fractions import Fraction
from hashlib import file_digest
import json
from pathlib import Path
import subprocess


SOURCE_DIGEST = "925845164c5805225ec558345490212173eb98d0eaff7af6a12272e76bfe85cb"
WINDOW = range(7, 27)
VISIBLE = list(range(8, 23))


def sha256(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def probe(path):
    payload = subprocess.check_output([
        "ffprobe", "-v", "error", "-show_streams", "-show_frames", "-show_entries",
        "stream=codec_type,codec_name,profile,width,height,pix_fmt,time_base,color_range,color_space,"
        "color_primaries,color_transfer:frame=best_effort_timestamp,duration", "-of", "json", str(path),
    ])
    report = json.loads(payload)
    stream, = report["streams"]
    assert stream["codec_type"] == "video", path
    base = Fraction(stream["time_base"])
    intervals = [(base * frame["best_effort_timestamp"], base * frame["duration"]) for frame in report["frames"]]
    return stream, intervals


def decode_digests(path):
    manifest = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(path), "-map", "0:v:0",
        "-fps_mode", "passthrough", "-c:v", "rawvideo", "-threads", "1", "-pix_fmt", "yuv422p10le",
        "-f", "framehash", "-hash", "sha256", "-",
    ], text=True)
    return [line.rsplit(",", 1)[1].strip() for line in manifest.splitlines() if line and not line.startswith("#")]


def verify(source, directory):
    assert sha256(source) == SOURCE_DIGEST, source
    _, timing = probe(source)
    assert len(timing) == 66, source
    origin = timing[WINDOW.start][0]
    expected_intervals = [(timing[index][0] - origin, timing[index][1]) for index in WINDOW]
    masters = {}
    digests = {}
    for name in ("archived-identity", "archived-reviewed"):
        path = directory / f"{name}.mov"
        stream, intervals = probe(path)
        assert intervals == expected_intervals, path
        assert (stream["width"], stream["height"]) == (1280, 720), path
        assert (stream["codec_name"], stream["profile"], stream["pix_fmt"]) == ("prores", "HQ", "yuv422p10le"), path
        assert stream["color_range"] == "tv", path
        assert all(stream[key] == "bt709" for key in ("color_space", "color_primaries", "color_transfer")), path
        digest = decode_digests(path)
        assert len(digest) == len(WINDOW), path
        digests[name] = digest
        masters[name] = {"sha256": sha256(path), "presentation_intervals": len(intervals)}
    changes = [index for index, base, reviewed in zip(
        WINDOW, digests["archived-identity"], digests["archived-reviewed"], strict=True
    ) if base != reviewed]
    assert changes == VISIBLE, changes
    return {
        "source_sha256": SOURCE_DIGEST,
        "masters": masters,
        "changed_source_samples": changes,
        "invisible_source_samples_unchanged": list(range(23, 26)),
        "outside_samples_unchanged": [7, 26],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    print(json.dumps(verify(args.source, args.directory), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
