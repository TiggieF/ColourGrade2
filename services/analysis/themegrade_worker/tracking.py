"""Baseline flow tracking on orientation-normalized source rasters."""

from __future__ import annotations

from dataclasses import dataclass, replace
from fractions import Fraction
from math import hypot
from typing import Callable

import numpy as np

from .contracts import require

MAX_SOURCE_SAMPLES = 108_000
MAX_FRAMES = 7200
MAX_SECONDS = 120

MAX_RASTER_EDGE = 512
MIN_CONFIDENCE = 0.80
MAX_AREA_RATIO = 2
MAX_CENTROID_FRACTION = 0.15
REVIEW_STRIDE = 150
MIN_DIRECTION_IOU = 0.85


@dataclass(frozen=True)
class PairPropagation:
    coverage: np.ndarray
    confidence: np.ndarray
    frame_confidence: float
    review_reasons: tuple[str, ...]


def _covered_extent(support):
    y, x = np.nonzero(support)
    if x.size == 0:
        return 0, None
    return x.size, (float(x.mean()), float(y.mean()))


class _BilinearSample:
    def __init__(self, x, y, shape):
        height, width = shape
        self.valid = (x >= 0) & (x <= width - 1) & (y >= 0) & (y <= height - 1)
        x = np.clip(x, 0, width - 1)
        y = np.clip(y, 0, height - 1)
        self.x0 = np.floor(x).astype(np.intp)
        self.y0 = np.floor(y).astype(np.intp)
        self.x1 = np.minimum(self.x0 + 1, width - 1)
        self.y1 = np.minimum(self.y0 + 1, height - 1)
        self.wx = x - self.x0
        self.wy = y - self.y0

    def __call__(self, plane):
        top = (1 - self.wx) * plane[self.y0, self.x0] + self.wx * plane[self.y0, self.x1]
        bottom = (1 - self.wx) * plane[self.y1, self.x0] + self.wx * plane[self.y1, self.x1]
        return np.where(self.valid, (1 - self.wy) * top + self.wy * bottom, 0)

    def donor_bounds(self, plane):
        corners = (plane[self.y0, self.x0], plane[self.y0, self.x1],
                   plane[self.y1, self.x0], plane[self.y1, self.x1])
        return np.minimum.reduce(corners), np.maximum.reduce(corners)


def propagate_pair(previous_coverage, previous_gray, current_gray, forward, backward):
    """Warp raw coverage into the current frame and diagnose the match independently."""
    shape = previous_coverage.shape
    require(len(shape) == 2 and 1 <= min(shape) <= max(shape) <= MAX_RASTER_EDGE,
            "Tracking coverage dimensions are invalid.")
    require(previous_gray.shape == current_gray.shape == shape
            and previous_gray.dtype == current_gray.dtype == np.uint8,
            "Tracking luma must be uint8 at mask resolution.")
    require(forward.shape == backward.shape == (*shape, 2)
            and np.isfinite(forward).all() and np.isfinite(backward).all(),
            "Tracking flow is invalid.", "E_UNSUPPORTED_MEDIA")
    require(np.isfinite(previous_coverage).all()
            and ((previous_coverage >= 0) & (previous_coverage <= 1)).all(),
            "Tracking coverage is outside [0,1].")

    height, width = shape
    y, x = np.indices(shape, dtype=np.float64)
    sample = _BilinearSample(x + backward[:, :, 0], y + backward[:, :, 1], shape)
    valid = sample.valid
    reverse = _BilinearSample(x + forward[:, :, 0], y + forward[:, :, 1], shape)
    provisional = sample(previous_coverage)
    recovered = reverse(provisional)
    # Estimate the resampling loss by transporting the provisional mask back.
    correction = np.where(reverse.valid, 0.5 * (previous_coverage - recovered), 0)
    corrected = sample(previous_coverage + correction)
    lower, upper = sample.donor_bounds(previous_coverage)
    # Integer correspondences already copy exact coverage without resampling.
    fractional = (sample.wx != 0) | (sample.wy != 0)
    # The original donor range prevents overshoot around coverage edges.
    coverage = np.where(valid & fractional, np.clip(corrected, lower, upper), provisional)
    flow_error = np.hypot(
        np.where(valid, backward[:, :, 0], 0) + sample(forward[:, :, 0]),
        np.where(valid, backward[:, :, 1], 0) + sample(forward[:, :, 1]),
    )
    photo_error = np.abs(current_gray - sample(previous_gray)) / 255
    confidence = np.where(valid, np.exp(-((flow_error / 1.5) ** 2) - ((photo_error / 0.08) ** 2)), 0)
    support = coverage >= 0.5
    area, centroid = _covered_extent(support)
    previous_area, previous_centroid = _covered_extent(previous_coverage >= 0.5)
    frame_confidence = float(np.median(confidence[support])) if area else 0.0
    reasons = []
    if area == 0:
        reasons.append("no_covered_pixels")
    if frame_confidence < MIN_CONFIDENCE:
        reasons.append("low_confidence")
    if max(previous_area, area) > MAX_AREA_RATIO * min(previous_area, area):
        reasons.append("area_jump")
    if centroid is not None and previous_centroid is not None:
        movement = hypot(centroid[0] - previous_centroid[0], centroid[1] - previous_centroid[1])
        if movement > MAX_CENTROID_FRACTION * hypot(width, height):
            reasons.append("centroid_jump")
    return PairPropagation(coverage, confidence, frame_confidence, tuple(reasons))


@dataclass(frozen=True)
class SourceFrame:
    sample_index: int
    pts: Fraction
    duration: Fraction

    @property
    def end(self):
        return self.pts + self.duration


@dataclass(frozen=True)
class Anchor:
    coverage: np.ndarray | Callable[[], np.ndarray]
    review_event_id: str | None = None
    cached: TrackedMask | None = None
    approved_origin_index: int | None = None

    def raster(self, shape=None):
        plane = self.coverage() if callable(self.coverage) else self.coverage
        require(plane.ndim == 2 and 1 <= min(plane.shape) <= max(plane.shape) <= MAX_RASTER_EDGE
                and (shape is None or plane.shape == shape) and plane.dtype == np.dtype("<u2")
                and np.any(plane > 0), "Manual anchors must share one nonempty uint16 coverage raster.")
        return plane


@dataclass(frozen=True)
class Invisible:
    anchor_indices: tuple[int, ...]
    review_event_id: str


@dataclass(frozen=True)
class TrackedMask:
    coverage: bytes
    confidence: bytes
    frame_confidence: float
    visibility: str
    kind: str
    anchor_indices: tuple[int, ...]
    direction: str
    review_event_id: str | None = None
    review_reasons: tuple[str, ...] = ()
    last_reliable_sample_index: int | None = None


def _quantize(plane):
    return np.floor(np.clip(plane, 0, 1) * 65535 + 0.5).astype("<u2").tobytes()


def _walk(frames, anchor, positions, anchors, invisible, shape, read_gray, estimate_both, check_cancel):
    if not positions:
        return
    check_cancel()
    start = frames[anchor]
    seed = anchors[start.sample_index]
    previous_coverage = seed.raster(shape).astype(np.float64) / 65535
    approved_origin = seed.approved_origin_index if seed.approved_origin_index is not None else start.sample_index
    previous_gray = read_gray(start)
    direction = "forward" if positions.step > 0 else "backward"
    lost_anchor = False
    last_reliable = start.sample_index
    for position in positions:
        check_cancel()
        frame = frames[position]
        gray = read_gray(frame)
        forward, backward = estimate_both(previous_gray, gray)
        pair = propagate_pair(previous_coverage, previous_gray, gray, forward, backward)
        reasons = list(pair.review_reasons)
        if lost_anchor:
            reasons.append("anchor_required")
        if abs(frame.sample_index - approved_origin) % REVIEW_STRIDE == 0:
            reasons.append("periodic_checkpoint")
        lost_anchor |= bool(pair.review_reasons) or frame.sample_index in invisible
        if not lost_anchor:
            last_reliable = frame.sample_index
        yield position, TrackedMask(
            _quantize(pair.coverage), _quantize(pair.confidence), pair.frame_confidence,
            "unknown" if lost_anchor else "visible", "propagated", (start.sample_index,), direction,
            review_reasons=tuple(reasons), last_reliable_sample_index=last_reliable,
        )
        previous_coverage, previous_gray = pair.coverage, gray


def _support_iou(first, second):
    first = np.frombuffer(first, dtype="<u2") >= 32768
    second = np.frombuffer(second, dtype="<u2") >= 32768
    union = np.count_nonzero(first | second)
    return np.count_nonzero(first & second) / union if union else 1


def track_sequence(frames, anchors, invisible, read_gray, estimate_both, scratch, check_cancel):
    """Yield masks in presentation order. Reverse candidates are spooled one span at a time.

    `estimate_both(previous, current)` returns the movement from the first picture to the second, and back.
    """
    require(0 < len(frames) <= MAX_FRAMES, "Tracking frame count exceeds its limit.", "E_RESOURCE_LIMIT")
    require(frames[-1].end - frames[0].pts <= MAX_SECONDS,
            "Tracking duration exceeds 120 source seconds.", "E_RESOURCE_LIMIT")
    for position, frame in enumerate(frames):
        require(frame.duration > 0 and 0 <= frame.sample_index < MAX_SOURCE_SAMPLES and (position == 0 or (
            frames[position - 1].sample_index + 1 == frame.sample_index and frames[position - 1].end == frame.pts
        )), "Tracking frames must be in contiguous presentation order.", "E_UNSUPPORTED_MEDIA")
    positions = {frame.sample_index: position for position, frame in enumerate(frames)}
    require(anchors and anchors.keys() <= positions.keys(), "Provide approved anchors within the tracking sequence.")
    require(invisible.keys() <= positions.keys() and not (invisible.keys() & anchors.keys()),
            "Explicit invisibility overlaps an invalid sample or a manual anchor.")
    shape = next(iter(anchors.values())).raster().shape
    plane_size = 2 * shape[0] * shape[1]
    full = np.full(shape, 65535, dtype="<u2").tobytes()
    zero = bytes(plane_size)
    anchor_positions = sorted(positions[index] for index in anchors)

    def walk(anchor, section):
        return _walk(frames, anchor, section, anchors, invisible, shape, read_gray, estimate_both, check_cancel)

    for left, right in zip([-1, *anchor_positions], [*anchor_positions, len(frames)]):
        check_cancel()
        if left >= 0:
            index = frames[left].sample_index
            anchor = anchors[index]
            # Validate the derivative of each included anchor even when no flow pair uses it.
            read_gray(frames[left])
            if anchor.cached is not None:
                yield replace(anchor.cached, coverage=anchor.raster(shape).tobytes())
            else:
                yield TrackedMask(anchor.raster(shape).tobytes(), full, 1, "visible", "manual_anchor", (index,),
                                  "none", anchor.review_event_id, last_reliable_sample_index=index)

        reverse = {}
        scratch.seek(0)
        scratch.truncate()
        if right < len(frames):
            for position, candidate in walk(right, range(right - 1, left, -1)):
                scratch.seek((position - left - 1) * 2 * plane_size)
                scratch.write(candidate.coverage)
                scratch.write(candidate.confidence)
                reverse[position] = replace(candidate, coverage=b"", confidence=b"")

        forward = iter(walk(left, range(left + 1, right))) if left >= 0 else iter(())
        previous_direction = "none"
        for position in range(left + 1, right):
            check_cancel()
            ahead = next(forward, (None, None))[1]
            behind = reverse.get(position)
            explicit = invisible.get(frames[position].sample_index)
            if explicit is not None:
                previous_direction = "none"
                yield TrackedMask(zero, zero, 0, "invisible", "explicit_invisible",
                                  explicit.anchor_indices, "none", explicit.review_event_id)
                continue
            if behind is not None:
                scratch.seek((position - left - 1) * 2 * plane_size)
                behind = replace(behind, coverage=scratch.read(plane_size), confidence=scratch.read(plane_size))
            if ahead is None:
                chosen = behind
            elif behind is None:
                chosen = ahead
            else:
                pts = frames[position].pts
                # Scores tie by distance in exact source time and ultimately by earlier anchor.
                forward_preferred = (ahead.frame_confidence, frames[left].pts - pts) >= (
                    behind.frame_confidence, pts - frames[right].pts
                )
                chosen = ahead if forward_preferred else behind
                if previous_direction not in ("none", chosen.direction):
                    if _support_iou(ahead.coverage, behind.coverage) < MIN_DIRECTION_IOU:
                        chosen = replace(chosen, review_reasons=(*chosen.review_reasons, "direction_disagreement"))
            yield chosen
            previous_direction = chosen.direction
