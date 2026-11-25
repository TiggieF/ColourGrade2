"""Exact-time P2 shot proposals from the baseline histogram detector."""

from fractions import Fraction

import numpy as np

from .contracts import ENGINE, SCHEMA, WorkerError, decimal, digest, fields, integer, rational_time, require, version
from .images import area_resample, read_image, srgb_encode
from .protocol import JSONError, MAX_BODY, unpack

DETECTOR = "tg-shot-histogram-1"
PROXY_WIDTH = 160
PROXY_HEIGHT = 90
MAX_FRAMES = 108_000
MAX_PROXY_FRAMES_PER_REQUEST = 512
REPRESENTATIVE_BUDGET = 96
CUT = Fraction(1, 2)
FLASH_RETURN = Fraction(1, 10)
TIMING_FIELDS = {"sample_index", "pts", "duration"}
HISTOGRAM_FIELDS = {"histogram", "pixel_count"}


def _wire_time(value):
    require(-(2**63) <= value.numerator <= (2**63) - 1 and value.denominator <= (2**31) - 1,
            "Computed sample boundary cannot be represented.", "E_RESOURCE_LIMIT", subcode="TIME_OVERFLOW")
    return {"ticks": str(value.numerator), "timescale": value.denominator}


def _proxy_geometry(width, height):
    # Fit the complete oriented image into the analysis canvas, rounding the
    # derived extent to the closest pixel with halves upward.
    if PROXY_WIDTH * height <= PROXY_HEIGHT * width:
        return PROXY_WIDTH, max(1, (2 * PROXY_WIDTH * height + width) // (2 * width))
    return max(1, (2 * PROXY_HEIGHT * width + height) // (2 * height)), PROXY_HEIGHT


def _proxy_histogram(frame, scope, access):
    image = frame["image"]
    pixels, _ = read_image(image, access, {"preview", "source"})
    if image["sample_encoding"] == "working_linear":
        require(image["linear_provenance"]["source_sha256"] == scope["source_sha256"],
                "Working-linear frame does not match the scoped video.", "E_OUT_OF_SCOPE")
    if image.get("source_time") is not None:
        require(rational_time(image["source_time"]) == rational_time(frame["pts"]),
                "Image provenance does not match its presentation timestamp.", "E_OUT_OF_SCOPE")
    if image["sample_encoding"] == "working_linear":
        require(image.get("source_time") is not None, "Working-linear video derivative lacks its source timestamp.")
    require(bool((pixels[:, :, 3] == 1).all()), "Shot analysis requires opaque video samples.", "E_UNSUPPORTED_MEDIA")
    valid = frame.get("valid_rect")
    if valid is None:
        width, height = _proxy_geometry(image["width"], image["height"])
        proxy = area_resample(pixels[:, :, :3], width, height)
    else:
        fields(valid, {"x", "y", "width", "height"})
        require((image["width"], image["height"]) == (PROXY_WIDTH, PROXY_HEIGHT),
                "Only a 160 by 90 proxy can declare an analysis letterbox.")
        x, y = integer(valid["x"], 0, PROXY_WIDTH - 1), integer(valid["y"], 0, PROXY_HEIGHT - 1)
        width = integer(valid["width"], 1, PROXY_WIDTH - x)
        height = integer(valid["height"], 1, PROXY_HEIGHT - y)
        proxy = pixels[y:y + height, x:x + width, :3]
    encoded = srgb_encode(np.clip(proxy, 0, 1))
    bins = np.minimum(7, np.floor(encoded * 8).astype(np.int64)).reshape(-1, 3)
    indices = bins[:, 0] + 8 * (bins[:, 1] + 8 * bins[:, 2])
    return np.bincount(indices, minlength=512), width * height


def _timing(frame):
    index = integer(frame["sample_index"], 0, MAX_FRAMES - 1)
    pts = rational_time(frame["pts"])
    duration = rational_time(frame["duration"])
    require(duration > 0, "Presentation frame duration must be positive.", "E_UNSUPPORTED_MEDIA")
    _wire_time(pts + duration)
    return index, pts, duration


def _scope_bounds(scope):
    mapping = scope["source_range"]
    require(type(mapping) is dict, "Shot analysis requires an exact source range.")
    return rational_time(mapping["start"]), rational_time(mapping["end"])


def _walk_proxy_frames(frames, scope, access, check_cancel):
    require(type(frames) is list and 1 <= len(frames) <= MAX_PROXY_FRAMES_PER_REQUEST,
            "Provide 1–512 proxy frames per analysis request. Use histogram batches for longer clips.",
            "E_RESOURCE_LIMIT")
    source_start, source_end = _scope_bounds(scope)
    prior_index = prior_end = None
    for frame in frames:
        check_cancel()
        fields(frame, TIMING_FIELDS | {"image"}, {"valid_rect"})
        index, pts, duration = _timing(frame)
        if prior_index is not None:
            require(index == prior_index + 1 and pts == prior_end,
                    "Presentation frames must be ordered and abut exactly.", "E_UNSUPPORTED_MEDIA")
        require(source_start <= pts and pts + duration <= source_end,
                "Frame lies outside the frozen source range.", "E_OUT_OF_SCOPE")
        histogram, count = _proxy_histogram(frame, scope, access)
        prior_index, prior_end = index, pts + duration
        yield {key: frame[key] for key in TIMING_FIELDS}, histogram, count


def _identity(frame_index_digest, scope):
    return {
        "schema_version": SCHEMA, "detector_version": DETECTOR, "frame_index_digest": frame_index_digest,
        "source_asset_id": scope["source_asset_id"], "source_sha256": scope["source_sha256"],
    }


def shot_histograms(payload, scope, access, check_cancel):
    fields(payload, {"frame_index_digest", "frames"})
    identity = _identity(digest(payload["frame_index_digest"]), scope)
    summaries = [
        {**record, "histogram": histogram.tolist(), "pixel_count": count}
        for record, histogram, count in _walk_proxy_frames(payload["frames"], scope, access, check_cancel)
    ]
    return {**identity, "frames": summaries}


def _walk_histograms(refs, identity, access, check_cancel):
    require(type(refs) is list and 1 <= len(refs) <= MAX_FRAMES,
            "Shot histogram artifact count exceeds the analysis limit.", "E_RESOURCE_LIMIT")
    for ref in refs:
        check_cancel()
        fields(ref, {"byte_length", "media_type", "role", "relative_path", "sha256"})
        length = decimal(ref["byte_length"], 1, MAX_BODY)
        data = access.read(ref, expected_size=length, media_type="application/json", roles={"descriptor"}, limit=MAX_BODY)
        try:
            batch = unpack(data)
        except JSONError as error:
            raise WorkerError("E_SCHEMA", "Invalid shot histogram artifact JSON.") from error
        fields(batch, {*identity, "frames"})
        version(batch["schema_version"])
        require(batch["detector_version"] == DETECTOR, "Unsupported shot detector artifact.", "E_VERSION")
        require(all(batch[name] == value for name, value in identity.items()),
                "Histogram artifact does not belong to the frozen frame index and source.", "E_OUT_OF_SCOPE")
        records = batch["frames"]
        require(type(records) is list and 1 <= len(records) <= MAX_PROXY_FRAMES_PER_REQUEST,
                "Shot histogram artifact has too many or too few frames.", "E_RESOURCE_LIMIT")
        for frame in records:
            check_cancel()
            fields(frame, TIMING_FIELDS | HISTOGRAM_FIELDS)
            count = integer(frame["pixel_count"], 1, PROXY_WIDTH * PROXY_HEIGHT)
            values = frame["histogram"]
            require(type(values) is list and len(values) == 512 and all(type(n) is int and 0 <= n <= count for n in values),
                    "Shot histogram bins have invalid shape or counts.")
            require(sum(values) == count, "Shot histogram counts disagree with the analysis area.")
            yield {key: frame[key] for key in TIMING_FIELDS}, np.asarray(values, dtype=np.int64), count


def _distance(left, left_count, right, right_count):
    # The threshold is compared as a fraction so a distance exactly at 0.50
    # is always a cut and a flash return of exactly 0.10 is always retained.
    cross = int(np.abs(left * right_count - right * left_count).sum())
    return Fraction(cross, 2 * left_count * right_count)


def _mark_boundaries(frames, source_start, source_end, check_cancel):
    frame_records, flashes, automatic, distances = [], [], {}, {}
    previous = previous_previous = prior_distance = prior_end = None
    for record, histogram, count in frames:
        check_cancel()
        index, pts, duration = _timing(record)
        require(index == len(frame_records) and pts == (source_start if prior_end is None else prior_end),
                "The shot feature stream does not preserve complete presentation order.", "E_UNSUPPORTED_MEDIA")
        if previous is not None:
            distance = _distance(*previous, histogram, count)
            distances[index] = distance
            if distance >= CUT:
                automatic[index] = distance
            if previous_previous is not None and prior_distance >= CUT and distance >= CUT:
                return_distance = _distance(*previous_previous, histogram, count)
                if return_distance < FLASH_RETURN:
                    flash = frame_records[-1]
                    flashes.append({
                        "sample_index": flash["sample_index"], "pts": flash["pts"],
                        "previous_score": float(prior_distance), "next_score": float(distance),
                        "return_score": float(return_distance),
                    })
                    automatic.pop(index - 1, None)
                    automatic.pop(index, None)
            prior_distance = distance
        frame_records.append(record)
        prior_end = pts + duration
        previous_previous, previous = previous, (histogram, count)
    require(bool(frame_records) and prior_end == source_end,
            "Frame coverage does not match the frozen source range.", "E_UNSUPPORTED_MEDIA")
    return frame_records, flashes, automatic, distances


def _assign_representatives(shot_bounds):
    per_shot = [set() for _ in shot_bounds]
    batches = []
    for batch_start in range(0, len(shot_bounds), REPRESENTATIVE_BUDGET):
        shot_indexes = range(batch_start, min(batch_start + REPRESENTATIVE_BUDGET, len(shot_bounds)))
        batch = []
        for shot_index in shot_indexes:
            start, end = shot_bounds[shot_index]
            sample = start + (end - start - 1) // 2
            per_shot[shot_index].add(sample)
            batch.append(sample)
        for quarter in (0, 1, 2, 3, 4):
            for shot_index in shot_indexes:
                if len(batch) >= REPRESENTATIVE_BUDGET:
                    break
                start, end = shot_bounds[shot_index]
                sample = start + quarter * (end - start - 1) // 4
                if sample not in per_shot[shot_index]:
                    per_shot[shot_index].add(sample)
                    batch.append(sample)
        batches.append(batch)
    return per_shot, batches


def analyze_shots(payload, scope, access, check_cancel):
    fields(payload, {"frame_index_digest"}, {"frames", "histogram_artifacts", "manual_cut_sample_indices"})
    require(("frames" in payload) != ("histogram_artifacts" in payload),
            "Provide all proxy frames or the ordered histogram batch artifacts.")
    identity = _identity(digest(payload["frame_index_digest"]), scope)
    source_start, source_end = _scope_bounds(scope)
    frames = (
        _walk_proxy_frames(payload["frames"], scope, access, check_cancel)
        if "frames" in payload else _walk_histograms(payload["histogram_artifacts"], identity, access, check_cancel)
    )
    records, flashes, automatic, distances = _mark_boundaries(frames, source_start, source_end, check_cancel)

    def sample(index):
        return {"sample_index": index, "pts": records[index]["pts"]}

    automatic_cuts = [{**sample(index), "score": float(score)} for index, score in automatic.items()]
    cuts = automatic_cuts
    if "manual_cut_sample_indices" in payload:
        manual = payload["manual_cut_sample_indices"]
        require(type(manual) is list and len(manual) <= len(records) - 1, "Manual cuts have invalid shape.")
        for index in manual:
            integer(index, 1, len(records) - 1)
        require(all(left < right for left, right in zip(manual, manual[1:])),
                "Manual cuts must be strictly increasing.")
        cuts = [{**sample(index), "score": float(distances[index])} for index in manual]

    boundaries = [0, *(cut["sample_index"] for cut in cuts), len(records)]
    bounds = list(zip(boundaries, boundaries[1:]))
    chosen, batches = _assign_representatives(bounds)
    shots = []
    for (start, end), representatives in zip(bounds, chosen):
        check_cancel()
        start_pts = rational_time(records[start]["pts"])
        end_pts = source_end if end == len(records) else rational_time(records[end]["pts"])
        shots.append({
            "start_sample_index": start, "end_sample_index_exclusive": end,
            "source_range": {"start": _wire_time(start_pts), "end": _wire_time(end_pts)},
            "representative_samples": [sample(index) for index in sorted(representatives)],
        })
    return {
        **identity, "review_status": "manual" if "manual_cut_sample_indices" in payload else "proposed",
        "cuts": cuts, "automatic_cuts": automatic_cuts, "flashes": flashes, "shots": shots,
        "representative_batches": [[sample(index) for index in batch] for batch in batches],
        "parameters": {
            "proxy_width": PROXY_WIDTH, "proxy_height": PROXY_HEIGHT, "rgb_bins_per_channel": 8,
            "cut_threshold": float(CUT), "flash_return_threshold_exclusive": float(FLASH_RETURN),
            "representative_budget_per_batch": REPRESENTATIVE_BUDGET, "engine_version": ENGINE,
        },
    }
