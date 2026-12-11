#!/usr/bin/env python3
"""Generate and independently verify the native continuous UHD spatial benchmark."""

import argparse
import hashlib
import json
import os
import signal
import subprocess
import sys
from contextlib import contextmanager
from fractions import Fraction
from pathlib import Path


WIDTH, HEIGHT, FPS, FRAMES = 3840, 2160, 24, 48
PATCH_WIDTH, PATCH_HEIGHT = 544, 384
MOTION = ((600, 500, 12, -4), (3240, 500, -12, 4), (620, 1660, 14, -4), (3220, 1660, -14, 4))
EXPOSURES = (0.5, -0.5, 0.75, -0.75)
OPACITY = 0.75


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    sha256 = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            sha256.update(block)
    return sha256.hexdigest()


def patch(region):
    rows = []
    levels = (53, 164, 86, 141)
    for y in range(PATCH_HEIGHT):
        row = bytearray(levels[(x // 32 + 3 * (y // 32) + region) % 4] for x in range(PATCH_WIDTH))
        if abs(y - PATCH_HEIGHT // 2) < 56:
            start = PATCH_WIDTH // 2 - 76
            row[start:start + 152] = bytes([112]) * 152
        rows.append(row)
    return rows


def make_fixture(destination):
    # All texture, motion and luma values are fixed independently of the tracker.
    command = [
        "ffmpeg", "-v", "error", "-nostdin", "-n", "-f", "rawvideo", "-pixel_format", "yuv420p",
        "-video_size", f"{WIDTH}x{HEIGHT}", "-framerate", str(FPS), "-i", "pipe:0", "-an",
        "-vf", "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
        "-c:v", "libx264", "-preset", "fast", "-crf", "12", "-pix_fmt", "yuv420p", "-g", "24", "-bf", "0",
        "-movflags", "+write_colr+faststart", str(destination),
    ]
    chroma = bytes([128]) * (WIDTH * HEIGHT // 2)
    background = bytes([65]) * (WIDTH * HEIGHT)
    patterns = [patch(index) for index in range(len(MOTION))]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
        with encoder.stdin as stream:
            for index in range(FRAMES):
                luma = bytearray(background)
                for (x, y, dx, dy), rows in zip(MOTION, patterns):
                    left = x + dx * index - PATCH_WIDTH // 2
                    top = y + dy * index - PATCH_HEIGHT // 2
                    for offset, row in enumerate(rows):
                        start = (top + offset) * WIDTH + left
                        luma[start:start + PATCH_WIDTH] = row
                stream.write(luma)
                stream.write(chroma)
        require(encoder.wait(timeout=30) == 0, "FFmpeg did not create the moving-region fixture.")


def media_timing(path, master):
    data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_frames",
        "-show_entries",
        "stream=codec_name,profile,pix_fmt,width,height,time_base,color_space,color_range,color_primaries,color_transfer:"
        "frame=best_effort_timestamp,duration,pkt_duration",
        "-of", "json", str(path),
    ], timeout=30))
    stream, = data["streams"]
    require((stream["width"], stream["height"]) == (WIDTH, HEIGHT), f"Unexpected dimensions: {path}")
    require(stream.get("color_range") == "tv" and all(stream.get(key) == "bt709" for key in (
        "color_space", "color_primaries", "color_transfer")), f"Expected limited Rec.709: {path}")
    if master:
        require((stream["codec_name"], stream["profile"], stream["pix_fmt"]) == ("prores", "HQ", "yuv422p10le"),
                f"Expected ProRes HQ with 10-bit 4:2:2: {path}")
    else:
        require((stream["codec_name"], stream["pix_fmt"]) == ("h264", "yuv420p"), f"Expected 8-bit H.264: {path}")
    tb = Fraction(stream["time_base"])
    pts = [int(frame["best_effort_timestamp"]) * tb for frame in data["frames"]]
    durations = [int(frame.get("duration") or frame["pkt_duration"]) * tb for frame in data["frames"]]
    require(pts == [Fraction(i, FPS) for i in range(FRAMES)] and durations == [Fraction(1, FPS)] * FRAMES,
            f"Incorrect exact frame intervals: {path}")


@contextmanager
def luma_frames(path, master):
    require(sys.byteorder == "little", "The 10-bit luma verifier requires a little-endian host.")
    bytes_per_sample = 2 if master else 1
    frame_size = WIDTH * HEIGHT * bytes_per_sample
    decoder = subprocess.Popen([
        "ffmpeg", "-v", "error", "-nostdin", "-i", str(path), "-map", "0:v:0", "-vf", "extractplanes=y",
        "-fps_mode", "passthrough", "-pix_fmt", "gray10le" if master else "gray", "-f", "rawvideo", "pipe:1",
    ], stdout=subprocess.PIPE)
    try:
        def read():
            for _ in range(FRAMES):
                pixels = decoder.stdout.read(frame_size)
                require(len(pixels) == frame_size, f"Short luma frame: {path}")
                yield memoryview(pixels).cast("H" if master else "B")

        yield read()
        require(not decoder.stdout.read(1) and decoder.wait(timeout=30) == 0, f"Unexpected extra frame: {path}")
    finally:
        decoder.stdout.close()
        if decoder.poll() is None:
            decoder.terminate()
            decoder.wait(timeout=10)


def probe_mean(pixels, x, y, scale):
    total = sum(sum(pixels[row * WIDTH + x - 5:row * WIDTH + x + 6]) for row in range(y - 5, y + 6))
    return total / 121 / scale


def verify_pixels(source, destination):
    media_timing(destination, master=True)
    maximum_inside_error = maximum_outside_error = 0.0
    with luma_frames(source, master=False) as original, luma_frames(destination, master=True) as output:
        for index, (before, after) in enumerate(zip(original, output)):
            outside = [(1920, 1080)]
            for region, ((x, y, dx, dy), ev) in enumerate(zip(MOTION, EXPOSURES), start=1):
                x += dx * index
                y += dy * index
                start = probe_mean(before, x, y, 1)
                require(abs(start - 112) <= 1, f"Fixture center is incorrect in region {region}, frame {index}.")
                # Neutral BT.1886 luma, opacity blend in linear light, then limited range Y.
                target = 16 + (start - 16) * (1 + OPACITY * (2**ev - 1)) ** (1 / 2.4)
                error = abs(probe_mean(after, x, y, 4) - target)
                maximum_inside_error = max(maximum_inside_error, error)
                require(error <= 2.5, f"Wrong region {region} grade in {destination.name}, frame {index}: {error:.2f} luma codes.")
                outside.append((x - (400 if dx > 0 else -400), y))
            for x, y in outside:
                error = abs(probe_mean(after, x, y, 4) - probe_mean(before, x, y, 1))
                maximum_outside_error = max(maximum_outside_error, error)
                require(error <= 1, f"Exterior changed in {destination.name}, frame {index}: {error:.2f} luma codes.")
    return {
        "mediaSHA256": digest(destination),
        "frames": FRAMES,
        "movingCoreProbes": FRAMES * len(MOTION),
        "exteriorProbes": FRAMES * (1 + len(MOTION)),
        "maximumMovingCoreErrorLumaCodes8bit": maximum_inside_error,
        "maximumExteriorErrorLumaCodes8bit": maximum_outside_error,
    }


def run(bundle, evidence):
    evidence.mkdir(parents=True)
    executable = bundle / "Contents/MacOS/ThemeGrade"
    source = evidence / "MovingNeutralUHD.mp4"
    workflow = evidence / "workflow"
    make_fixture(source)
    media_timing(source, master=False)
    command = ["/usr/bin/time", "-l", str(executable), "--benchmark-video-spatial",
               str(source), str(workflow), "--continuous-uhd"]
    with (evidence / "run.log").open("wb") as log:
        with subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT, start_new_session=True) as benchmark:
            try:
                status = benchmark.wait(timeout=300)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(benchmark.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                raise
        require(status == 0, f"Native benchmark exited with status {status}. See {evidence / 'run.log'}.")
    verify_run(bundle, evidence)


def verify_run(bundle, evidence):
    executable = bundle / "Contents/MacOS/ThemeGrade"
    source = evidence / "MovingNeutralUHD.mp4"
    workflow = evidence / "workflow"
    native = json.loads((workflow / "continuous-uhd.json").read_text())
    source_sha256 = digest(source)
    require(native["sourceSHA256"] == source_sha256 and native["activeLayerCountPerSourceFrame"] == [len(MOTION)] * FRAMES
            and len(set(native["maskManifestSHA256"])) == len(MOTION),
            "The native frozen benchmark did not bind the four continuous masks.")
    targets = [0, 23, 47, 12, 0]
    require(native["modelAssignmentSamples"] == targets and len(native["modelAssignments"]) == len(targets)
            and not native["displayPresentationMeasured"], "Incomplete viewport model assignment trace.")
    names = ("continuous-1.mov", "continuous-2.mov", "continuous-3.mov", "continuous-playback.mov", "continuous-cancel.mov")
    first, warm1, warm2, overlap, cancelled = native["exports"]
    require(overlap["playbackFrameCount"] == FRAMES and overlap["playbackAssignmentsDuringFramePacking"] > 0,
            "The playback trace did not overlap the export or missed source samples.")
    require(0 < cancelled["packedFrameCount"] < FRAMES and not (workflow / names[-1]).exists(),
            "Cancellation missed the in-flight export or published a final master.")
    verified = {}
    for name, export in zip(names[:-1], (first, warm1, warm2, overlap)):
        media = verify_pixels(source, workflow / name)
        require(export["packedFrameCount"] == FRAMES and export["outputSHA256"] == media["mediaSHA256"],
                f"Native export record disagrees with the independently verified master: {name}")
        verified[name] = media
    result = {
        "sourceSHA256": source_sha256,
        "executableSHA256": digest(executable),
        "bundledBuildInfo": json.loads((bundle / "Contents/Resources/BuildInfo.json").read_text()),
        "nativeReport": "workflow/continuous-uhd.json",
        "verifiedMasters": verified,
    }
    (evidence / "independent.json").write_text(json.dumps(result, indent=2) + "\n")
    print(f"Independently verified exact UHD/24 intervals and four moving grades in {len(verified)} masters. Evidence: {evidence}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("evidence", type=Path)
    arguments = parser.parse_args()
    try:
        run(arguments.bundle.resolve(strict=True), arguments.evidence.resolve())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit(str(exc))
