"""Does Copy the Mood bring a photo's colours closer to a reference of something else? (N29)

Each held-out photo copies the mood of ten photos of other kinds of scene, half of them with an added look. There is no
one right answer, so the result is compared with the reference's own spread of colours. The photo left alone and Match to
Reference always compete. This follows MoodLUT.swift step by step, without rounding the colours into a .cube file first.

  python tools/evaluation/match_scenes.py prepare CACHE
  python tools/evaluation/copy_mood.py CACHE [REPORT]
"""

import argparse
import json
from multiprocessing import Pool
import os
from pathlib import Path

import match_scenes as scenes  # Sets one thread for each process before numpy loads.
import numpy as np

# The same numbers as MoodLUT.swift, where each one is explained.
TONE, MOST_TONE, OWN, MOST_COLOUR, SAME, UNUSUAL, SKIN_KEPT = 0.35, 0.10, 0.25, 0.09, 0.03, 0.12, 0.7
LEVELS = np.linspace(0, 1, 41)
CONES = np.array([[0.4122214708, 0.5363325363, 0.0514459929], [0.2119034982, 0.6806995451, 0.1073969566],
                  [0.0883024619, 0.2817188376, 0.6299787005]])
OPPONENTS = np.array([[0.2104542553, 0.7936177850, -0.0040720468], [1.9779984951, -2.4285922050, 0.4505937099],
                      [0.0259040371, 0.7827717662, -0.8086757660]])


def oklab(linear):
    return np.cbrt(linear.reshape(-1, 3) @ CONES.T) @ OPPONENTS.T


def linear(lab):
    """Back to light. A colour the screen can't show loses colour, never lightness or hue."""
    lab = lab.copy()
    lab[:, 0] = lab[:, 0].clip(0, 1)
    from_cones, from_opponents = np.linalg.inv(CONES), np.linalg.inv(OPPONENTS)

    def with_share(share):
        return ((np.column_stack([lab[:, 0], lab[:, 1:] * share[:, None]]) @ from_opponents.T)**3) @ from_cones.T

    def fits(share):
        light = with_share(share)
        return ((light >= -1e-4) & (light <= 1 + 1e-4)).all(1)

    low, high = np.zeros(len(lab)), np.ones(len(lab))
    whole = fits(high)
    for _ in range(12):
        middle = (low + high) / 2
        good = fits(middle)
        low, high = np.where(good, middle, low), np.where(good, high, middle)
    return with_share(np.where(whole, 1, low)).clip(0, 1)


def skin(ab):
    def step(x, start, end):
        t = ((x - start) / (end - start)).clip(0, 1)
        return t * t * (3 - 2 * t)
    hue, strength = np.degrees(np.arctan2(ab[:, 1], ab[:, 0])), np.hypot(*ab.T)
    return np.exp(-0.5 * ((hue - 53) / 17)**2) * step(strength, 0.015, 0.045) * (1 - step(strength, 0.15, 0.20))


def bands(picture, levels):
    """The typical colour near each lightness, and how far colours are from it."""
    overall = np.median(picture[:, 1:], axis=0)
    usual = np.median(np.hypot(*(picture[:, 1:] - overall).T))
    centres, spreads = [], []
    for level in levels:
        weights = np.exp(-0.5 * ((picture[:, 0] - level) / 0.08)**2)
        mass = max(1e-12, weights.sum())
        share, centre = mass / len(picture), weights @ picture[:, 1:] / mass
        spread = weights @ np.hypot(*(picture[:, 1:] - centre).T) / mass
        centres.append((share * centre + 0.03 * overall) / (share + 0.03))
        spreads.append((share * spread + 0.03 * usual) / (share + 0.03))
    return np.array(centres), np.array(spreads)


def tones(photo, target):
    """Part of the way from the photo's spread of tones to the reference's, always rising and never too steep."""
    quantiles = np.linspace(0.02, 0.98, 49)
    now, wanted = np.quantile(photo, quantiles), np.quantile(target, quantiles)
    moves = np.interp(LEVELS, np.r_[0, now, 1], np.r_[0, (TONE * (wanted - now)).clip(-MOST_TONE, MOST_TONE), 0])
    moves = np.convolve(np.pad(moves, 2, mode="edge"), np.array([1, 2, 3, 2, 1]) / 9, "valid")
    moves[0] = moves[-1] = 0
    curve = np.r_[0, np.cumsum((np.diff(LEVELS + moves) * 40).clip(0.5, 1.7)) / 40]
    return np.maximum.accumulate((curve + (1 - curve[-1]) * LEVELS**4).clip(0, 1))


def copied(photo, shown):
    """The photo with the reference's mood, in linear light."""
    now, target = oklab(photo), oklab(shown)
    light = tones(now[:, 0], target[:, 0])
    (centres, spreads), (wanted, wanted_spreads) = bands(now, LEVELS), bands(target, light)
    apart = ((wanted - centres)**2).sum(1)
    shift = (wanted - OWN * centres) * (apart / (apart + SAME**2))[:, None]
    length = np.hypot(*shift.T)
    shift *= (MOST_COLOUR * np.tanh(length / MOST_COLOUR) / np.maximum(length, 1e-9)
              * np.minimum(1, np.minimum(LEVELS / 0.15, (1.02 - LEVELS) / 0.12)))[:, None]
    gain = ((0.02 + wanted_spreads) / (0.02 + spreads)).clip(0.65, 1.25)

    def at(values):
        return np.interp(now[:, 0], LEVELS, values)
    rest = now[:, 1:] - np.column_stack([at(centres[:, 0]), at(centres[:, 1])])
    spared = 1 - SKIN_KEPT * skin(now[:, 1:])
    moved = (now[:, 1:] + np.column_stack([at(shift[:, 0]), at(shift[:, 1])])
             * (spared / (1 + (rest**2).sum(1) / UNUSUAL**2))[:, None] + rest * ((at(gain) - 1) * spared)[:, None])
    return linear(np.column_stack([at(light), moved])).reshape(photo.shape)


def turned_round(before, after, tile=8):
    """The share of small squares where light and dark swap sides."""
    before, after = (picture @ [0.2126, 0.7152, 0.0722] for picture in (before, after))

    def slopes(picture):
        return picture[1:-1, 2:] - picture[1:-1, :-2], picture[2:, 1:-1] - picture[:-2, 1:-1]
    (ax, ay), (bx, by) = slopes(before), slopes(after)

    def total(values):
        rows, columns = (size // tile for size in values.shape)
        return values[:rows * tile, :columns * tile].reshape(rows, tile, columns, tile).sum((1, 3))
    both, first, second = total(ax * bx + ay * by), total(ax**2 + ay**2), total(bx**2 + by**2)
    return float(np.mean((second >= tile * tile * (4 / 255)**2) & (both < 0.5 * np.sqrt(first * second))))


def score(job):
    target, source, look = job
    photo, shown = scenes.PICTURES[target["name"]], scenes.PICTURES[source["name"]]
    if look is not None:
        shown = scenes.graded(shown, scenes.operations(look))
    after = copied(photo, shown)
    matched = scenes.graded(photo, scenes.match(photo, shown, scenes.METHODS["v3"])["candidate_ops"])

    def distance(picture):
        return float(scenes.scene_look.colour_distance(picture.reshape(-1, 3), shown.reshape(-1, 3)))

    def ends(lab):
        return np.mean((lab[:, 0] < 2) | (lab[:, 0] > 99.5))
    first, second = (scenes.scene_look.lab(picture.reshape(-1, 3)) for picture in (photo, after))
    likely, moved = skin(oklab(photo)[:, 1:]), np.hypot(*(second - first)[:, 1:].T)
    has_skin = target["kind"] == "people" and np.mean(likely > 0.8) > 0.03
    return {"photo": target["name"], "no_edit": distance(photo), "match": distance(matched), "mood": distance(after),
            "turned_round": turned_round(scenes.srgb_encode(photo), scenes.srgb_encode(after)),
            "lost": float(ends(second) - ends(first)),
            "skin": float(moved[likely > 0.8].mean()) if has_skin else None,
            "rest": float(moved[likely < 0.2].mean()) if has_skin else None}


def summarise(rows):
    def of(kept, name):
        return np.array([row[name] for row in kept])

    def sure(statistic, chosen=rows):
        return scenes.range_95(chosen, lambda row: row["photo"], statistic)
    people = [row for row in rows if row["skin"] is not None]
    return {
        "distance": {name: round(float(of(rows, name).mean()), 2) for name in ("no_edit", "match", "mood")},
        "gain_over_no_edit": sure(lambda kept: 1 - of(kept, "mood").sum() / of(kept, "no_edit").sum()),
        "closer_than_match": sure(lambda kept: np.mean(of(kept, "mood") < of(kept, "match"))),
        "detail_kept": sure(lambda kept: np.mean(of(kept, "turned_round") <= 0.012)),
        "skin_moves": sure(lambda kept: of(kept, "skin").mean() / of(kept, "rest").mean(), people),
        "lost_to_black_or_white": {"p95": round(float(np.quantile(of(rows, "lost"), 0.95)), 4), "worst": round(float(of(rows, "lost").max()), 4)}}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("cache", type=Path)
    parser.add_argument("report", type=Path, nargs="?")
    arguments = parser.parse_args()
    photos = [photo for photo in json.loads(scenes.PHOTOS.read_text()) if photo["held_out"]]
    random, jobs = np.random.default_rng(28), []
    for target in photos:
        others = [photo for photo in photos if photo["kind"] != target["kind"]]
        for number in range(10):
            jobs.append((target, others[random.integers(len(others))], scenes.random_look(random) if number % 2 else None))
    with Pool(max(1, (os.cpu_count() or 2) - 2), initializer=scenes.load, initargs=(arguments.cache,)) as pool:
        report = summarise(pool.map(score, jobs, 4))
    text = json.dumps(report, indent=2)
    print(text)
    if arguments.report:
        arguments.report.write_text(text + "\n")


if __name__ == "__main__":
    main()
