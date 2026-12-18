"""A harder test for matching a photo of something else (N31, step 1).

`match_scenes.py` adds looks made of ThemeGrade's own controls, so it measures the best case. Here the looks are made in
other ways: film curves, colour tables of the kind people share, and edits by hand of single colours. Every pair falls in
one of four groups:

  similar    the reference is the held-out photo whose colours are nearest
  warmth     one of the two was shot in warmer or cooler light than the other
  mixed      the photo has warm light on one side and cool on the other
  different  the reference shows another kind of scene

The right answer is the same look on the photo, as it was shot. The groups, looks and pass marks were fixed before any
new method was tried.

  python tools/evaluation/match_scenes.py prepare CACHE
  python tools/evaluation/match_hard.py CACHE [REPORT]
"""

import argparse
import json
from multiprocessing import Pool
import os
from pathlib import Path
import time

import match_scenes as scenes  # Sets one thread for each process before numpy loads.
import copy_mood
import numpy as np

GROUPS = ("similar", "warmth", "mixed", "different")
LOOKS = ("film", "table", "hand")
PER_PHOTO = 3  # pairs for each photo, group and kind of look
EXTRA_PHOTOS = Path(__file__).with_name("free_photos.json")


# Looks made without ThemeGrade's controls


def smooth(x, start, end):
    t = ((x - start) / (end - start)).clip(0, 1)
    return t * t * (3 - 2 * t)


def film(picture, random):
    """Each channel gets its own toe and shoulder: lifted blacks, rolled highlights, and colour that differs by tone."""
    encoded = scenes.srgb_encode(picture)
    contrast = random.uniform(0.0, 0.5)
    lift = random.uniform(0.0, 0.07) + random.uniform(-0.025, 0.025, 3)
    roof = random.uniform(0.86, 1.0) + random.uniform(-0.03, 0.03, 3)
    s = encoded + contrast * (encoded - 0.5) * (1 - np.abs(2 * encoded - 1)) * 1.5
    out = lift.clip(0, 0.12) + s.clip(0, 1) * (roof.clip(0.8, 1) - lift.clip(0, 0.12))
    lab = copy_mood.oklab(scenes.srgb_decode(out.clip(0, 1)))
    lab[:, 1:] *= random.uniform(0.7, 1.15)
    return copy_mood.linear(lab).reshape(picture.shape)


def table(picture, random):
    """The orange-and-teal kind of shared table: colours pulled towards two hues by lightness, with a contrast curve."""
    lab = copy_mood.oklab(picture)
    light = lab[:, 0]
    warm_hue, cool_hue = np.radians(random.uniform(40, 75)), np.radians(random.uniform(190, 235))
    pull = random.uniform(0.01, 0.045)
    highs, lows = smooth(light, 0.35, 0.85), 1 - smooth(light, 0.15, 0.6)
    lab[:, 1] += pull * (highs * np.cos(warm_hue) + lows * np.cos(cool_hue))
    lab[:, 2] += pull * (highs * np.sin(warm_hue) + lows * np.sin(cool_hue))
    hue = np.arctan2(lab[:, 2], lab[:, 1])
    near_skin = np.exp(-0.5 * ((np.degrees(hue) - 55) / 25)**2)
    lab[:, 1:] *= (random.uniform(0.85, 1.2) + 0.15 * near_skin)[:, None]
    middle = random.uniform(-0.04, 0.04)
    lab[:, 0] = (light + random.uniform(0, 0.5) * (light - 0.5) * light * (1 - light) * 2 + middle * np.sin(np.pi * light)).clip(0, 1)
    return copy_mood.linear(lab).reshape(picture.shape)


def hand(picture, random):
    """What a person might do by hand: white balance, then one or two colours moved and their strength changed."""
    gains = np.exp(np.array([1, 0, -1]) * random.uniform(-0.12, 0.12) + np.array([-0.5, 1, -0.5]) * random.uniform(-0.04, 0.04))
    lab = copy_mood.oklab((picture.reshape(-1, 3) * gains * 2**random.uniform(-0.4, 0.4)).clip(0, 1))
    hue, chroma = np.degrees(np.arctan2(lab[:, 2], lab[:, 1])), np.hypot(lab[:, 1], lab[:, 2])
    for _ in range(random.integers(1, 3)):
        centre, turn, gain = random.uniform(0, 360), random.uniform(-25, 25), random.uniform(0.6, 1.4)
        weight = np.exp(-0.5 * (((hue - centre + 180) % 360 - 180) / 30)**2)
        hue = hue + turn * weight
        chroma = chroma * (1 + (gain - 1) * weight)
    lab[:, 1], lab[:, 2] = chroma * np.cos(np.radians(hue)), chroma * np.sin(np.radians(hue))
    lab[:, 1:] *= random.uniform(0.85, 1.2)
    return copy_mood.linear(lab).reshape(picture.shape)


MAKERS = {"film": film, "table": table, "hand": hand}


def finished(picture, look, seed):
    """The look on a picture, saved at 8 bits a channel as the app would."""
    shown = MAKERS[look](picture, np.random.default_rng(seed))
    return scenes.srgb_decode(np.round(scenes.srgb_encode(shown.clip(0, 1)) * 255) / 255)


# Light


def warmer(picture, amount):
    """The scene in warmer (positive) or cooler light, about 1,500 kelvin either way at 1."""
    return (picture * np.exp(np.array([0.16, 0.0, -0.2]) * amount)).clip(0, 1)


def mixed(picture, amount, across):
    height, width = picture.shape[:2]
    side = np.linspace(-1, 1, width if across else height)
    side = side[None, :, None] if across else side[:, None, None]
    return (picture * np.exp(np.array([0.16, 0.0, -0.2]) * amount * side)).clip(0, 1)


# Scoring


def score(job):
    group, look, seed, target, source, light = job
    photo, other = scenes.PICTURES[target], scenes.PICTURES[source]
    if light[0] == "target":
        photo = warmer(photo, light[1])
    elif light[0] == "reference":
        other = warmer(other, light[1])
    elif light[0] == "mixed":
        photo = mixed(photo, light[1], light[2])
    shown, wanted = finished(other, look, seed), finished(photo, look, seed)
    row = {"group": group, "look": look, "target": target, "reference": source,
           "no_edit": float(scenes.ciede2000(photo, wanted).mean())}
    started = time.perf_counter()
    answer = scenes.match(photo, shown, scenes.METHODS["v3"])
    row["seconds"] = time.perf_counter() - started
    row["answer"] = scenes.canonical_digest(answer["candidate_ops"])
    full = answer["candidate_ops"]
    for name, strength in (("match", 1.0), ("match_70", 0.7)):
        ops = scenes.deepcopy(full)
        for control in scenes.CONTROLS:
            start = scenes.reference._get(scenes.NEUTRAL, control)
            scenes.reference._set(ops, control, start + strength * (scenes.reference._get(full, control) - start))
        row[name] = float(scenes.ciede2000(scenes.graded(photo, ops), wanted).mean())
    for alternative in answer.get("fit_alternatives", []):
        ops = alternative["candidate_ops"]
        row[f"choice_{alternative['kind']}"] = float(scenes.ciede2000(scenes.graded(photo, ops), wanted).mean())
    row["choices"] = len(answer.get("fit_alternatives", []))
    row["mood"] = float(scenes.ciede2000(copy_mood.copied(photo, shown), wanted).mean())
    return row


def jobs(photos):
    random = np.random.default_rng(31)
    held = [photo for photo in photos if photo["held_out"]]
    names = [photo["name"] for photo in held]
    plain = {name: scenes.PICTURES[name].reshape(-1, 3) for name in names}
    result = []
    for target in held:
        nearest = sorted((name for name in names if name != target["name"]),
                         key=lambda name: scenes.scene_look.colour_distance(plain[target["name"]], plain[name]))[:4]
        different = [photo["name"] for photo in held if photo["kind"] != target["kind"]]
        same_kind = [photo["name"] for photo in held if photo["name"] != target["name"]]
        for group in GROUPS:
            for look in LOOKS:
                for _ in range(PER_PHOTO):
                    seed = int(random.integers(1 << 31))
                    if group == "similar":
                        source, light = str(random.choice(nearest)), ("none",)
                    elif group == "warmth":
                        source = str(random.choice(same_kind))
                        light = (("target", "reference")[int(random.integers(2))], float(random.choice([-1, 1]) * random.uniform(0.5, 1)))
                    elif group == "mixed":
                        source = str(random.choice(same_kind))
                        light = ("mixed", float(random.choice([-1, 1]) * random.uniform(0.5, 1)), bool(random.integers(2)))
                    else:
                        source, light = str(random.choice(different)), ("none",)
                    result.append((group, look, seed, target["name"], source, light))
    return result


def marks(rows, method):
    """N31-T01 to T03 for one method, each with its 95% range drawn again by photo."""
    def of(kept, name):
        return np.array([row[name] for row in kept])

    def sure(statistic):
        return scenes.range_95(rows, lambda row: row["target"], statistic)
    return {
        "closer": sure(lambda kept: np.mean(of(kept, method) < of(kept, "no_edit"))),
        "removed": sure(lambda kept: 1 - of(kept, method).sum() / of(kept, "no_edit").sum()),
        "harmed": sure(lambda kept: np.mean(of(kept, method) > 1.1 * of(kept, "no_edit"))),
    }


def summarise(rows):
    methods = ["match", "match_70", "mood"] + sorted({key for row in rows for key in row if key.startswith("choice_")})
    report = {"pairs": len(rows), "photos": len({row["target"] for row in rows}),
              "distance": {name: round(float(np.mean([row[name] for row in rows if name in row])), 3)
                           for name in ["no_edit"] + methods}}
    report["all"] = {method: marks([row for row in rows if method in row], method) for method in methods}
    for key, values in (("group", GROUPS), ("look", LOOKS)):
        for value in values:
            chosen = [row for row in rows if row[key] == value]
            report[value] = {method: {name: mark["value"] for name, mark in marks(chosen, method).items()}
                             for method in ("match", "match_70", "mood")}
    choices = [name for name in methods if name.startswith("choice_")]
    if choices:
        best = [min(row[name] for name in choices + ["match"] if name in row) for row in rows]
        report["best_choice_removed"] = round(1 - sum(best) / sum(row["no_edit"] for row in rows), 4)
        report["shown_with_choices"] = round(float(np.mean([row["choices"] > 0 for row in rows])), 4)
    report["seconds_95"] = round(float(np.quantile([row["seconds"] for row in rows], 0.95)), 3)
    report["answers"] = scenes.sha256("".join(row["answer"] for row in rows).encode()).hexdigest()
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("cache", type=Path)
    parser.add_argument("report", type=Path, nargs="?")
    parser.add_argument("--rows", type=Path, help="also save every pair's numbers here")
    arguments = parser.parse_args()
    scenes.load(arguments.cache)
    photos = json.loads(scenes.PHOTOS.read_text())
    if EXTRA_PHOTOS.exists():
        photos += [photo for photo in json.loads(EXTRA_PHOTOS.read_text()) if photo["name"] in scenes.PICTURES]
    work = jobs(photos)
    with Pool(max(1, (os.cpu_count() or 2) - 2), initializer=scenes.load, initargs=(arguments.cache,)) as pool:
        rows = pool.map(score, work, 4)
    if arguments.rows:
        arguments.rows.write_text(json.dumps(rows) + "\n")
    text = json.dumps(summarise(rows), indent=2)
    print(text)
    if arguments.report:
        arguments.report.write_text(text + "\n")


if __name__ == "__main__":
    main()
