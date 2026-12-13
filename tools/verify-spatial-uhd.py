#!/usr/bin/env python3
"""Generate and independently verify the native continuous UHD spatial benchmark."""

import argparse
import hashlib
import json
import os
import signal
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from fractions import Fraction
from math import floor, prod
from pathlib import Path
from statistics import median


WIDTH, HEIGHT, FPS = 3840, 2160, 24
SHORT_FRAMES, EXTENDED_FRAMES, MINUTE_FRAMES = 48, 144, 1_440
MINUTE_CYCLE = 120
PATCH_WIDTH, PATCH_HEIGHT = 544, 384
MOTION = ((600, 500, 12, -4), (3240, 500, -12, 4), (620, 1660, 14, -4), (3220, 1660, -14, 4))
TURN_FRAMES = (47, 43, 41, 45)
MINUTE_TURN_FRAMES = (20, 30, 60, 15)
EXPOSURES = (0.5, -0.5, 0.75, -0.75)
OPACITY = 0.75
SOAK_SECONDS = 900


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


def center_at(region, frame, frame_count):
    x, y, dx, dy = MOTION[region]
    if frame_count != SHORT_FRAMES:
        turn = (MINUTE_TURN_FRAMES if frame_count == MINUTE_FRAMES else TURN_FRAMES)[region]
        phase = frame % (2 * turn)
        frame = min(phase, 2 * turn - phase)
    return x + dx * frame, y + dy * frame


def make_fixture(destination, frame_count=SHORT_FRAMES):
    if frame_count == MINUTE_FRAMES:
        with tempfile.TemporaryDirectory(dir=destination.parent) as scratch:
            cycle = Path(scratch) / "Cycle.mp4"
            encode_motion(cycle, frame_count, MINUTE_CYCLE)
            subprocess.run([
                "ffmpeg", "-v", "error", "-nostdin", "-n", "-stream_loop", str(frame_count // MINUTE_CYCLE - 1),
                "-i", str(cycle), "-map", "0:v:0", "-c:v", "copy", "-movflags", "+write_colr+faststart", str(destination),
            ], check=True, timeout=120)
        return
    encode_motion(destination, frame_count, frame_count)


def encode_motion(destination, frame_count, encode_frames):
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
            for index in range(encode_frames):
                luma = bytearray(background)
                for region, rows in enumerate(patterns):
                    x, y = center_at(region, index, frame_count)
                    left = x - PATCH_WIDTH // 2
                    top = y - PATCH_HEIGHT // 2
                    for offset, row in enumerate(rows):
                        start = (top + offset) * WIDTH + left
                        luma[start:start + PATCH_WIDTH] = row
                stream.write(luma)
                stream.write(chroma)
        require(encoder.wait(timeout=30) == 0, "FFmpeg did not create the moving-region fixture.")


def prepare_minute_proxy(source, destination):
    # Check that the same decoded luma cycle represents the actual packets at all 1,440 source indices.
    packet_data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_packets", "-show_data_hash", "sha256",
        "-show_entries", "packet=data_hash", "-of", "json", str(source),
    ], timeout=60))
    hashes = [packet["data_hash"] for packet in packet_data["packets"]]
    require(len(hashes) == MINUTE_FRAMES and hashes == hashes[:MINUTE_CYCLE] * (MINUTE_FRAMES // MINUTE_CYCLE),
            "Encoded packets must repeat the verified tracking cycle exactly.")
    subprocess.run([
        "ffmpeg", "-v", "error", "-nostdin", "-n", "-i", str(source), "-map", "0:v:0",
        "-vf", "extractplanes=y,scale=512:288:flags=area", "-frames:v", str(MINUTE_CYCLE),
        "-pix_fmt", "gray", "-f", "rawvideo", str(destination),
    ], check=True, timeout=120)
    require(destination.stat().st_size == 512 * 288 * MINUTE_CYCLE, "Incomplete tracking proxy cycle.")


def media_timing(path, master, frame_count=SHORT_FRAMES):
    data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_frames",
        "-show_entries",
        "stream=codec_name,profile,pix_fmt,width,height,time_base,color_space,color_range,color_primaries,color_transfer:"
        "frame=best_effort_timestamp,duration,pkt_duration",
        "-of", "json", str(path),
    ], timeout=120 if frame_count == MINUTE_FRAMES else 30))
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
    require(pts == [Fraction(i, FPS) for i in range(frame_count)] and durations == [Fraction(1, FPS)] * frame_count,
            f"Incorrect exact frame intervals: {path}")


@contextmanager
def luma_frames(path, master, frame_count=SHORT_FRAMES, selected=None):
    require(sys.byteorder == "little", "The 10-bit luma verifier requires a little-endian host.")
    bytes_per_sample = 2 if master else 1
    frame_size = WIDTH * HEIGHT * bytes_per_sample
    filters = "extractplanes=y"
    if selected is not None:
        sample_filter = "+".join(f"eq(n,{sample})" for sample in selected)
        filters = f"select='{sample_filter}',{filters}"
    decoder = subprocess.Popen([
        "ffmpeg", "-v", "error", "-nostdin", "-i", str(path), "-map", "0:v:0", "-vf", filters,
        "-fps_mode", "passthrough", "-pix_fmt", "gray10le" if master else "gray", "-f", "rawvideo", "pipe:1",
    ], stdout=subprocess.PIPE)
    try:
        def read():
            for _ in range(frame_count if selected is None else len(selected)):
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


def verify_pixels(source, destination, frame_count=SHORT_FRAMES, selected=None):
    media_timing(destination, master=True, frame_count=frame_count)
    maximum_inside_error = maximum_outside_error = 0.0
    exterior_probes = 0
    with luma_frames(source, master=False, frame_count=frame_count, selected=selected) as original, \
            luma_frames(destination, master=True, frame_count=frame_count, selected=selected) as output:
        indices = range(frame_count) if selected is None else selected
        for index, before, after in zip(indices, original, output):
            outside = [(1920, 1080)]
            for region, ev in enumerate(EXPOSURES):
                x, y = center_at(region, index, frame_count)
                start = probe_mean(before, x, y, 1)
                require(abs(start - 112) <= 1, f"Fixture center is incorrect in region {region + 1}, frame {index}.")
                # Neutral BT.1886 luma, opacity blend in linear light, then limited range Y.
                target = 16 + (start - 16) * (1 + OPACITY * (2**ev - 1)) ** (1 / 2.4)
                error = abs(probe_mean(after, x, y, 4) - target)
                maximum_inside_error = max(maximum_inside_error, error)
                require(error <= 2.5, f"Wrong region {region + 1} grade in {destination.name}, frame {index}: {error:.2f} luma codes.")
                if frame_count != SHORT_FRAMES:
                    outside.extend(((x - 400, y), (x + 400, y)))
                else:
                    outside.append((x - (400 if MOTION[region][2] > 0 else -400), y))
            for x, y in outside:
                error = abs(probe_mean(after, x, y, 4) - probe_mean(before, x, y, 1))
                maximum_outside_error = max(maximum_outside_error, error)
                require(error <= 1, f"Exterior changed in {destination.name}, frame {index}: {error:.2f} luma codes.")
                exterior_probes += 1
    return {
        "mediaSHA256": digest(destination),
        "frames": frame_count,
        "lumaSampleCount": len(indices),
        "movingCoreProbes": len(indices) * len(MOTION),
        "exteriorProbes": exterior_probes,
        "maximumMovingCoreErrorLumaCodes8bit": maximum_inside_error,
        "maximumExteriorErrorLumaCodes8bit": maximum_outside_error,
    }


def minute_mask_planes(workflow, native, indices):
    objects = workflow / "Library/objects/sha256"

    def artifact(expected):
        require(len(expected) == 64 and all(c in "0123456789abcdef" for c in expected), "Invalid mask artifact digest.")
        data = (objects / expected[:2] / expected[2:4] / expected).read_bytes()
        require(hashlib.sha256(data).hexdigest() == expected, "Mask artifact digest mismatch.")
        return data

    manifests = []
    for digest_value in native["maskManifestSHA256"]:
        mask = json.loads(artifact(digest_value))
        require(mask["review_state"] == "approved" and mask["creation_method"] == "farneback_v1"
                and mask["source_media_digest"] == native["sourceSHA256"]
                and mask["frame_index_digest"] == native["frameIndexSHA256"]
                and (mask["width"], mask["height"]) == (512, 288), "The persisted mask is not bound to this native source.")
        require(len(mask["samples"]) == MINUTE_FRAMES, "The persisted mask does not cover the full minute.")
        for index, sample in enumerate(mask["samples"]):
            pts = sample["pts"]
            require(sample["sample_index"] == index and Fraction(int(pts["ticks"]), pts["timescale"]) == Fraction(index, FPS)
                    and sample["visibility_state"] == "visible" and sample["anchor_provenance"]["review_event_id"],
                    f"Unreviewed or misindexed frozen mask plane at sample {index}.")
        manifests.append(mask["samples"])

    result = {}
    for index in indices:
        planes = [artifact(samples[index]["mask_blob_sha256"]) for samples in manifests]
        require(all(len(plane) == 512 * 288 * 2 for plane in planes), f"Wrong mask plane size at sample {index}.")
        result[index] = tuple(memoryview(plane).cast("H") for plane in planes)
    return result


def bilinear_coverage(plane, x, y):
    u = min(511, max(0, (x + 0.5) * 512 / WIDTH - 0.5))
    v = min(287, max(0, (y + 0.5) * 288 / HEIGHT - 0.5))
    left, top = floor(u), floor(v)
    right, bottom = min(511, left + 1), min(287, top + 1)
    s, t = u - left, v - top
    upper = (1 - s) * plane[top * 512 + left] + s * plane[top * 512 + right]
    lower = (1 - s) * plane[bottom * 512 + left] + s * plane[bottom * 512 + right]
    return ((1 - t) * upper + t * lower) / 65_535


def expected_frozen_luma(source, planes, x, y):
    total = 0.0
    maximum_coverages = [0.0] * len(MOTION)
    for row in range(y - 5, y + 6):
        for column in range(x - 5, x + 6):
            coverages = [bilinear_coverage(plane, column, row) for plane in planes]
            maximum_coverages = [max(a, b) for a, b in zip(maximum_coverages, coverages)]
            gain = prod(1 + OPACITY * coverage * (2**ev - 1) for coverage, ev in zip(coverages, EXPOSURES))
            total += 16 + (source[row * WIDTH + column] - 16) * gain ** (1 / 2.4)
    return total / 121, maximum_coverages


def verify_minute_render(source, destination, selected, masks):
    media_timing(destination, master=True, frame_count=MINUTE_FRAMES)
    frozen_max = core_max = exterior_max = untouched_max = 0.0
    core_failures = exterior_failures = covered_exteriors = untouched_exteriors = 0
    first_failure = None
    with luma_frames(source, master=False, frame_count=MINUTE_FRAMES, selected=selected) as original, \
            luma_frames(destination, master=True, frame_count=MINUTE_FRAMES, selected=selected) as output:
        for index, before, after in zip(selected, original, output):
            cores = []
            exteriors = [(1920, 1080, None)]
            for region, ev in enumerate(EXPOSURES):
                x, y = center_at(region, index, MINUTE_FRAMES)
                cores.append((x, y, ev))
                exteriors.extend(((x - 400, y, None), (x + 400, y, None)))
            for x, y, ev in cores + exteriors:
                start = probe_mean(before, x, y, 1)
                actual = probe_mean(after, x, y, 4)
                frozen, coverages = expected_frozen_luma(before, masks[index], x, y)
                frozen_error = abs(actual - frozen)
                frozen_max = max(frozen_max, frozen_error)
                tolerance = 1 if ev is None else 2.5
                require(frozen_error <= tolerance, f"Wrong persisted-mask render in {destination.name}, frame {index}, ({x}, {y}).")
                if ev is None:
                    desired = start
                    if any(coverages):
                        covered_exteriors += 1
                    else:
                        untouched_exteriors += 1
                        untouched_max = max(untouched_max, abs(actual - start))
                    exterior_max = max(exterior_max, abs(actual - desired))
                    exterior_failures += abs(actual - desired) > tolerance
                else:
                    require(abs(start - 112) <= 1, f"Fixture center is incorrect at frame {index}, ({x}, {y}).")
                    desired = 16 + (start - 16) * (1 + OPACITY * (2**ev - 1)) ** (1 / 2.4)
                    core_max = max(core_max, abs(actual - desired))
                    core_failures += abs(actual - desired) > tolerance
                if first_failure is None and abs(actual - desired) > tolerance:
                    first_failure = {"sampleIndex": index, "x": x, "y": y, "actualLuma": actual,
                                     "desiredLuma": desired, "frozenMaskLuma": frozen, "maximumCoverageByLayer": coverages}

    return {
        "mediaSHA256": digest(destination),
        "frames": MINUTE_FRAMES,
        "lumaSampleCount": len(selected),
        "movingCoreProbes": len(selected) * len(MOTION),
        "exteriorProbes": covered_exteriors + untouched_exteriors,
        "maximumFrozenMaskRenderErrorLumaCodes8bit": frozen_max,
        "untouchedExteriorProbes": untouched_exteriors,
        "maximumUntouchedExteriorErrorLumaCodes8bit": untouched_max,
        "coveredExteriorProbes": covered_exteriors,
        "intendedGeometry": {
            "passed": core_failures == exterior_failures == 0,
            "coreFailures": core_failures,
            "exteriorFailures": exterior_failures,
            "maximumMovingCoreErrorLumaCodes8bit": core_max,
            "maximumExteriorErrorLumaCodes8bit": exterior_max,
            "firstFailure": first_failure,
        },
    }


def run(bundle, evidence, frame_count=SHORT_FRAMES):
    evidence.mkdir(parents=True)
    executable = bundle / "Contents/MacOS/ThemeGrade"
    source = evidence / "MovingNeutralUHD.mp4"
    workflow = evidence / "workflow"
    make_fixture(source, frame_count)
    media_timing(source, master=False, frame_count=frame_count)
    command = ["/usr/bin/time", "-l", str(executable), "--benchmark-video-spatial", str(source), str(workflow)]
    if frame_count == MINUTE_FRAMES:
        proxy = evidence / "TrackingCycle.gray"
        prepare_minute_proxy(source, proxy)
        command.extend(("--minute-uhd", str(proxy)))
        timeout = 2_400
    elif frame_count == EXTENDED_FRAMES:
        command.append("--extended-uhd")
        timeout = 900
    else:
        command.append("--continuous-uhd")
        timeout = 300
    measured_run(command, evidence / "run.log", timeout)
    verify_run(bundle, evidence, frame_count)


def measured_run(command, log_path, timeout):
    with log_path.open("wb") as log:
        with subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT, start_new_session=True) as benchmark:
            try:
                status = benchmark.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(benchmark.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                raise
        require(status == 0, f"Native benchmark exited with status {status}. See {log_path}.")


def verify_run(bundle, evidence, frame_count=SHORT_FRAMES):
    executable = bundle / "Contents/MacOS/ThemeGrade"
    source = evidence / "MovingNeutralUHD.mp4"
    workflow = evidence / "workflow"
    native = json.loads((workflow / "continuous-uhd.json").read_text())
    source_sha256 = digest(source)
    require(native["sourceSHA256"] == source_sha256 and native["sourceFrames"] == frame_count
            and native["activeLayerCountPerSourceFrame"] == [len(MOTION)] * frame_count
            and len(set(native["maskManifestSHA256"])) == len(MOTION),
            "The native frozen benchmark did not bind the four continuous masks.")
    names = ["continuous-1.mov", "continuous-2.mov", "continuous-3.mov"]
    selected = None
    exports = native["exports"]
    if frame_count == MINUTE_FRAMES:
        starts = list(range(0, frame_count, MINUTE_CYCLE))
        require(native["trackingChunkStartsPerLayer"] == [starts] * len(MOTION)
                and native["trackingProxyLumaSHA256"] == digest(evidence / "TrackingCycle.gray"),
                "Expected four assembled full-minute masks bound to the decoded tracking cycle.")
        targets = [0, 719, 720, 721, 1_439, 0]
        selected = {0, frame_count - 1}
        selected.update(start + offset for start in starts[1:] for offset in (-1, 0, 1))
        selected.update(second * FPS + (7 * second) % FPS for second in range(frame_count // FPS))
        selected = sorted(selected)
    elif frame_count == EXTENDED_FRAMES:
        require(native["trackingChunkStartsPerLayer"] == [[0, 63, 126]] * len(MOTION),
                "Expected four assembled masks with both reviewed chunk handoffs.")
        targets = [0, 62, 63, 64, 125, 126, 127, 143, 0]
    else:
        targets = [0, 23, 47, 12, 0]
    require(native["modelAssignmentSamples"] == targets and len(native["modelAssignments"]) == len(targets)
            and not native["displayPresentationMeasured"], "Incomplete viewport model assignment trace.")
    if frame_count != MINUTE_FRAMES:
        first, warm1, warm2, overlap, cancelled = exports
        require(overlap["playbackFrameCount"] == frame_count and overlap["playbackAssignmentsDuringFramePacking"] > 0,
                "The playback trace did not overlap the export or missed source samples.")
        require(0 < cancelled["packedFrameCount"] < frame_count and not (workflow / "continuous-cancel.mov").exists(),
                "Cancellation missed the in-flight export or published a final master.")
        names.append("continuous-playback.mov")
        exports = (first, warm1, warm2, overlap)
    require(len(exports) == len(names), "Unexpected number of timed masters.")
    verified = {}
    masks = minute_mask_planes(workflow, native, selected) if frame_count == MINUTE_FRAMES else None
    for name, export in zip(names, exports):
        if masks is not None:
            media = verify_minute_render(source, workflow / name, selected, masks)
        else:
            media = verify_pixels(source, workflow / name, frame_count)
        require(export["packedFrameCount"] == frame_count and export["outputSHA256"] == media["mediaSHA256"],
                f"Native export record disagrees with the independently verified master: {name}")
        verified[name] = media
    result = {
        "sourceSHA256": source_sha256,
        "executableSHA256": digest(executable),
        "bundledBuildInfo": json.loads((bundle / "Contents/Resources/BuildInfo.json").read_text()),
        "nativeReport": "workflow/continuous-uhd.json",
        "selectedLumaSamples": selected,
        "verifiedMasters": verified,
    }
    (evidence / "independent.json").write_text(json.dumps(result, indent=2) + "\n")
    if masks is not None:
        require(all(master["intendedGeometry"]["passed"] for master in verified.values()),
                "The frozen renders and exact intervals passed, but the tracked masks missed the intended geometry. See independent.json.")
    print(f"Independently verified exact UHD/24 intervals and four moving grades in {len(verified)} masters. Evidence: {evidence}")


def power_status():
    return subprocess.check_output(["/usr/bin/pmset", "-g", "ps"], text=True, timeout=10).strip()


def verify_thermal_soak(bundle, evidence, checkpoint):
    previous = json.loads((checkpoint / "independent.json").read_text())
    prepared = json.loads((checkpoint / "workflow/continuous-uhd.json").read_text())
    source = checkpoint / "MovingNeutralUHD.mp4"
    require(prepared["trackingChunkStartsPerLayer"] == [[0, 63, 126]] * len(MOTION)
            and prepared["sourceSHA256"] == previous["sourceSHA256"] == digest(source)
            and len(previous["verifiedMasters"]) == 4, "The checkpoint must pass the extended UHD verifier.")
    media_timing(source, master=False, frame_count=EXTENDED_FRAMES)
    executable = bundle / "Contents/MacOS/ThemeGrade"
    evidence.mkdir(parents=True)
    workflow = evidence / "workflow"
    command = ["/usr/bin/time", "-l", str(executable), "--benchmark-video-spatial", str(source), str(workflow),
               "--soak-uhd", str(checkpoint / "workflow/Library")]
    power_start = power_status()
    measured_run(command, evidence / "run.log", 1800)
    power_end = power_status()

    report = json.loads((workflow / "thermal-soak.json").read_text())
    bindings = ("sourceSHA256", "frameIndexSHA256", "recipeSHA256", "maskManifestSHA256", "activeLayerCountPerSourceFrame")
    require(all(report[key] == prepared[key] for key in bindings), "The sustained run changed the verified spatial grade.")
    require(report["minimumSeconds"] == SOAK_SECONDS and report["elapsedSeconds"] >= SOAK_SECONDS,
            "The timed export workload did not run for 15 minutes.")
    exports = report["exports"]
    require(len(exports) >= 3 and exports[-1]["completedSeconds"] == report["elapsedSeconds"], "Incomplete thermal trace.")
    previous_completion = 0
    for index, entry in enumerate(exports, start=1):
        name = f"soak-{index}.mov"
        run = entry["export"]
        require(entry["name"] == name and run["packedFrameCount"] == EXTENDED_FRAMES
                and entry["completedSeconds"] > previous_completion and run["outputSHA256"] == digest(workflow / name),
                f"Incomplete timed export or mismatched master: {name}")
        previous_completion = entry["completedSeconds"]

    midpoint = next(entry for entry in exports if entry["completedSeconds"] >= SOAK_SECONDS / 2)
    selected = [entry["name"] for entry in (exports[0], midpoint, exports[-1])]
    require(len(set(selected)) == 3, "Expected separate first, midpoint and last masters.")
    copied_source = workflow / "Fixture" / source.name
    require(digest(copied_source) == previous["sourceSHA256"], "The benchmark did not copy the verified source.")
    verified = {name: verify_pixels(copied_source, workflow / name, EXTENDED_FRAMES) for name in selected}
    third = len(exports) // 3
    first_median = median(entry["export"]["totalMS"] for entry in exports[:third])
    last_median = median(entry["export"]["totalMS"] for entry in exports[-third:])
    result = {
        "checkpointReportSHA256": digest(checkpoint / "workflow/continuous-uhd.json"),
        "sourceSHA256": report["sourceSHA256"],
        "executableSHA256": digest(executable),
        "bundledBuildInfo": json.loads((bundle / "Contents/Resources/BuildInfo.json").read_text()),
        "nativeReport": "workflow/thermal-soak.json",
        "powerBefore": power_start,
        "powerAfter": power_end,
        "timedSeconds": report["elapsedSeconds"],
        "publishedMasters": len(exports),
        "firstThirdMedianExportMS": first_median,
        "lastThirdMedianExportMS": last_median,
        "lastThirdDriftPercent": 100 * (last_median / first_median - 1),
        "verifiedMasters": verified,
    }
    (evidence / "independent.json").write_text(json.dumps(result, indent=2) + "\n")
    print(f"Verified {report['elapsedSeconds']:.2f}s of continuous four-layer UHD export. Evidence: {evidence}")

def require_verification_modes(bundle):
    info = bundle / "Contents/Resources/BuildInfo.json"
    if info.is_file() and json.loads(info.read_bytes()).get("verificationModes") is False:
        raise ValueError(f"{bundle} is a public package without verification modes. "
                         "Build a development package with tools/themegrade package.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("evidence", type=Path)
    workload = parser.add_mutually_exclusive_group()
    workload.add_argument("--extended", action="store_true", help="Verify six seconds and assemble three tracked chunks per layer.")
    workload.add_argument("--minute", action="store_true", help="Track and export one 60-second UHD source three times.")
    workload.add_argument("--soak-from", type=Path, metavar="CHECKPOINT",
                          help="Sustain UHD export for 15 minutes using a passed --extended evidence directory.")
    arguments = parser.parse_args()
    try:
        bundle = arguments.bundle.resolve(strict=True)
        require_verification_modes(bundle)
        evidence = arguments.evidence.resolve()
        if arguments.soak_from:
            verify_thermal_soak(bundle, evidence, arguments.soak_from.resolve(strict=True))
        else:
            frames = MINUTE_FRAMES if arguments.minute else EXTENDED_FRAMES if arguments.extended else SHORT_FRAMES
            run(bundle, evidence, frames)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit(str(exc))
