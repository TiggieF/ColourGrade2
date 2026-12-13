"""Verify picture identity through the packaged VFR to CFR review workflow."""

import argparse
from fractions import Fraction
import hashlib
import json
from pathlib import Path
import platform
import subprocess
import sys


WIDTH = 128
HEIGHT = 64
TILE = 16
SOURCE_RATE = 48
REVIEW_RATE = 24
SOURCE_TICKS = (0, 1, 5, 6, 10, 11, 15, 16, 20, 23, 24, 27, 28, 29, 34, 35, 39, 42, 43, 47)
SET_COLOR = "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709"
H264 = [
    "-c:v", "libx264", "-bf", "0", "-crf", "12", "-x264-params", "colorprim=bt709:transfer=bt709:colormatrix=bt709",
    "-pix_fmt", "yuv420p", "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
    "-color_range", "tv", "-movflags", "+write_colr",
]


def expect(condition, detail):
    if not condition:
        raise ValueError(detail)


def ffmpeg(*arguments, data=None):
    return subprocess.run(
        ["ffmpeg", "-nostdin", "-v", "error", *arguments],
        input=data, stdout=subprocess.PIPE, check=True, timeout=60,
    ).stdout


def digest(path):
    with path.open("rb") as stream:
        value = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def marker_frame(identifier):
    code = [(identifier >> bit) & 1 for bit in range(5)]
    row = b"".join(bytes([190 if bit else 44]) * TILE for bit in [0, *code, 1, sum(code) % 2])
    return row * HEIGHT + bytes([128]) * (WIDTH * HEIGHT // 2)


def make_source(path):
    identifiers = {tick: index for index, tick in enumerate(SOURCE_TICKS)}
    raw = b"".join(marker_frame(identifiers.get(tick, 0)) for tick in range(SOURCE_RATE))
    select = "select=" + "+".join(f"eq(n\\,{tick})" for tick in SOURCE_TICKS)
    ffmpeg(
        "-f", "rawvideo", "-pixel_format", "yuv420p", "-video_size", f"{WIDTH}x{HEIGHT}",
        "-framerate", str(SOURCE_RATE), "-i", "pipe:0", "-vf", f"{select},{SET_COLOR}", "-fps_mode", "vfr",
        *H264, "-video_track_timescale", str(SOURCE_RATE), str(path), data=raw,
    )


def read_intervals(path):
    report = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_frames",
        "-show_entries",
        "stream=codec_name,width,height,time_base,color_range,color_space,color_primaries,color_transfer:"
        "frame=best_effort_timestamp,duration,pkt_duration", "-of", "json", str(path),
    ], timeout=60))
    stream, = report["streams"]
    expect((stream["width"], stream["height"]) == (WIDTH, HEIGHT), f"Wrong frame size in {path.name}.")
    expect(all(stream.get(key) == "bt709" for key in ("color_space", "color_primaries", "color_transfer"))
           and stream.get("color_range") == "tv", f"Expected limited-range Rec.709 in {path.name}.")
    unit = Fraction(stream["time_base"])
    intervals = [(int(frame["best_effort_timestamp"]) * unit,
                  int(frame.get("duration") or frame["pkt_duration"]) * unit)
                 for frame in report["frames"]]
    expect(intervals and all(duration > 0 for _, duration in intervals), f"Missing intervals in {path.name}.")
    return stream["codec_name"], intervals


def read_markers(path, frame_count):
    raw = ffmpeg("-i", str(path), "-map", "0:v:0", "-fps_mode", "passthrough",
                 "-pix_fmt", "gray", "-f", "rawvideo", "pipe:1")
    expect(len(raw) == frame_count * WIDTH * HEIGHT, f"Wrong decoded frame count in {path.name}.")
    markers = []
    for index in range(frame_count):
        start = index * WIDTH * HEIGHT
        values = []
        for column in range(WIDTH // TILE):
            x = column * TILE + TILE // 2
            total = sum(raw[start + y * WIDTH + xx]
                        for y in range(HEIGHT // 2 - 2, HEIGHT // 2 + 2) for xx in range(x - 2, x + 2))
            values.append(Fraction(total, 16))
        low, high = values[0], values[6]
        expect(high - low >= 64, f"Unreadable contrast at {path.name} frame {index}.")
        expect(all(min(abs(value - low), abs(value - high)) <= (high - low) / 5 for value in values),
               f"Unreadable marker tile at {path.name} frame {index}.")
        bits = [value > (low + high) / 2 for value in values]
        expect(bits[7] == bool(sum(bits[1:6]) % 2), f"Bad marker parity at {path.name} frame {index}.")
        markers.append(sum(bit << i for i, bit in enumerate(bits[1:6])))
    return markers


def source_marker_at(instant, intervals, markers):
    matching = [marker for (start, duration), marker in zip(intervals, markers)
                if start <= instant < start + duration]
    expect(len(matching) == 1, f"Source fixture does not uniquely cover {instant}s.")
    return matching[0]


def verify_review(path, expected_intervals, expected_markers):
    codec, intervals = read_intervals(path)
    expect(codec == "h264" and intervals == expected_intervals, f"Wrong CFR timing or codec in {path.name}.")
    markers = read_markers(path, len(expected_markers))
    for index, (actual, expected) in enumerate(zip(markers, expected_markers)):
        expect(actual == expected, f"Review frame {index} depicts source marker {actual}, expected {expected}.")
    return markers


def run(bundle, trial):
    trial.mkdir(parents=True)
    home, temp, workflow = (trial / directory for directory in ("home", "tmp", "workflow"))
    for directory in (home, temp, workflow):
        directory.mkdir()
    source = trial / "review-sample-hold.mp4"
    make_source(source)
    source_digest = digest(source)
    codec, source_intervals = read_intervals(source)
    source_starts = [Fraction(tick, SOURCE_RATE) for tick in SOURCE_TICKS]
    source_ends = source_starts[1:] + [Fraction(1)]
    expect(codec == "h264" and source_intervals == [(start, end - start)
           for start, end in zip(source_starts, source_ends)], "Generated fixture lost its exact VFR intervals.")
    markers = read_markers(source, len(SOURCE_TICKS))
    expect(markers == list(range(len(SOURCE_TICKS))), "Generated fixture marker IDs differ from their encoded IDs.")

    executable = bundle / "Contents/MacOS/ThemeGrade"
    executable_sha = digest(executable)
    build = json.loads((bundle / "Contents/Resources/BuildInfo.json").read_bytes())
    command = [str(executable), "--verify-video-workflow", str(workflow), str(source)]
    with (trial / "workflow.log").open("x") as log:
        subprocess.run(command, cwd=trial, env={"HOME": str(home), "TMPDIR": str(temp), "PATH": "/usr/bin:/bin"},
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120)
    expect(digest(source) == source_digest, "The native workflow changed the fixture source.")
    expect(digest(executable) == executable_sha, "The packaged executable changed during verification.")
    master, review = (workflow / source.stem / filename for filename in ("master.mov", "review.mp4"))
    codec, master_intervals = read_intervals(master)
    expect(codec == "prores" and master_intervals == source_intervals, "Master did not retain the source intervals.")
    expect(read_markers(master, len(markers)) == markers, "The source-timing master changed picture identity.")

    period = Fraction(1, REVIEW_RATE)
    review_intervals = [(index * period, period) for index in range(REVIEW_RATE)]
    expected = [source_marker_at(start, source_intervals, markers) for start, _ in review_intervals]
    midpoint = [source_marker_at(start + span / 2, source_intervals, markers) for start, span in review_intervals]
    duplicates = len(expected) - len(set(expected))
    dropped = sorted(set(markers) - set(expected))
    expect(duplicates and dropped and midpoint != expected, "The fixture must expose holds, drops and midpoint selection.")
    observed = verify_review(review, review_intervals, expected)

    # Preserve the delivery clock while shifting the pictures an output frame early.
    negative = trial / "shifted-review.mp4"
    ffmpeg("-i", str(review), "-vf", f"trim=start_frame=1,setpts=PTS-STARTPTS,tpad=stop=1:stop_mode=clone,{SET_COLOR}",
           *H264, str(negative))
    codec, shifted_intervals = read_intervals(negative)
    expect(codec == "h264" and shifted_intervals == review_intervals, "Negative control changed the review timing.")
    expect(read_markers(negative, len(expected)) == observed[1:] + observed[-1:],
           "Negative control did not shift only the images.")
    try:
        verify_review(negative, review_intervals, expected)
    except ValueError as error:
        expect(str(error).startswith("Review frame 0 depicts source marker"), str(error))
    else:
        raise ValueError("The picture oracle accepted an off-by-one review with correct timestamps.")

    return {
        "test_id": "T-MEDIA-02",
        "case": "explicit CFR review picture mapping",
        "status": "pass",
        "build": build,
        "executable_sha256": executable_sha,
        "host": platform.platform(),
        "ffprobe_version": subprocess.check_output(["ffprobe", "-version"], text=True, timeout=10).splitlines()[0],
        "ffmpeg_version": subprocess.check_output(["ffmpeg", "-version"], text=True, timeout=10).splitlines()[0],
        "command": command,
        "files": {str(path.relative_to(trial)): digest(path) for path in (source, master, review, negative)},
        "source_intervals": [{"pts": str(start), "duration": str(duration), "marker": marker}
                             for (start, duration), marker in zip(source_intervals, markers)],
        "review_intervals": [{"pts": str(start), "duration": str(duration), "marker": marker}
                             for (start, duration), marker in zip(review_intervals, observed)],
        "repeated_output_pictures": duplicates,
        "dropped_source_markers": dropped,
        "midpoint_would_change_pictures": sum(a != b for a, b in zip(midpoint, expected)),
        "negative_control": "correct timing, shifted pictures rejected",
    }

def require_verification_modes(bundle):
    info = bundle / "Contents/Resources/BuildInfo.json"
    if info.is_file() and json.loads(info.read_bytes()).get("verificationModes") is False:
        raise ValueError(f"{bundle} is a public package without verification modes. "
                         "Build a development package with tools/themegrade package.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("evidence", type=Path, help="new directory for generated files and the report")
    args = parser.parse_args()
    trial = args.evidence.resolve()
    require_verification_modes(args.bundle)
    report = run(args.bundle.resolve(strict=True), trial)
    (trial / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    print(f"Verified review sample holds, drops and the shifted-picture negative control. Evidence: {trial}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
