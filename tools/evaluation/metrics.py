"""Denominator-explicit engineering measurements and human task summaries."""

from collections import Counter
import math

import numpy as np


def share(numerator, denominator):
    return numerator / denominator if denominator else None


def distribution(values):
    if not values:
        return {"count": 0, "median": None, "q1": None, "q3": None}
    q1, median, q3 = np.quantile(values, [.25, .5, .75])
    return {"count": len(values), "median": float(median), "q1": float(q1), "q3": float(q3)}


def workflow(tasks, pairs, budget_seconds):
    """Summarize anonymized task records. Unfinished tasks retain their censored durations."""
    if not math.isfinite(budget_seconds) or budget_seconds <= 0:
        raise ValueError("The predeclared task budget must be positive and finite")
    fields = ("revisions", "browsed", "corrections", "parameter_edits", "mask_repairs", "clarifications",
              "elapsed_seconds", "active_seconds", "analysis_render_wait_seconds")
    allowed_states = ("approved", "crash", "abandoned", "timeout")
    for row in tasks:
        if (row["status"] not in allowed_states or type(row["grade_approved"]) is not bool
                or row["grade_approved"] != (row["status"] == "approved")
                or not 0 <= row["active_seconds"] <= row["elapsed_seconds"] <= budget_seconds
                or not 0 <= row["analysis_render_wait_seconds"] <= row["elapsed_seconds"]
                or any(type(row[field]) is not int or row[field] < 0 for field in fields[:6])):
            raise ValueError("Invalid task status, timing or count")
    statuses = Counter(row["status"] for row in tasks)
    approved = [row for row in tasks if row["grade_approved"]]
    return {
        "budget_seconds": budget_seconds, "acceptance": {"started": len(tasks), "approved": len(approved),
                                                           "rate": share(len(approved), len(tasks))},
        "unfinished": {state: {"count": statuses[state], "rate": share(statuses[state], len(tasks))}
                       for state in allowed_states[1:]},
        "right_censored_elapsed_seconds": [row["elapsed_seconds"] for row in tasks if row not in approved],
        "approved_task_distributions": {field: distribution([row[field] for row in approved]) for field in fields},
        "pairwise": pairwise(pairs),
    }


def pairwise(pairs):
    comparison_counts = Counter()
    for row in pairs:
        choice, left = row["choice"], row["left_method"]
        if choice not in ("left", "right", "tie", "neither") or left not in ("A", "B"):
            raise ValueError("Invalid randomized pair record")
        comparison_counts[choice if choice in ("tie", "neither") else
                          left if choice == "left" else ("B" if left == "A" else "A")] += 1
    a, b, tied, neither = (comparison_counts[key] for key in ("A", "B", "tie", "neither"))
    return {"A_wins": a, "B_wins": b, "ties": tied, "neither": neither,
            "preference_denominator": a + b + tied, "total": len(pairs),
            "A_preference_share": share(a + .5 * tied, a + b + tied), "neither_rate": share(neither, len(pairs))}


def binary_predictions(rows):
    # Neither lacks a target; a binary winner model does not score ties.
    decisive = [(prob, target) for prob, target in rows if target in (0, 1)]
    return {
        "all_pairs": len(rows), "decisive_pairs": len(decisive),
        "ties": sum(target == .5 for _, target in rows),
        "neither": sum(target is None for _, target in rows),
        "log_loss": share(sum(-math.log(max(1e-15, p if target else 1 - p)) for p, target in decisive), len(decisive)),
        "brier": share(sum((p - target) ** 2 for p, target in decisive), len(decisive)),
        "accuracy": share(sum(.5 if p == .5 else (p > .5) == bool(target) for p, target in decisive), len(decisive)),
    }


def dilate(mask):
    result = mask.copy()
    result[1:, :] |= mask[:-1, :]
    result[:-1, :] |= mask[1:, :]
    result[:, 1:] |= mask[:, :-1]
    result[:, :-1] |= mask[:, 1:]
    return result


def boundary(mask):
    padded = np.pad(mask, 1)
    interior = padded[:-2, 1:-1] & padded[2:, 1:-1] & padded[1:-1, :-2] & padded[1:-1, 2:]
    return mask & ~interior


def masks(predicted, truth, visibility):
    rows = []
    track_losses = 0
    was_lost = False
    for index, (raw, expected, status) in enumerate(zip(predicted, truth, visibility, strict=True)):
        prediction = raw >= 32768
        union = int((prediction | expected).sum())
        estimate, target = boundary(prediction), boundary(expected)
        precision = share(int((estimate & dilate(target)).sum()), int(estimate.sum()))
        recall = share(int((target & dilate(estimate)).sum()), int(target.sum()))
        f_score = (share(2 * precision * recall, precision + recall) or 0.0
                   if precision is not None and recall is not None else 0.0 if union else None)
        visible = bool(expected.any())
        lost = visible and (status != "visible" or not (prediction & expected).any())
        track_losses += int(lost and not was_lost)
        was_lost = lost
        rows.append({"sample_index": index, "iou": share(int((prediction & expected).sum()), union),
                     "boundary_f": f_score, "correct_empty": union == 0,
                     "false_positive_area_pixels": int(prediction.sum()) if not visible else None,
                     "visibly_present": visible, "tracker_visibility": status, "lost": lost})
    ious = [item["iou"] for item in rows if item["iou"] is not None]
    boundaries = [item["boundary_f"] for item in rows if item["boundary_f"] is not None]
    return {"frames": rows, "mean_iou": share(sum(ious), len(ious)), "iou_frames": len(ious),
            "correct_empty_frames": sum(item["correct_empty"] for item in rows),
            "empty_truth_frames": sum(not item["visibly_present"] for item in rows),
            "mean_boundary_f": share(sum(boundaries), len(boundaries)), "boundary_frames": len(boundaries),
            "boundary_tolerance_source_px": 1, "track_loss_events": track_losses}


def local_change(graded, global_only, truth):
    outside_sum = inside_sum = 0.0
    outside_count = inside_count = 0
    for grade, base, mask in zip(graded, global_only, truth, strict=True):
        delta = np.abs(grade - base)
        outside = ~dilate(mask)
        outside_sum += float(delta[outside].sum())
        inside_sum += float(delta[mask].sum())
        outside_count += int(outside.sum())
        inside_count += int(mask.sum())
    return {"outside_change_mean": share(outside_sum, 3 * outside_count), "outside_pixel_count": outside_count,
            "inside_change_mean": share(inside_sum, 3 * inside_count), "inside_pixel_count": inside_count,
            "boundary_dilation_source_px": 1, "representation": "clamped working-linear RGB"}


def temporal(source, graded, fixture):
    source_sum = output_sum = edit_sum = 0.0
    comparable_pixels = 0
    pairs = []
    for index in range(1, len(source)):
        if index in fixture.cuts:
            pairs.append({"current": index, "excluded": "cut"})
            continue
        shift = fixture.source_shifts[index] - fixture.source_shifts[index - 1]
        visible = np.ones(source[index].shape[:2], dtype=bool)
        if shift:
            visible[:, :shift] = False
        # On occlusion and re-entry the covered region has no valid correspondence.
        if fixture.scenario == "occlusion_reentry" and index in (2, 3):
            visible &= ~(fixture.truth[1] | fixture.truth[3])
        preceding_source = np.roll(source[index - 1], shift, axis=1)
        preceding_grade = np.roll(graded[index - 1], shift, axis=1)
        source_delta = (source[index] - preceding_source)[visible]
        output_delta = (graded[index] - preceding_grade)[visible]
        source_abs = float(np.abs(source_delta).sum())
        output_abs = float(np.abs(output_delta).sum())
        edit_abs = float(np.abs(output_delta - source_delta).sum())
        count = int(visible.sum())
        sums = {"current": index, "pixels": count, "source_residual": share(source_abs, 3 * count),
                "output_residual": share(output_abs, 3 * count), "edit_residual": share(edit_abs, 3 * count)}
        pairs.append(sums)
        source_sum += source_abs
        output_sum += output_abs
        edit_sum += edit_abs
        comparable_pixels += count
    return {"representation": "clamped working-linear RGB", "flow": "source-generator analytic translation",
            "pairs": pairs, "comparable_pixels": comparable_pixels,
            "source_residual": share(source_sum, 3 * comparable_pixels),
            "output_residual": share(output_sum, 3 * comparable_pixels),
            "edit_residual": share(edit_sum, 3 * comparable_pixels)}
