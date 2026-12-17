"""Does Match to Reference notice the same scene, and is it right to copy the whole look then? (N20)

Each photo gets a known look at full size, then is cropped, shrunk or saved as a JPEG like a finished picture would be.
The right answer is that look on the whole photo. Half the looks can be made with the ordinary match's own sliders, and
half can't. The photos ship with macOS and Xcode: they are read in place into a cache outside the repository and never
committed. The third held out is the one fixed for N14.

  python tools/evaluation/same_scene.py prepare CACHE [--held-out]
  THEMEGRADE_EVAL_SAME_SCENE=CACHE swift test -c release -Xswiftc -enable-testing --filter SameSceneEvaluationTests
  python tools/evaluation/same_scene.py score CACHE [REPORT]
"""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import match_scenes as scenes  # Sets one thread for each process before numpy loads.
import cv2
from multiprocessing import Pool
import numpy as np

PICTURES = Path("/System/Library/Desktop Pictures/.thumbnails")
PLACES = ("The Beach", "The Cliffs", "The Desert", "The Lake", "Valley", "Tree", "Peak", "Dome", "Big Sur", "Catalina", "Sonoma")
EDGE = 1280
SAVED = ("whole", "smaller", "cropped", "jpeg")
OTHERS = 10


def read(path, edge):
    with tempfile.TemporaryDirectory() as folder:
        target = Path(folder) / "photo.png"
        subprocess.run(["sips", "-s", "format", "png", "-Z", str(edge), "--matchTo",
                        "/System/Library/ColorSync/Profiles/sRGB Profile.icc", str(path), "--out", str(target)],
                       check=True, capture_output=True)
        return cv2.imread(str(target), cv2.IMREAD_COLOR)[:, :, ::-1] / 255


def shrunk(encoded, edge):
    """Averaged in linear light, as the app makes its previews."""
    height, width = encoded.shape[:2]
    scale = min(1, edge / max(height, width))
    if scale == 1:
        return encoded
    size = max(64, round(width * scale)), max(64, round(height * scale))
    return scenes.srgb_encode(np.clip(cv2.resize(scenes.srgb_decode(encoded), size, interpolation=cv2.INTER_AREA), 0, 1))


def film(random):
    """A look the sliders can't make: each channel has its own curve, and colours leak into each other."""
    low, high = random.uniform(0, 0.08, 3), random.uniform(0.9, 1, 3)
    bend = np.exp(random.uniform(-0.3, 0.3) + random.uniform(-0.15, 0.15, 3))
    contrast = random.uniform(0, 0.6)
    leak = np.eye(3) + random.uniform(-0.12, 0.12, (3, 3)) * (1 - np.eye(3))
    leak /= leak.sum(axis=1, keepdims=True)

    def apply(encoded):
        mixed = np.clip(encoded @ leak.T, 0, 1) ** bend
        mixed += contrast * (mixed * mixed * (3 - 2 * mixed) - mixed)
        return np.clip(low + (high - low) * mixed, 0, 1)
    return apply


def sliders(random):
    ops = scenes.operations(scenes.random_look(random))

    def apply(encoded):
        rendered = scenes.reference._render(scenes.srgb_decode(encoded).reshape(-1, 3), ops, None)[0]
        return scenes.srgb_encode(np.clip(rendered, 0, 1)).reshape(encoded.shape)
    return apply


def lit(encoded, stops, tint=None):
    """Brighter or darker by place, the way a brush, a vignette or another time of day would do it."""
    light = scenes.srgb_decode(encoded) * (2.0 ** stops)[..., None]
    return scenes.srgb_encode(np.clip(light if tint is None else light * tint, 0, 1))


def by_hand(encoded, random):
    """Gentle finishing by place: darker corners, and a darker top."""
    y, x = np.mgrid[-1:1:encoded.shape[0] * 1j, -1:1:encoded.shape[1] * 1j]
    corners = np.clip((np.hypot(x, y) - 0.5) / 0.9, 0, 1) ** 2
    return lit(encoded, -random.uniform(0.2, 0.7) * corners - random.uniform(0, 0.5) * np.clip(-y, 0, 1))


def other_light(encoded, random):
    """Two parts of the scene lit differently, like a sky and the ground at dusk."""
    y, x = np.mgrid[-1:1:encoded.shape[0] * 1j, -1:1:encoded.shape[1] * 1j]
    angle, soft = random.uniform(-0.5, 0.5), random.uniform(0.05, 0.4)
    part = np.clip((y * np.cos(angle) + x * np.sin(angle) - random.uniform(-0.4, 0.4)) / soft + 0.5, 0, 1)
    first = -random.uniform(0, 1.5)
    second = first - random.uniform(1, 3)
    tint = 1 + part[..., None] * random.uniform(-0.35, 0.35, 3)
    return lit(encoded, first + part * (second - first), tint)


def moved(encoded, random, elsewhere):
    """The same view a moment later: people, boats or cars cover 5 to 25% of it, with whatever colours they have."""
    height, width = encoded.shape[:2]
    size = max(width / elsewhere.shape[1], height / elsewhere.shape[0])
    elsewhere = cv2.resize(elsewhere, None, fx=size * 1.01, fy=size * 1.01, interpolation=cv2.INTER_AREA)[:height, :width]
    y, x = np.mgrid[:height, :width]
    wanted, cover = random.uniform(0.05, 0.25), np.zeros((height, width))
    for _ in range(40):
        if (cover > 0.5).mean() >= wanted:
            break
        tall, wide = height * random.uniform(0.06, 0.25), width * random.uniform(0.03, 0.15)
        away = np.hypot((y - random.uniform(0, height)) / tall, (x - random.uniform(0, width)) / wide)
        cover = np.maximum(cover, np.clip((1 - away) * 12, 0, 1))
    return encoded + cover[..., None] * (elsewhere - encoded)


def write(path, encoded, quality=None):
    pixels = np.round(np.clip(encoded, 0, 1) * 255).astype(np.uint8)[:, :, ::-1]
    cv2.imwrite(str(path), pixels, [] if quality is None else [cv2.IMWRITE_JPEG_QUALITY, quality])


def prepare_photo(job):
    cache, number, photo, elsewhere = job
    random = np.random.default_rng([20, number])
    full = read(photo["path"], 2 * EDGE)
    height, width = full.shape[:2]
    write(cache / f"{number}.png", shrunk(full, EDGE))
    seen = shrunk(full, EDGE)
    pairs = []
    for order, saved in enumerate(SAVED):
        kind = ("sliders", "film")[(number + order) % 2]
        look = (sliders if kind == "sliders" else film)(random)
        finished, extension, quality = look(full), "png", None
        if saved == "smaller":
            finished = shrunk(finished, int(random.integers(480, 1001)))
        elif saved == "cropped":
            w, h = (int(size * random.uniform(0.7, 0.95)) for size in (width, height))
            x, y = random.integers(0, width - w + 1), random.integers(0, height - h + 1)
            finished = shrunk(finished[y:y + h, x:x + w], EDGE)
        elif saved == "jpeg":
            finished, extension, quality = shrunk(finished, 1080), "jpg", int(random.integers(70, 91))
        else:
            finished = shrunk(finished, EDGE)
        name = f"{number}.{saved}"
        write(cache / f"{name}.{extension}", finished, quality)
        write(cache / f"{name}.right.png", look(seen))
        pairs.append({"id": name, "case": "same", "saved": saved, "look": kind, "photo": f"{number}.png",
                      "reference": f"{name}.{extension}"})
    for case, change in (("by_hand", by_hand), ("relit", other_light)):
        name = f"{number}.{case}"
        write(cache / f"{name}.png", change(film(random)(seen), random))
        pairs.append({"id": name, "case": case, "photo": f"{number}.png", "reference": f"{name}.png"})
    look, name = film(random), f"{number}.moved"
    write(cache / f"{name}.png", look(moved(seen, random, read(elsewhere["path"], EDGE))))
    write(cache / f"{name}.right.png", look(seen))
    pairs.append({"id": name, "case": "moved", "photo": f"{number}.png", "reference": f"{name}.png"})
    return pairs


def prepare(cache, held_out):
    cache.mkdir(parents=True, exist_ok=True)
    photos = [(number, photo) for number, photo in enumerate(json.loads(scenes.PHOTOS.read_text()))
              if photo["held_out"] == held_out]
    with Pool() as pool:
        pairs = [pair for found in pool.map(
            prepare_photo, [(cache, *photo, photos[(n + 7) % len(photos)][1]) for n, photo in enumerate(photos)], 1) for pair in found]
    random = np.random.default_rng(21)
    for number, photo in photos:
        alike = [other for other, item in photos if other != number and item["kind"] == photo["kind"]]
        rest = [other for other, item in photos if item["kind"] != photo["kind"]]
        for other in alike + [int(choice) for choice in random.choice(rest, min(OTHERS, len(rest)), replace=False)]:
            pairs.append({"id": f"{number}.other.{other}", "case": "other", "photo": f"{number}.png",
                          "reference": f"{other}.whole.png"})
    for place in PLACES if held_out else ():
        names = [f"{place} {light}" for light in ("Light", "Dark")]
        for name in names:
            write(cache / f"{name}.png", read(PICTURES / f"{name}.heic", EDGE))
        for photo, reference in (names, names[::-1]):
            pairs.append({"id": f"{photo}.light", "case": "light", "photo": f"{photo}.png", "reference": f"{reference}.png"})
    (cache / "pairs.json").write_text(json.dumps(pairs, indent=1))
    print(f"{len(pairs)} pairs from {len(photos)} photos")


def open_linear(path):
    return scenes.srgb_decode(cv2.imread(str(path), cv2.IMREAD_COLOR)[:, :, ::-1] / 255)


def score_pair(job):
    cache, pair, answer = job
    row = pair | answer
    if pair["case"] == "other" or (pair["case"] != "same" and not answer["chosen"]):
        return row
    photo, shown = open_linear(cache / pair["photo"]), open_linear(cache / pair["reference"])
    right = open_linear(cache / f"{pair['id']}.right.png") if pair["case"] in ("same", "moved") else shown
    if right.shape != photo.shape:
        right = cv2.resize(right, photo.shape[1::-1], interpolation=cv2.INTER_AREA)

    def distance(picture):
        return float(scenes.ciede2000(picture[1::3, 1::3], right[1::3, 1::3]).mean())

    def areas(picture):
        """The worst 5% of small areas. An area far from the reference is a visible false colour, not noise."""
        size = max(1, photo.shape[1] // 80), max(1, photo.shape[0] // 80)
        means = [cv2.resize(image, (photo.shape[1] // size[0], photo.shape[0] // size[1]), interpolation=cv2.INTER_AREA)
                 for image in (picture, right)]
        return float(np.quantile(scenes.ciede2000(*means), 0.95))

    ordinary = scenes.match(photo, shown, scenes.METHODS["v3"])["candidate_ops"]
    row |= {"no_edit": distance(photo), "ordinary": distance(scenes.graded(photo, ordinary))}
    if answer["chosen"]:
        result = open_linear(cache / f"{pair['id']}.result.png")
        row |= {"full": distance(result), "worst_areas": areas(result)}
    return row


def spread(values):
    return {name: round(float(np.quantile(values, at)), 3) for name, at in (("median", 0.5), ("p95", 0.95), ("worst", 1))}


def score(cache, report):
    answers = {answer["id"]: answer for answer in json.loads((cache / "answers.json").read_text())}
    pairs = json.loads((cache / "pairs.json").read_text())
    with Pool() as pool:
        rows = pool.map(score_pair, [(cache, pair, answers[pair["id"]]) for pair in pairs], 4)
    (cache / "rows.json").write_text(json.dumps(rows, indent=1))
    same, other, light, by_hand, relit, changed = ([row for row in rows if row["case"] == case]
                                                   for case in ("same", "other", "light", "by_hand", "relit", "moved"))

    def places(rows):
        kept = [row for row in rows if row["chosen"]]
        return {"pairs": len(rows), "chosen": len(kept), "gentle": sum(row["gentle"] for row in kept)} | ({
            "full": spread([row["full"] for row in kept]), "worst_areas": spread([row["worst_areas"] for row in kept]),
            "full_is_closer": round(float(np.mean([row["full"] < row["ordinary"] for row in kept])), 4)} if kept else {})

    chosen = [row for row in same if row["chosen"]]
    result = {
        "recognised": scenes.range_95(same, lambda row: row["photo"], lambda kept: np.mean([row["chosen"] for row in kept]))
        | {saved: round(float(np.mean([row["chosen"] for row in same if row["saved"] == saved])), 4) for saved in SAVED},
        "distance": {name: spread([row[name] for row in chosen]) for name in ("no_edit", "ordinary", "full")},
        "typical_distance": scenes.range_95(chosen, lambda row: row["photo"], lambda kept: np.median([row["full"] for row in kept])),
        "by_look": {look: {name: spread([row[name] for row in chosen if row["look"] == look])["median"]
                           for name in ("ordinary", "full")} for look in ("sliders", "film")},
        "full_is_closer": round(float(np.mean([row["full"] < row["ordinary"] for row in chosen])), 4),
        "mistaken": {"pairs": len(other), "chosen": [row["id"] for row in other if row["chosen"]]},
        "other_light": {"pairs": len(light), "chosen": [
            {name: round(row[name], 2) if name not in ("id", "gentle") else row[name]
             for name in ("id", "gentle", "before", "after", "no_edit", "ordinary", "full", "worst_areas")}
            for row in light if row["chosen"]]},
        "made_up_other_light": places(relit), "finished_by_hand": places(by_hand),
        "things_moved": places(changed),
        "seconds": {"other": spread([row["seconds"] for row in other]), "same": spread([row["seconds"] for row in chosen])},
    }
    text = json.dumps(result, indent=2)
    print(text)
    if report:
        report.write_text(text + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("prepare", "score"))
    parser.add_argument("cache", type=Path)
    parser.add_argument("report", type=Path, nargs="?")
    parser.add_argument("--held-out", action="store_true")
    arguments = parser.parse_args()
    if arguments.step == "prepare":
        prepare(arguments.cache, arguments.held_out)
    else:
        score(arguments.cache, arguments.report)


if __name__ == "__main__":
    main()
