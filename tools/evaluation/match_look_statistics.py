"""Prespecified crossed resampling of paired Match Look judgments."""

from collections import Counter, defaultdict
from math import ceil
from random import Random


METHOD = "pigeonhole_percentile_v1"


def analyze(rows, private, conditions, holdout_unit, held_out_human):
    plan = conditions["preference_analysis"]
    unit = "creator" if holdout_unit == "creator" else "recording_session"
    pair_ids = set()
    cells = defaultdict(lambda: [0, 0])
    for row in rows:
        if row["choice"] == "neither":
            continue
        pair_id = row["pair_id"]
        pair_ids.add(pair_id)
        item = private[pair_id]
        creator = item["creator_id"]
        cluster = (creator,) if unit == "creator" else (creator, item["session_id"])
        cell = cells[row["participant"], cluster]
        cell[0] += 1 if row["choice"] == "tie" else 2 * (row["method"][row["choice"]] == "enhanced")
        cell[1] += 1

    participants = sorted({key[0] for key in cells})
    clusters = sorted({key[1] for key in cells})
    result = {"plan": plan, "media_unit": unit, "participants_contributing": len(participants),
              "media_clusters_contributing": len(clusters), "pairs_contributing": len(pair_ids),
              "occupied_cells": len(cells), "nonempty_resamples": 0, "empty_resamples": 0,
              "percentile_interval": None, "preference_criterion": "unmeasured"}
    if len(participants) < 2 or len(clusters) < 2:
        result["interval_status"] = "insufficient_clusters"
        return result

    random = Random(plan["seed"])
    resamples = []
    for _ in range(plan["resamples"]):
        participant_weights = Counter(random.choices(participants, k=len(participants)))
        cluster_weights = Counter(random.choices(clusters, k=len(clusters)))
        numerator = denominator = 0
        for (participant, cluster), (points, count) in cells.items():
            weight = participant_weights[participant] * cluster_weights[cluster]
            numerator += weight * points
            denominator += weight * count
        if denominator:
            resamples.append(numerator / (2 * denominator))

    nonempty = len(resamples)
    empty = plan["resamples"] - nonempty
    result.update(nonempty_resamples=nonempty, empty_resamples=empty)
    if not nonempty or empty / plan["resamples"] > plan["maximum_empty_fraction"]:
        result["interval_status"] = "sparse_overlap"
        return result

    resamples.sort()
    tail = (1 - plan["confidence_level"]) / 2
    lower = resamples[ceil(tail * nonempty) - 1]
    upper = resamples[ceil((1 - tail) * nonempty) - 1]
    result["percentile_interval"] = [lower, upper]
    result["interval_status"] = "degenerate" if lower == upper else "estimated"
    if held_out_human:
        if (len(pair_ids) < conditions["held_out_case_target"] or len(participants) < conditions["participant_target"] or
                len(clusters) < plan["minimum_media_clusters"]):
            result["preference_criterion"] = "insufficient_coverage"
        elif lower != upper:
            threshold = conditions["minimum_preference_share"]
            if lower >= threshold:
                result["preference_criterion"] = "met"
            elif upper < threshold:
                result["preference_criterion"] = "below_threshold"
            else:
                result["preference_criterion"] = "inconclusive"
    return result
