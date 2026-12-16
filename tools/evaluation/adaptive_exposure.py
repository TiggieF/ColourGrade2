"""Offline Stage 7a SDR experiment. No project, recipe or app state is changed.

The app replaced this moving average with a solved curve in stage N16 (docs/next-stage-plans.md).
This stays as the record of the original experiment.

Run with --out a fresh evidence directory, adding --compare to test adaptation.
The default scores the fixed grade only and exits nonzero on gate failures.
"""

import argparse
from bisect import bisect_left, bisect_right
from dataclasses import dataclass
from fractions import Fraction
from math import isfinite, log2
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "services/analysis"))

import numpy as np

from fixtures import CADENCE, HEIGHT, WIDTH, json_bytes, time, write
from themegrade_worker.contracts import BT1886
from themegrade_worker.images import luminance


@dataclass(frozen=True)
class Frame:
    pts: Fraction
    duration: Fraction
    linear: np.ndarray  # display-linear Rec.709 RGB
    patch: np.ndarray  # reviewed neutral area, one boolean per pixel
    anchor: bool = False
    cut: bool = False
    skip: str | None = None


@dataclass(frozen=True)
class Correction:
    ev: float = 0
    skipped: str | None = None
    limited: bool = False


@dataclass(frozen=True)
class Sample:
    pts: Fraction
    duration: Fraction
    luminance: float


WINDOW = Fraction(1, 8)  # seconds on each side
DEFAULTS = {"strength": 1.0, "max_ev": 1.25, "rate_ev_s": 1.0,
            "max_patch_iqr_ev": 0.25, "window_seconds": float(WINDOW)}


def measure(frame):
    """Require a reviewed, uniformly lit neutral patch. No global fallback."""
    if frame.patch.dtype != bool or frame.linear.shape != (*frame.patch.shape, 3):
        raise ValueError("Expected a reviewed boolean mask matching the RGB image")
    pixels = frame.linear[frame.patch]
    if len(pixels) < 16 or not np.isfinite(pixels).all():
        return None
    y = luminance(pixels)
    if np.any(y < 0.01) or np.any(pixels >= 0.995) or np.any(pixels < 0):
        return None
    # A partly obscured patch can have a plausible but misleading median.
    # The central half must fit within a quarter stop on this chart. A uniform
    # replacement can still fool this test, so tracking review remains necessary.
    lower, median, upper = np.percentile(y, [25, 50, 75])
    if upper > lower * 2 ** DEFAULTS["max_patch_iqr_ev"]:
        return None
    return float(median)


def smooth_segment(samples, zero_at, strength, max_ev, rate_ev_s):
    """Centred, time-weighted smoothing. Bound both slope and absolute correction."""
    pts = [s.pts for s in samples]
    target = samples[0].luminance
    raw = [strength * log2(target / s.luminance) for s in samples]
    previous = 0.0
    for i, t in enumerate(pts):
        if i == 0:  # approved anchor always retains the saved grade
            yield Correction()
            continue
        total = weight = 0.0
        for j in range(bisect_left(pts, t - WINDOW), bisect_right(pts, t + WINDOW)):
            w = float(samples[j].duration * (WINDOW - abs(t - pts[j])))
            total += raw[j] * w
            weight += w
        desired = total / weight
        step = rate_ev_s * float(t - pts[i - 1])
        bound = max_ev
        if zero_at is not None:
            bound = min(bound, rate_ev_s * float(zero_at - t))
        low, high = max(-bound, previous - step), min(bound, previous + step)
        previous = min(high, max(low, desired))
        yield Correction(previous, limited=previous != desired)


def propose(frames, *, strength=DEFAULTS["strength"], max_ev=DEFAULTS["max_ev"],
            rate_ev_s=DEFAULTS["rate_ev_s"]):
    """Precompute one correction per source interval. Require fresh approval after a break."""
    if (not all(map(isfinite, (strength, max_ev, rate_ev_s))) or
            not 0 <= strength <= 1 or max_ev < 0 or rate_ev_s <= 0):
        raise ValueError("Invalid exposure settings")
    # Keep only per-frame statistics so a decoder can release its pixel buffers.
    samples, curve = [], []
    previous_end = None
    for frame in frames:
        if frame.duration <= 0 or (previous_end is not None and frame.pts < previous_end):
            raise ValueError("Source intervals must be positive, ordered and non-overlapping")
        value = measure(frame) if frame.skip is None else None
        discontinuity = frame.cut or frame.pts != previous_end
        if samples and (discontinuity or value is None or frame.anchor):
            # Ramp back to the base before a contiguous exclusion or anchor.
            # Across a cut or timing gap the two sides must be independent.
            zero_at = None if discontinuity else frame.pts
            curve.extend(smooth_segment(samples, zero_at, strength, max_ev, rate_ev_s))
            samples.clear()
        if value is None:
            curve.append(Correction(skipped=frame.skip or "unreliable_patch"))
        elif frame.anchor or samples:
            samples.append(Sample(frame.pts, frame.duration, value))
        else:
            curve.append(Correction(skipped="needs_anchor"))
        previous_end = frame.pts + frame.duration
    if samples:
        curve.extend(smooth_segment(samples, None, strength, max_ev, rate_ev_s))
    return tuple(curve)


def correct(linear, correction):
    """Apply before the unchanged creative grade and without intermediate clamping."""
    return linear * (2 ** correction.ev)


# Synthetic truth and gates are deliberately separate from the proposal.
NEUTRAL = 0.18
SEGMENTS = (("hold_start", 2, 0, 0), ("ramp_down", 4, 0, -1), ("hold_dark", 2, -1, -1),
            ("ramp_up", 4, -1, 1), ("hold_bright", 2, 1, 1), ("ramp_home", 4, 1, 0),
            ("hold_end", 2, 0, 0))
GATES = {"coverage": 1, "ramp_p95_abs_ev": 0.15, "hold_abs_mean_ev": 0.05,
         "hold_std_ev": 0.03, "control_max_abs_correction_ev": 0}


def fixture(case):
    """Generate opaque full-range BT.1886 samples and exact source intervals."""
    if case not in ("regular", "irregular", "unchanged", "pan"):
        raise ValueError("Unknown synthetic lighting case")
    y, x = np.indices((HEIGHT, WIDTH))
    scene = np.stack((0.09 + x / 200, 0.07 + y / 300, 0.21 - x / 500), axis=-1)
    frames, labels = [], []
    scale = 2 * CADENCE
    tick = 0
    for label, seconds, start, end in SEGMENTS:
        initial_tick = tick
        for i in range(seconds * CADENCE):
            step = (1, 3)[i % 2] if case == "irregular" else 2
            elapsed = Fraction(tick - initial_tick, scale)
            ev = start + (end - start) * float(elapsed) / seconds if case in ("regular", "irregular") else 0
            pan = round(42 * tick / (scale * 20)) if case == "pan" else 0
            patch = (x >= 5 + pan) & (x < 17 + pan) & (y >= 25) & (y < 37)
            pixels = scene.copy()
            if case == "pan":
                pixels[x < pan] = 0.94
            pixels[patch] = NEUTRAL
            encoded = np.power(pixels * (2 ** ev), 1 / 2.4).astype("<f4")
            linear = encoded.astype(np.float64) ** 2.4
            frames.append(Frame(Fraction(tick, scale), Fraction(step, scale), linear, patch, anchor=tick == 0))
            labels.append(label)
            tick += step
    return frames, labels


def score(frames, labels, curve, control=False, *, decoded=None):
    """Measure actual corrected pixels. Skips stay in all denominators."""
    rows, errors = [], {}
    outputs = decoded if decoded is not None else (correct(f.linear, c) for f, c in zip(frames, curve, strict=True))
    for frame, label, correction, output in zip(frames, labels, curve, outputs, strict=True):
        error = log2(float(np.median(luminance(output[frame.patch]))) / NEUTRAL)
        errors.setdefault(label, []).append(error)
        rows.append({"pts": time(frame.pts, 1), "duration": time(frame.duration, 1),
                     "segment": label, "error_ev": error, "correction_ev": correction.ev,
                     "skipped": correction.skipped, "limited": correction.limited})

    coverage = sum(c.skipped is None for c in curve) / len(frames)
    passed = coverage == GATES["coverage"]
    metrics = {}
    if control:
        maximum = max(abs(c.ev) for c in curve)
        metrics["max_abs_correction_ev"] = maximum
        passed &= maximum == GATES["control_max_abs_correction_ev"]
    else:
        for name, _, start, end in SEGMENTS:
            values = errors[name]
            if start == end:
                mean, std = float(np.mean(values)), float(np.std(values))
                ok = abs(mean) <= GATES["hold_abs_mean_ev"] and std <= GATES["hold_std_ev"]
                metrics[name] = {"mean_ev": mean, "std_ev": std, "pass": ok}
            else:
                p95 = float(np.percentile(np.abs(values), 95))
                ok = p95 <= GATES["ramp_p95_abs_ev"]
                metrics[name] = {"p95_abs_ev": p95, "pass": ok}
            passed &= ok
    return {"pass": passed, "frame_count": len(rows), "coverage": coverage,
            "limited_count": sum(c.limited for c in curve), "metrics": metrics, "frames": rows}


def experiment(compare=False):
    cases = {}
    for case in ("regular", "irregular", "unchanged", "pan"):
        frames, labels = fixture(case)
        control = case in ("unchanged", "pan")
        cases[case] = {"fixed": score(frames, labels, [Correction()] * len(frames), control)}
        if compare:
            cases[case]["adapt"] = score(frames, labels, propose(frames), control)
    method = "adapt" if compare else "fixed"
    return {"study": "stage7a-synthetic-sdr-v1", "input": BT1886, "gates": GATES,
            "measurement": "display-linear Rec.709, before fixed creative grade",
            "fixed": "zero source correction, analytical comparator at approved first frame",
            "evaluated_method": method, "settings": DEFAULTS if compare else {},
            "cases": cases, "pass": all(case[method]["pass"] for case in cases.values())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--compare", action="store_true", help="Compare with offline exposure adaptation")
    args = parser.parse_args()
    report = experiment(args.compare)
    print(write(args.out, "report.json", json_bytes(report)))
    for name, case in report["cases"].items():
        for method, result in case.items():
            print(name, method, "PASS" if result["pass"] else "FAIL", result["metrics"])
    return 0 if report["pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
