"""Independent checks on development FCPXML, rendered video and complete-grade LUT exports."""

import argparse
import array
from fractions import Fraction
from functools import lru_cache
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET


REVIEWED_DTD = "32cbad28022f9a2033acdc25d0583b16d2e12745dc5efe4fa8f16e27aa59ff53"


def expect(condition, detail):
    if not condition:
        raise ValueError(detail)


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for block in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def recorded_time(value):
    return Fraction(int(value["ticks"]), value["timescale"])


def time_span(value):
    return recorded_time(value["start"]), recorded_time(value["end"])


def xml_time(element, name, default=None):
    value = element.get(name, default)
    expect(value is not None and value.endswith("s"), f"Invalid {name} in {element.tag}.")
    return Fraction(value[:-1])


def validated_xml(path, dtd):
    expect(path.stat().st_size <= 64 * 1024 * 1024, f"XML exceeds the local size bound: {path}")
    raw = path.read_bytes()
    for declaration in re.findall(rb"<!\s*(?:DOCTYPE|ENTITY)[^>]*>", raw, flags=re.I):
        expect(declaration == b"<!DOCTYPE fcpxml>", "Only a bare local FCPXML DOCTYPE is supported.")
    subprocess.run(["xmllint", "--nonet", "--noout", "--dtdvalid", dtd.as_uri(), str(path)], check=True, timeout=60)
    root = ET.fromstring(raw)
    expect(root.tag == "fcpxml" and root.get("version") == "1.10", "Expected FCPXML 1.10.")
    return root


def file_reference(asset, parent):
    media = asset.find("media-rep")
    expect(media is not None, f"Missing media representation for {asset.get('id')}.")
    reference = media.attrib["src"]
    url = urlsplit(reference)
    expect(url.scheme in ("", "file") and url.netloc in ("", "localhost")
           and not (url.query or url.fragment), f"Nonlocal reference: {reference}")
    return (parent / unquote(url.path)).resolve(strict=True)


def timeline_spans(sequence):
    origin = xml_time(sequence, "tcStart", "0s")
    spine = sequence.find("spine")
    spine_offset = xml_time(spine, "offset", "0s")
    cursor = Fraction(0)
    spans = []
    for item in spine:
        start = xml_time(item, "offset", "0s") + spine_offset - origin
        expect(start == cursor, "Primary storyline must account for every interval with an edit or explicit gap.")
        cursor = start + xml_time(item, "duration")
        spans.append((item, start, cursor))
    return spans


@lru_cache
def probe(path):
    report = json.loads(subprocess.check_output(
        ["ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", str(path)], timeout=60))
    return report


def stream(path, kind):
    return next((item for item in probe(path)["streams"] if item["codec_type"] == kind), None)


@lru_cache
def video_intervals(path):
    video = stream(path, "video")
    unit = Fraction(video["time_base"])
    report = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_entries",
        "frame=best_effort_timestamp,duration,pkt_duration", "-of", "json", str(path)
    ], timeout=60))
    return [(int(frame["best_effort_timestamp"]) * unit, int(frame.get("duration") or frame["pkt_duration"]) * unit)
            for frame in report["frames"]]


@lru_cache
def pcm(path):
    return subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", str(path), "-map", "0:a:0", "-c:a", "pcm_s24le", "-f", "s24le", "pipe:1"
    ], timeout=60)


def check_prores(path, width, height):
    video = stream(path, "video")
    expect(video is not None and video["codec_name"] == "prores" and video["profile"] == "HQ"
           and video["pix_fmt"] == "yuv422p10le", f"Expected 10-bit ProRes 422 HQ in {path.name}.")
    expect((video["width"], video["height"]) == (width, height) and rotation(video) == 0,
           f"Expected baked upright dimensions in {path.name}.")
    expect(all(video[key] == "bt709" for key in ("color_space", "color_primaries", "color_transfer")),
           f"Missing Rec.709 tags in {path.name}.")


def rotation(video):
    data = next((item for item in video.get("side_data_list", []) if item["side_data_type"] == "Display Matrix"), {})
    return int(data.get("rotation", 0)) % 360


def tagged_timecode(path, frame_duration):
    report = probe(path)
    tags = [item.get("tags", {}) for item in [report["format"], *report["streams"]]]
    value = next((item["timecode"] for item in tags if "timecode" in item), None)
    if value is None:
        return None
    match = re.fullmatch(r"(\d+):(\d\d):(\d\d)([:;])(\d\d)", value)
    expect(match is not None, "Expected an HH:MM:SS:FF or HH:MM:SS;FF timecode.")
    hour, minute, second, frame = map(int, (match[1], match[2], match[3], match[5]))
    nominal_rate = round(1 / frame_duration)
    expect(minute < 60 and second < 60 and frame < nominal_rate, "Timecode components exceed the source rate.")
    minutes = hour * 60 + minute
    frame_number = (minutes * 60 + second) * nominal_rate + frame
    drop = match[4] == ";"
    if drop:
        expect(nominal_rate in (30, 60) and frame_duration == Fraction(1001, nominal_rate * 1000),
               "Drop-frame timecode needs a 30000/1001 or 60000/1001 picture rate.")
        dropped = nominal_rate // 15
        expect(minute % 10 == 0 or second != 0 or frame >= dropped, "Timecode names a skipped frame label.")
        frame_number -= dropped * (minutes - minutes // 10)
    return frame_number * frame_duration, drop


def check_story_metadata(before, after, input_origin, output_origin, old_assets, new_assets, original_dir, bundle):
    old_items, new_items = list(before), list(after)
    expect(len(old_items) == len(new_items), "The number of markers, keywords or connected clips changed.")
    for old, new in zip(old_items, new_items):
        expect(old.tag == new.tag, "Story element order changed.")
        if old.tag in ("marker", "keyword"):
            expect(xml_time(old, "start") - input_origin == xml_time(new, "start") - output_origin,
                   f"{old.tag} moved relative to its cut.")
            expect({k: v for k, v in old.attrib.items() if k not in ("start", "duration")}
                   == {k: v for k, v in new.attrib.items() if k not in ("start", "duration")}
                   and xml_time(old, "duration", "0s") == xml_time(new, "duration", "0s"),
                   f"{old.tag} text or duration changed.")
        elif old.tag == "asset-clip":
            expect(xml_time(old, "offset") - input_origin == xml_time(new, "offset") - output_origin,
                   "Connected audio moved relative to its parent cut.")
            expect(all(xml_time(old, key) == xml_time(new, key) for key in ("start", "duration"))
                   and all(old.get(key) == new.get(key) for key in ("lane", "audioRole")),
                   "Connected audio source trim or role changed.")
            expect(file_reference(old_assets[old.attrib["ref"]], original_dir)
                   == file_reference(new_assets[new.attrib["ref"]], bundle),
                   "Connected audio's original media reference changed.")
        else:
            raise ValueError(f"Unexpected story element in the fixture: {old.tag}")


def verify_fcpxml(original, bundle, dtd):
    output = bundle / "Info.fcpxml"
    manifest = json.loads((bundle / "ThemeGrade-Manifest.json").read_text())
    expect(sha256(dtd) == manifest["dtdSHA256"] == REVIEWED_DTD, "The reviewed DTD identity changed.")
    expect(sha256(original) == manifest["originalXMLSHA256"] and sha256(output) == manifest["outputXMLSHA256"],
           "XML digests do not match the return receipt.")
    before, after = (validated_xml(path, dtd) for path in (original, output))
    old_project, new_project = before.find(".//project"), after.find(".//project")
    expect(old_project.get("uid") != new_project.get("uid") == manifest["projectUID"]
           and old_project.get("id") != new_project.get("id")
           and new_project.get("name") == manifest["projectName"], "The return did not create a distinct project.")
    old_sequence, new_sequence = (item.find("sequence") for item in (old_project, new_project))
    expect(all(old_sequence.get(key) == new_sequence.get(key) for key in ("tcStart", "tcFormat", "audioRate")),
           "The returned sequence timecode or audio declarations changed.")
    expect(xml_time(old_sequence.find("spine"), "offset", "0s") == xml_time(new_sequence.find("spine"), "offset", "0s"),
           "The returned sequence spine offset changed.")
    old_spans, new_spans = map(timeline_spans, (old_sequence, new_sequence))
    expect([(item.tag, start, end) for item, start, end in old_spans]
           == [(item.tag, start, end) for item, start, end in new_spans], "Cut/gap timeline intervals changed.")
    old_assets, new_assets = ({asset.attrib["id"]: asset for asset in document.findall("resources/asset")}
                              for document in (before, after))
    occurrences = iter(manifest["occurrences"])
    report = []
    for (old, start, end), (new, _, _) in zip(old_spans, new_spans):
        expect(old.get("name") == new.get("name") and old.get("enabled", "1") == new.get("enabled", "1")
               and old.get("srcEnable", "all") == new.get("srcEnable", "all"),
               "Cut name, enabled state or source components changed.")
        if old.tag == "gap":
            continue
        record = next(occurrences)
        old_start, new_start = (xml_time(item, "start") for item in (old, new))
        check_story_metadata(old, new, old_start, new_start, old_assets, new_assets, original.parent, bundle)
        old_asset, new_asset = old_assets[old.attrib["ref"]], new_assets[new.attrib["ref"]]
        source = file_reference(old_asset, original.parent)
        replacement = file_reference(new_asset, bundle)
        expect(replacement.is_relative_to((bundle / "Media").resolve()) and replacement != source
               and sha256(replacement) == record["replacementSHA256"]
               and sha256(source) == record["binding"]["sourceSHA256"], "A picture link or digest changed.")
        source_frames, output_frames = map(video_intervals, (source, replacement))
        first, grid = source_frames[0]
        source_end = sum(source_frames[-1])
        data_start = xml_time(old_asset, "start", "0s")
        timecode = tagged_timecode(source, grid)
        original_timecode = record.get("originalTimecode")
        if timecode is None:
            expect(data_start == 0 and original_timecode is None, "A source with no timecode must use a zero asset origin.")
        else:
            expected_origin, drop = timecode
            expect(expected_origin == data_start and original_timecode is not None
                   and recorded_time(original_timecode["first"]) == data_start
                   and recorded_time(original_timecode["last"]) == data_start + source_frames[-1][0] - first
                   and original_timecode["dropFrame"] == drop, "Original XML, QuickTime and receipt timecode disagree.")
        edited_start = first + old_start - data_start
        edited_end = edited_start + end - start
        handles = record["binding"]["handles"]
        requested = recorded_time(handles["requested"])
        requested_start, requested_end = edited_start - requested, edited_end + requested
        bounded_start, bounded_end = max(first, requested_start), min(source_end, requested_end)
        boundaries = [position for position, _ in source_frames] + [source_end]
        expect(edited_start in boundaries and edited_end in boundaries, "Original trims are off the decoded frame grid.")
        render_start = next(position for position in boundaries if position >= bounded_start)
        render_end = next(position for position in reversed(boundaries) if position <= bounded_end)
        before_aligned, after_aligned = render_start != bounded_start, render_end != bounded_end
        expect(time_span(handles["edited_range"]) == (edited_start, edited_end)
               and time_span(handles["export_range"]) == (render_start, render_end)
               and recorded_time(handles["supplied_before"]) == edited_start - render_start
               and recorded_time(handles["supplied_after"]) == render_end - edited_end
               and handles["before_source_limited"] == (requested_start < first)
               and handles["after_source_limited"] == (requested_end > source_end)
               and handles["before_frame_aligned"] == before_aligned and handles["after_frame_aligned"] == after_aligned,
               "The receipt must describe exact available whole-frame handles and any clipping or rounding.")
        expected_frames = [(position - render_start, length) for position, length in source_frames
                           if render_start <= position < render_end]
        expect(output_frames == expected_frames, "The replacement does not preserve every source presentation interval.")
        replacement_origin = xml_time(new_asset, "start", "0s")
        retained = tagged_timecode(replacement, grid)
        retained_origin, retained_drop = retained or (Fraction(0), False)
        expect(replacement_origin == retained_origin
               and record["preservesSourceTimecode"] == (retained is not None)
               and new.get("tcFormat", "NDF") == ("DF" if retained_drop else "NDF")
               and new_start - replacement_origin == edited_start - render_start,
               "Replacement timecode or source trim does not describe the actual rebased media.")
        expect(time_span(record["timelineRange"]) == (start, end), "Receipt timeline range disagrees with the XML.")
        original_video = stream(source, "video")
        orientation = rotation(original_video)
        dimensions = (original_video["width"], original_video["height"])
        check_prores(replacement, *(dimensions[::-1] if orientation in (90, 270) else dimensions))
        cut_report = {"clip": new.get("name"), "frames": len(output_frames), "source_rotation": orientation,
                      "timecode_rebased": timecode is not None and retained is None,
                      "source_timecode_format": ("DF" if timecode[1] else "NDF") if timecode else None,
                      "timeline_frames": [str(start / grid), str(end / grid)],
                      "edited_source_frames": [boundaries.index(edited_start), boundaries.index(edited_end)],
                      "export_source_frames": [boundaries.index(render_start), boundaries.index(render_end)],
                      "requested_handle_seconds": str(requested), "frame_aligned_handles": [before_aligned, after_aligned]}
        audio = record.get("linkedAudio")
        if old.get("srcEnable", "all") != "video" and old_asset.get("hasAudio", "0") == "1":
            expect(audio is not None and new_asset.get("hasAudio") == "1"
                   and int(new_asset.attrib["audioChannels"]) == audio["channels"] == int(old_asset.attrib["audioChannels"])
                   and int(new_asset.attrib["audioRate"]) == audio["sampleRate"] == int(old_asset.attrib["audioRate"]),
                   "The replacement lost the original linked audio declarations.")
            start_sample, end_sample, digest = check_pcm_slice(source, replacement, render_start - first,
                                                               render_end - first, allow_rounding=True)
            rate = audio["sampleRate"]
            start_rounding = Fraction(start_sample, rate) - render_start + first
            end_rounding = Fraction(end_sample, rate) - render_end + first
            expect(audio["samples"] == end_sample - start_sample
                   and recorded_time(audio["startRoundingDisplacement"]) == start_rounding
                   and recorded_time(audio["endRoundingDisplacement"]) == end_rounding,
                   "Receipt PCM rounding and sample count differ from the independent slice.")
            cut_report.update(pcm_source_samples=[start_sample, end_sample], pcm_sha256=digest,
                              pcm_rate=rate, pcm_channels=audio["channels"],
                              pcm_start_rounding=str(start_rounding), pcm_end_rounding=str(end_rounding))
        else:
            expect(audio is None and new_asset.get("hasAudio", "0") == "0"
                   and not any(key in new_asset.attrib for key in ("audioSources", "audioChannels", "audioRate"))
                   and stream(replacement, "audio") is None, "A picture-only replacement introduced audio.")
            cut_report["pcm_source_samples"] = None
        report.append(cut_report)
    expect(next(occurrences, None) is None, "Unexpected replacement in the receipt.")
    return {
        "local_dtd": REVIEWED_DTD, "cuts": report,
        "sequence_timecode_format": old_sequence.get("tcFormat"),
        "sequence_timecode_origin": str(xml_time(old_sequence, "tcStart", "0s")),
        "markers_verified": len(old_sequence.findall("spine/asset-clip/marker")),
        "keywords_verified": len(old_sequence.findall("spine/asset-clip/keyword")),
        "connected_audio_anchors_verified": len(old_sequence.findall("spine/asset-clip/asset-clip")),
    }


def check_pcm_slice(source, output, start, end, *, allow_rounding=False):
    original, rendered = (stream(path, "audio") for path in (source, output))
    expect(original is not None and rendered is not None, "A required linked audio stream is missing.")
    rate, channels = int(original["sample_rate"]), original["channels"]
    expect(int(rendered["sample_rate"]) == rate and rendered["channels"] == channels
           and rendered["codec_name"] == "pcm_s24le", "The replacement PCM rate, channel count or encoding changed.")
    for path, audio in ((source, original), (output, rendered)):
        audio_start = int(audio.get("start_pts", 0)) * Fraction(audio["time_base"])
        expect(audio_start == video_intervals(path)[0][0], "The fixture requires coincident picture and PCM starts.")
    first, after = start * rate, end * rate
    expect(0 <= first < after, "Expected a positive source PCM slice.")
    if allow_rounding:
        first, after = (math.floor(value + Fraction(1, 2)) for value in (first, after))
    else:
        expect(first.denominator == after.denominator == 1, "The expected PCM endpoints are not sample-aligned.")
    step = channels * 3
    expected = pcm(source)[int(first) * step:int(after) * step]
    actual = pcm(output)
    expect(len(actual) == int(after - first) * step and actual == expected, "Rendered PCM differs from the exact source slice.")
    return int(first), int(after), hashlib.sha256(actual).hexdigest()


def verify_rendered(source, output):
    original_video = stream(source, "video")
    expect(original_video is not None and rotation(original_video) % 90 == 0,
           "The rendered-media fixture requires a supported right-angle orientation.")
    width, height = original_video["width"], original_video["height"]
    if rotation(original_video) % 180 == 90:
        width, height = height, width
    check_prores(output, width, height)
    input_frames, output_frames = map(video_intervals, (source, output))
    def relative(frames):
        return [(time - frames[0][0], duration) for time, duration in frames]
    expect(relative(output_frames) == relative(input_frames), "Standalone master frame intervals changed.")
    report = {"frames": len(output_frames), "output": output.name, "codec": "ProRes 422 HQ", "profile": "Rec.709"}
    if stream(source, "audio") is not None:
        _, end, digest = check_pcm_slice(source, output, 0, sum(relative(input_frames)[-1]))
        report.update(pcm_samples=end, pcm_sha256=digest)
    else:
        expect(stream(output, "audio") is None, "The source is silent but the export contains an audio stream.")
    return report


def read_rgb(path, *, lut_directory=None):
    video = stream(path, "video")
    expect(video is not None, "Expected a still image for LUT verification.")
    width, height = video["width"], video["height"]
    pixel_format = video["pix_fmt"]
    # Keep the decoder's integer RGB codes. A direct swscale conversion to
    # gbrpf32le can turn e.g. 100/255 into 100/256 before the LUT even runs.
    if pixel_format not in ("rgb24", "rgba", "rgb48be", "rgba64be", "rgb48le", "rgba64le"):
        # JPEG and palette stills need a colour conversion before normalization.
        pixel_format = "rgb24" if video["codec_name"] == "mjpeg" or pixel_format == "pal8" else "rgb48le"
    depth = 8 if pixel_format in ("rgb24", "rgba") else 16
    stride = 4 if pixel_format.startswith("rgba") else 3
    raw = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", str(path), "-frames:v", "1", "-c:v", "rawvideo",
        "-pix_fmt", pixel_format, "-f", "rawvideo", "pipe:1"
    ], timeout=60)
    samples = array.array("B" if depth == 8 else "H")
    samples.frombytes(raw)
    expect(len(samples) == width * height * stride, "Unexpected decoded integer sample count.")
    if depth == 16 and pixel_format.endswith("be") != (sys.byteorder == "big"):
        samples.byteswap()
    peak = (1 << depth) - 1
    pixels = array.array("f", (code / peak for channel in (1, 2, 0) for code in samples[channel::stride]))
    if lut_directory is None:
        return pixels

    if sys.byteorder != "little":
        pixels.byteswap()
    filtered = subprocess.check_output([
        "ffmpeg", "-v", "error", "-filter_threads", "1", "-f", "rawvideo", "-pixel_format", "gbrpf32le",
        "-video_size", f"{width}x{height}", "-i", "pipe:0", "-vf", "lut3d=grade.cube:interp=trilinear",
        "-frames:v", "1", "-c:v", "rawvideo", "-pix_fmt", "gbrpf32le", "-f", "rawvideo", "pipe:1"
    ], input=pixels.tobytes(), cwd=lut_directory, timeout=60)
    result = array.array("f")
    result.frombytes(filtered)
    if sys.byteorder != "little":
        result.byteswap()
    return result


def verify_lut(source, output, bundle):
    manifest = json.loads((bundle / "manifest.json").read_text())
    cube = bundle / "grade.cube"
    expect(sha256(cube) == manifest["cube_sha256"] and manifest["vertex_order"] == "r_fastest"
           and manifest["intended_placement"] == "apply_once_to_declared_encoded_input"
           and manifest["grade_scope"] == "complete_grade"
           and manifest["input_profile_id"] == manifest["output_profile_id"] == "srgb_display_v1",
           "The LUT does not describe a verified complete sRGB-to-sRGB grade.")
    original, graded = stream(source, "video"), stream(output, "video")
    expect(original and graded and all(original[key] == graded[key] for key in ("width", "height")),
           "LUT and rendered output geometries differ.")
    with tempfile.TemporaryDirectory(prefix="themegrade-lut-oracle-") as temporary:
        shutil.copyfile(cube, Path(temporary) / "grade.cube")
        external = read_rgb(source, lut_directory=temporary)
    rendered = read_rgb(output)
    expect(len(external) == len(rendered) and len(rendered) > 0, "LUT and rendered output geometries differ.")
    expect(all(math.isfinite(value) for value in external), "LUT produced non-finite samples.")
    errors = sorted(abs(actual - grade) for actual, grade in zip(external, rendered))
    index = 0.99 * (len(errors) - 1)
    lower, upper = math.floor(index), math.ceil(index)
    p99 = errors[lower] + (index - lower) * (errors[upper] - errors[lower])
    expect(errors[-1] <= 0.005 and p99 <= 0.0015,
           f"External trilinear LUT output exceeds the colour error bounds (max {errors[-1]:.7g}, p99 {p99:.7g}).")
    return {"consumer": "FFmpeg lut3d trilinear", "grid_size": manifest["grid_size"], "channel_samples": len(errors),
            "max_abs_error": errors[-1], "p99_abs_error": p99}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    routes = parser.add_subparsers(dest="route", required=True)
    for route, names, verify in [
        ("fcpxml", ("original", "bundle", "dtd"), verify_fcpxml),
        ("rendered", ("source", "output"), verify_rendered),
        ("lut", ("source", "output", "bundle"), verify_lut),
    ]:
        command = routes.add_parser(route)
        for name in names:
            command.add_argument(name, type=Path)
        command.set_defaults(run=verify, paths=names)
    options = parser.parse_args()
    try:
        paths = [getattr(options, name).resolve(strict=True) for name in options.paths]
        report = options.run(*paths)
    except (ValueError, OSError, subprocess.SubprocessError, KeyError, StopIteration) as error:
        parser.exit(1, f"Editor interchange check failed: {error}\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
