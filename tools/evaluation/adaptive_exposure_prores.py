"""Supplement the Stage 7a chart with a real FFmpeg ProRes 422 HQ round trip.

Uses a fresh directory for silent MOVs and their per-frame measurements.
The SDR chart is generated, not camera footage. There is no creative transform.
"""

import argparse
from dataclasses import replace
from fractions import Fraction
import json
from pathlib import Path
import subprocess

import numpy as np

from adaptive_exposure import Correction, DEFAULTS, GATES, correct, fixture, propose, score
from fixtures import CADENCE, HEIGHT, WIDTH, digest, json_bytes, write


def round_trip(path, frames, curve):
    # Rec.709 primaries and matrix, nominal display EOTF 2.4. Convert full-range
    # RGB to limited-range 10-bit Y'CbCr and back explicitly in both directions.
    def pack(frame, correction):
        linear = correct(frame.linear, correction)
        if not np.isfinite(linear).all() or linear.min() < 0 or linear.max() > 1:
            raise ValueError("Unexpected clipping in the test chart")
        return np.rint((linear ** (1 / 2.4)) * 65535).astype("<u2").tobytes()

    raw = b"".join(pack(f, c) for f, c in zip(frames, curve, strict=True))
    ffmpeg = ["ffmpeg", "-v", "error", "-nostdin", "-n"]
    subprocess.run([*ffmpeg, "-f", "rawvideo", "-pixel_format", "rgb48le", "-video_size",
                    f"{WIDTH}x{HEIGHT}", "-framerate", str(CADENCE), "-i", "pipe:0", "-vf",
                    "scale=in_range=pc:out_range=tv:out_color_matrix=bt709", "-pix_fmt", "yuv422p10le",
                    "-c:v", "prores_ks", "-profile:v", "hq", "-threads", "1", "-color_range", "tv",
                    "-colorspace", "bt709", "-color_trc", "bt709", "-color_primaries", "bt709",
                    "-bsf:v", "prores_metadata=color_primaries=bt709:color_trc=bt709:colorspace=bt709", str(path)],
                   input=raw, check=True)
    probe = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "stream=codec_name,profile,pix_fmt,width,height,color_space,color_range,color_primaries,color_transfer,"
        "time_base:frame=pts,duration", "-of", "json", str(path)]))
    stream = probe["streams"][0]
    expected = {"codec_name": "prores", "profile": "HQ", "pix_fmt": "yuv422p10le", "width": WIDTH,
                "height": HEIGHT, "color_space": "bt709", "color_range": "tv", "color_primaries": "bt709",
                "color_transfer": "bt709"}
    if not expected.items() <= stream.items():
        raise ValueError(f"Unexpected encoded stream {stream}")
    tb = Fraction(stream["time_base"])
    decoded = subprocess.check_output([*ffmpeg, "-i", str(path), "-map", "0:v:0", "-vf",
                                       "scale=in_range=tv:out_range=pc:in_color_matrix=bt709", "-pix_fmt",
                                       "rgb48le", "-fps_mode", "passthrough", "-f", "rawvideo", "pipe:1"])
    rgb = np.frombuffer(decoded, dtype="<u2").reshape(-1, HEIGHT, WIDTH, 3)
    result = []
    for frame, row, pixels in zip(frames, probe["frames"], rgb, strict=True):
        pts, duration = tb * row["pts"], tb * row["duration"]
        if (pts, duration) != (frame.pts, frame.duration):
            raise ValueError("Round trip changed a presentation interval")
        result.append(replace(frame, pts=pts, duration=duration, linear=(pixels / 65535) ** 2.4))
    return result, {"path": path.name, "sha256": digest(path.read_bytes()), "stream": stream,
                    "verified_intervals": len(result)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--controls", action="store_true", help="Also check unchanged and panning ProRes inputs")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=False)
    chart, labels = fixture("regular")
    fixed = [Correction()] * len(chart)
    frames, source = round_trip(args.out / "source.mov", chart, fixed)
    report = {"study": "stage7a-generated-prores-v1", "gates": GATES, "settings": DEFAULTS,
              "scope": "Synthetic neutral patch, 24 fps, SDR display gamma 2.4, no creative grade or audio",
              "ffmpeg": subprocess.check_output(["ffmpeg", "-version"], text=True).splitlines()[0],
              "source": source}
    for method, curve in (("fixed", fixed), ("adapt", propose(frames))):
        before = score(frames, labels, curve)
        rendered, info = round_trip(args.out / f"{method}.mov", frames, curve)
        after = score(frames, labels, curve, decoded=(f.linear for f in rendered))
        delta = [abs(a["error_ev"] - b["error_ev"]) for a, b in zip(after["frames"], before["frames"], strict=True)]
        report[method] = {"movie": info, "pre_encode": before, "decoded": after,
                          "max_round_trip_delta_ev": max(delta)}
        print(method, "decoded", "PASS" if after["pass"] else "FAIL", after["metrics"], "max delta", max(delta))
    report["pass"] = report["adapt"]["decoded"]["pass"] and not report["fixed"]["decoded"]["pass"]
    if args.controls:
        for case in ("unchanged", "pan"):
            chart, labels = fixture(case)
            frames, info = round_trip(args.out / f"{case}.mov", chart, fixed)
            control = score(frames, labels, propose(frames), control=True)
            report[case] = {"movie": info, "proposal": control}
            report["pass"] &= control["pass"]
            print(case, "PASS" if control["pass"] else "FAIL", control["metrics"])
    print(write(args.out, "report.json", json_bytes(report)))
    return 0 if report["pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
