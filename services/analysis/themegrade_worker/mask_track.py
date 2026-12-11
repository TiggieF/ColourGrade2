"""The authorized staged worker adapter for classical source-mask tracking."""

from hashlib import sha256
from importlib.metadata import PackageNotFoundError, version as distribution_version
from importlib.util import find_spec
from pathlib import Path
import platform

import numpy as np

from .contracts import (
    SCHEMA, WorkerError, canonical_digest, canonical_json, digest, fields, integer, number, rational_time, require, uid,
)
from .images import luminance, read_image, srgb_encode
from .tracking import (
    Anchor, Invisible, MAX_AREA_RATIO, MAX_CENTROID_FRACTION, MAX_FRAMES, MAX_RASTER_EDGE, MAX_SECONDS, MAX_SOURCE_SAMPLES,
    MIN_CONFIDENCE, MIN_DIRECTION_IOU, REVIEW_STRIDE, SourceFrame, TrackedMask, track_sequence,
)

ADAPTER = "farneback_v1"
CREATION_VERSION = "tg-farneback-2"
DISTRIBUTION = "opencv-python-headless"
DIST_VERSION = "4.10.0.84"
OPEN_CV_VERSION = "4.10.0"
FARNEBACK_CONFIG = {
    "pyr_scale": 0.5, "levels": 3, "winsize": 21, "iterations": 3, "poly_n": 5, "poly_sigma": 1.2, "flags": 0,
}
MASK_U16 = "application/x-themegrade-mask-u16le"


def tracking_available():
    try:
        return distribution_version(DISTRIBUTION) == DIST_VERSION and find_spec("cv2") is not None
    except PackageNotFoundError:
        return False


def _farneback():
    require(tracking_available(), "The pinned headless OpenCV profile is unavailable.", "E_MODEL_UNAVAILABLE")
    try:
        import cv2
    except (ImportError, OSError) as error:
        raise WorkerError("E_MODEL_UNAVAILABLE", "The pinned headless OpenCV profile could not be loaded.") from error
    require(cv2.__version__ == OPEN_CV_VERSION, "The loaded OpenCV version does not match the tracking profile.", "E_VERSION")
    cv2.ocl.setUseOpenCL(False)
    # The macOS wheel uses GCD, where zero disables parallel dispatch and reports one thread.
    cv2.setNumThreads(0)
    build_info = cv2.getBuildInformation()
    parallel_framework = next((line.split(":", 1)[1].strip() for line in build_info.splitlines()
                               if line.strip().startswith("Parallel framework:")), "none")
    record = {
        "adapter_id": ADAPTER, "adapter_version": CREATION_VERSION,
        "opencv_version": cv2.__version__, "opencv_distribution_version": distribution_version(DISTRIBUTION),
        "cpu_backend": {"architecture": platform.machine(), "features": cv2.getCPUFeaturesLine(),
                        "parallel_framework": parallel_framework},
        "opencv_build_digest": sha256(build_info.encode()).hexdigest(),
        "threads": cv2.getNumThreads(), "opencl": cv2.ocl.useOpenCL(),
        "parameters": FARNEBACK_CONFIG,
        "review": {
            "min_confidence": MIN_CONFIDENCE, "max_area_ratio": MAX_AREA_RATIO,
            "max_centroid_diagonal_fraction": MAX_CENTROID_FRACTION, "checkpoint_frames": REVIEW_STRIDE,
            "min_direction_iou": MIN_DIRECTION_IOU,
        },
    }
    require(record["threads"] == 1 and not record["opencl"], "OpenCV CPU tracking profile could not be enabled.",
            "E_MODEL_UNAVAILABLE")

    def estimate(previous, current):
        try:
            return cv2.calcOpticalFlowFarneback(previous, current, None, **FARNEBACK_CONFIG)
        except cv2.error as error:
            raise WorkerError("E_UNSUPPORTED_MEDIA", "The tracking raster could not be processed by OpenCV.") from error

    return estimate, record


def _worker_build_digest():
    location = Path(__file__).parent
    worker = sha256()
    for path in sorted(location.rglob("*.py")):
        name = "services/analysis/themegrade_worker/" + path.relative_to(location).as_posix()
        worker.update(name.encode() + b"\0")
        worker.update(sha256(path.read_bytes()).digest())
    return worker.hexdigest()


def _wire_time(value):
    require(-(2**63) <= value.numerator <= (2**63) - 1 and value.denominator <= (2**31) - 1,
            "Tracking sample time cannot be represented.", "E_RESOURCE_LIMIT", subcode="TIME_OVERFLOW")
    return {"ticks": str(value.numerator), "timescale": value.denominator}


def _geometry(payload):
    width = integer(payload["width"], 1, MAX_RASTER_EDGE)
    height = integer(payload["height"], 1, MAX_RASTER_EDGE)
    source_width = integer(payload["source_width"], 1, 32768)
    source_height = integer(payload["source_height"], 1, 32768)
    longest = max(source_width, source_height)
    edge = min(longest, MAX_RASTER_EDGE)
    expected = (
        max(1, (2 * source_width * edge + longest) // (2 * longest)),
        max(1, (2 * source_height * edge + longest) // (2 * longest)),
    )
    require((width, height) == expected, "Tracking raster does not preserve oriented source geometry.")
    return width, height


def _timing(records, scope, check_cancel):
    require(type(records) is list and 1 <= len(records) <= MAX_FRAMES,
            "Tracking chunk must contain 1–7200 frames.", "E_RESOURCE_LIMIT")
    require(type(scope["source_range"]) is dict, "Tracking requires an exact source range.")
    start = rational_time(scope["source_range"]["start"])
    end = rational_time(scope["source_range"]["end"])
    require(end - start <= MAX_SECONDS, "Tracking duration exceeds 120 source seconds.", "E_RESOURCE_LIMIT")

    frames = []
    for record in records:
        check_cancel()
        fields(record, {"sample_index", "pts", "duration", "image"})
        frame = SourceFrame(integer(record["sample_index"], 0, MAX_SOURCE_SAMPLES - 1),
                            rational_time(record["pts"]), rational_time(record["duration"]))
        require(frame.duration > 0 and (not frames or (
            frame.sample_index == frames[-1].sample_index + 1 and frame.pts == frames[-1].end
        )), "Tracking frames must be in contiguous presentation order.", "E_UNSUPPORTED_MEDIA")
        _wire_time(frame.end)
        frames.append(frame)
    require(frames[0].pts == start and frames[-1].end == end,
            "Tracking chunk does not cover the frozen source range.", "E_OUT_OF_SCOPE")
    return frames


def _gray(frame, image, shape, scope, access):
    fields(image, {"artifact", "width", "height", "profile_id", "sample_encoding", "source_time", "linear_provenance"})
    require((image["height"], image["width"]) == shape and image["sample_encoding"] == "working_linear",
            "Tracking requires an oriented working-linear proxy at mask resolution.", "E_UNSUPPORTED_MEDIA")
    provenance = fields(image["linear_provenance"], {"source_sha256", "conversion_version", "source_time"})
    require(digest(provenance["source_sha256"]) == scope["source_sha256"]
            and rational_time(image["source_time"]) == frame.pts
            and rational_time(provenance["source_time"]) == frame.pts,
            "Tracking proxy does not match its scoped media and presentation time.", "E_OUT_OF_SCOPE")
    # Existing image admission checks provenance, encoding and finite RGBA samples after digest verification.
    pixels, _ = read_image(image, access, {"preview"})
    require(np.all(pixels[:, :, 3] == 1), "Tracking requires opaque video proxies.", "E_UNSUPPORTED_MEDIA")
    luma = np.clip(luminance(pixels[:, :, :3]), 0, 1)
    return np.floor(255 * srgb_encode(luma) + 0.5).astype(np.uint8)


def _anchors(records, positions, shape, access):
    require(type(records) is list and 1 <= len(records) <= len(positions),
            "Provide one or more approved or cached in-chunk tracking anchors.")
    anchors = {}
    for record in records:
        fields(record, {"sample_index", "mask", "review_event_id"}, {"cached_sample"})
        index = integer(record["sample_index"], 0, MAX_SOURCE_SAMPLES - 1)
        require(index in positions and index not in anchors, "Tracking anchor is outside the chunk or duplicated.")
        event = record["review_event_id"]

        def read_anchor(ref=record["mask"]):
            data = access.read(ref, expected_size=2 * shape[0] * shape[1], media_type=MASK_U16, roles={"mask"})
            return np.frombuffer(data, dtype="<u2").reshape(shape)

        review_event = uid(event) if event is not None else None
        if "cached_sample" not in record:
            anchors[index] = Anchor(read_anchor, review_event)
            continue
        require(len(records) == 1 and positions[index] in (0, len(positions) - 1),
                "Cached tracking requires a single seed at the chunk boundary.")
        cache = fields(record["cached_sample"], {"confidence", "frame_confidence", "provenance", "approved_origin_index"})
        provenance = fields(cache["provenance"], {"kind", "anchor_sample_indices", "direction", "review_event_id"})
        indices = provenance["anchor_sample_indices"]
        require(type(indices) is list and len(indices) == 1 and provenance["review_event_id"] == event,
                "Cached tracking provenance is invalid.")
        origin = integer(cache["approved_origin_index"], 0, MAX_SOURCE_SAMPLES - 1)
        prior_index = integer(indices[0], 0, MAX_SOURCE_SAMPLES - 1)
        kind, direction = provenance["kind"], provenance["direction"]
        require((kind == "manual_anchor" and direction == "none" and origin == prior_index == index and event is not None)
                or (kind == "propagated" and event is None and (
                    direction == "forward" and origin <= prior_index < index
                    or direction == "backward" and index < prior_index <= origin)),
                "Cached tracking seed does not carry valid anchor lineage.")
        confidence = access.read(cache["confidence"], expected_size=2 * shape[0] * shape[1],
                                 media_type=MASK_U16, roles={"mask"})
        cached = TrackedMask(b"", confidence, number(cache["frame_confidence"], MIN_CONFIDENCE, 1), "visible",
                             kind, (prior_index,), direction, review_event, last_reliable_sample_index=index)
        anchors[index] = Anchor(read_anchor, review_event, cached, origin)
    return anchors


def _explicit_invisibility(records, positions, anchors):
    require(type(records) is list and len(records) <= len(positions), "Too many invisible spans.")
    invisible = {}
    for record in records:
        fields(record, {"first_sample_index", "last_sample_index", "anchor_sample_indices", "review_event_id"})
        start = integer(record["first_sample_index"], 0, MAX_SOURCE_SAMPLES - 1)
        end = integer(record["last_sample_index"], start, MAX_SOURCE_SAMPLES - 1)
        indices = record["anchor_sample_indices"]
        require(start in positions and end in positions and type(indices) is list and 1 <= len(indices) <= 2,
                "Invisible span must name in-chunk boundaries and interval anchors.")
        indices = [integer(index, 0, MAX_SOURCE_SAMPLES - 1) for index in indices]
        require(indices == sorted(set(indices)) and all(index in positions for index in indices),
                "Invisible span anchors must be unique in-chunk sample indices.")
        approved = Invisible(tuple(indices), uid(record["review_event_id"]))
        for index in range(start, end + 1):
            require(index not in invisible and index not in anchors, "Invisible span overlaps another mark or manual anchor.")
            invisible[index] = approved
    return invisible


def _review_spans(frames, reasons):
    spans = []
    cursor = 0
    while cursor < len(frames):
        if not reasons[cursor][0]:
            cursor += 1
            continue
        first = frames[cursor]
        span_reasons = set()
        reliable_indices = set()
        while cursor < len(frames) and reasons[cursor][0]:
            flags, reliable = reasons[cursor]
            span_reasons.update(flags)
            if reliable is not None:
                reliable_indices.add(reliable)
            cursor += 1
        last = frames[cursor - 1]
        spans.append({
            "first_sample_index": first.sample_index, "last_sample_index": last.sample_index,
            "source_range": {"start": _wire_time(first.pts), "end": _wire_time(last.end)},
            "reasons": sorted(span_reasons), "last_reliable_sample_indices": sorted(reliable_indices),
        })
    return spans


def track_masks(payload, scope, access, check_cancel):
    fields(payload, {
        "frame_index_digest", "orientation_transform_digest", "mask_track_id", "revision_id",
        "source_width", "source_height", "width", "height", "feather_radius_px", "tracker",
        "frames", "anchors", "invisible_spans",
    })
    config = fields(payload["tracker"], {"adapter_id"})
    require(config["adapter_id"] == ADAPTER, "Unsupported mask tracking adapter.", "E_VERSION")
    width, height = _geometry(payload)
    frames = _timing(payload["frames"], scope, check_cancel)
    positions = {frame.sample_index: position for position, frame in enumerate(frames)}
    shape = (height, width)
    anchors = _anchors(payload["anchors"], positions, shape, access)
    invisible = _explicit_invisibility(payload["invisible_spans"], positions, anchors)
    estimate, tracker = _farneback()
    samples, diagnostics = [], []
    manifest = {
        "schema_version": SCHEMA, "source_asset_id": scope["source_asset_id"], "source_media_digest": scope["source_sha256"],
        "frame_index_digest": digest(payload["frame_index_digest"]),
        "orientation_transform_digest": digest(payload["orientation_transform_digest"]),
        "mask_track_id": uid(payload["mask_track_id"]), "revision_id": uid(payload["revision_id"]),
        "width": width, "height": height, "creation_method": ADAPTER, "creation_version": CREATION_VERSION,
        "feather_radius_px": number(payload["feather_radius_px"], 0, 32), "worker_build_digest": _worker_build_digest(),
        "adapter_config_digest": canonical_digest(tracker), "model_weights_digest": None, "samples": samples,
    }

    def read_gray(frame):
        return _gray(frame, payload["frames"][positions[frame.sample_index]]["image"], shape, scope, access)

    written = set()

    def write_plane(contents, output):
        plane_digest = sha256(contents).hexdigest()
        if plane_digest not in written:
            output.write(plane_digest + ".u16le", contents, MASK_U16, "mask")
            written.add(plane_digest)
        return plane_digest

    anchor_positions = sorted(positions[index] for index in anchors)
    reverse_frames = max(right - left - 1 for left, right in zip([-1, *anchor_positions], anchor_positions))
    with access.output_directory("mask-track") as output:
        with output.scratch(reverse_frames * 4 * width * height) as scratch:
            chosen = track_sequence(frames, anchors, invisible, read_gray, estimate, scratch, check_cancel)
            for frame, mask in zip(frames, chosen, strict=True):
                check_cancel()
                coverage = write_plane(mask.coverage, output)
                confidence = write_plane(mask.confidence, output)
                samples.append({
                    "sample_index": frame.sample_index, "pts": _wire_time(frame.pts),
                    "mask_blob_sha256": coverage, "confidence_blob_sha256": confidence,
                    "frame_confidence": mask.frame_confidence, "visibility_state": mask.visibility,
                    "anchor_provenance": {
                        "kind": mask.kind, "anchor_sample_indices": list(mask.anchor_indices),
                        "direction": mask.direction, "review_event_id": mask.review_event_id,
                    },
                })
                diagnostics.append((mask.review_reasons, mask.last_reliable_sample_index))
        spans = _review_spans(frames, diagnostics)
        manifest["review_state"] = "needs_review" if spans else "proposed"
        check_cancel()
        manifest_ref = output.write("manifest.json", canonical_json(manifest).encode(), "application/json", "manifest")
        return {
            "schema_version": SCHEMA, "manifest": manifest_ref, "planes_directory": output.relative_path,
            "review_spans": spans, "tracker": tracker,
        }
