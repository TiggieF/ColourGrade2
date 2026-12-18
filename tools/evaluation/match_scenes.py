"""Does a match copy the look of a photo of something else? (N14)

A known look is put on one photo, which becomes the reference. The right answer is the same look on a different photo.
Leaving the photo alone always competes. The photos ship with macOS and Xcode: they are read in place into a cache
outside the repository and never committed. Which third is held out was fixed before anything was tuned.

  python tools/evaluation/match_scenes.py prepare CACHE
  python tools/evaluation/match_scenes.py train CACHE          writes scene_look_table.py from the development photos
  python tools/evaluation/match_scenes.py check CACHE          development photos, each judged by a table without it
  python tools/evaluation/match_scenes.py test CACHE REPORT    the held-out photos
"""

import os

for _name in ("OPENBLAS_NUM_THREADS", "VECLIB_MAXIMUM_THREADS", "OMP_NUM_THREADS"):
    os.environ.setdefault(_name, "1")  # One thread each, so every photo can have its own process.

import argparse
from copy import deepcopy
from hashlib import sha256
import json
from multiprocessing import Pool
from pathlib import Path
import subprocess
import sys
import tempfile
import time

import cv2
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "services/analysis"))

from themegrade_worker import reference, scene_look  # noqa: E402
from themegrade_worker.contracts import SCHEMA, canonical_digest  # noqa: E402
from themegrade_worker.images import area_resample, srgb_decode, srgb_encode  # noqa: E402

PHOTOS = Path(__file__).with_name("match_scenes_photos.json")
TABLE = ROOT / "services/analysis/themegrade_worker/scene_look_table.py"
CONTROLS = reference.CONTROLS + reference.SHADOW_COLOUR_CONTROLS
RADII = np.array([control[4] for control in CONTROLS])
EDGE = 192
CROPS = 12
LOOKS_PER_PICTURE = 10
RIDGE = 0.05
METHODS = {"v1": None, "v2": reference.LOOK_FIT_VERSION, "v3": reference.SCENE_FIT_VERSION}
NEUTRAL = [
    {"op_id": "exposure", "params": {"ev": 0.0}}, {"op_id": "balance", "params": {"warmth": 0.0, "tint": 0.0}},
    {"op_id": "contrast", "params": {"amount": 1.0}}, {"op_id": "curve", "params": {"y": [0.0, 0.25, 0.5, 0.75, 1.0]}},
    {"op_id": "split_tone", "params": {"shadow_rgb": [0.0] * 3, "highlight_rgb": [0.0] * 3}},
    {"op_id": "saturation", "params": {"amount": 1.0}},
]


def uid(number):
    return f"018f0000-0000-7000-8000-{number:012x}"


SCOPE = {"source_asset_id": uid(1), "clip_instance_id": uid(2), "source_sha256": "0" * 64, "source_range": None}


# Photos


def small(linear):
    height, width = linear.shape[:2]
    scale = min(1, EDGE / max(height, width))
    opaque = np.concatenate([linear, np.ones((height, width, 1))], axis=2)
    return area_resample(opaque, max(64, round(width * scale)), max(64, round(height * scale)))[:, :, :3].astype(np.float32)


def prepare(cache):
    """Shrinks every photo, and crops of the development ones so the table sees more kinds of framing."""
    stored = {}
    with tempfile.TemporaryDirectory() as folder:
        for photo in json.loads(PHOTOS.read_text()):
            target = Path(folder) / "photo.png"
            subprocess.run(["sips", "-s", "format", "png", "-Z", "900", "--matchTo",
                            "/System/Library/ColorSync/Profiles/sRGB Profile.icc", photo["path"], "--out", str(target)],
                           check=True, capture_output=True)
            linear = srgb_decode(cv2.imread(str(target), cv2.IMREAD_COLOR)[:, :, ::-1] / 255)
            stored[photo["name"]] = small(linear)
            if photo["held_out"]:
                continue
            height, width = linear.shape[:2]
            random = np.random.default_rng(int(sha256(photo["name"].encode()).hexdigest()[:8], 16))
            for number in range(CROPS):
                share = random.uniform(0.45, 0.85)
                w, h = int(width * share), int(height * share)
                x, y = random.integers(0, width - w + 1), random.integers(0, height - h + 1)
                stored[f"{photo['name']}#{number}"] = small(linear[y:y + h, x:x + w])
    cache.mkdir(parents=True, exist_ok=True)
    np.savez(cache / "photos.npz", **stored)
    print(f"{len(stored)} pictures from {len(json.loads(PHOTOS.read_text()))} photos")


def load(cache):
    global PICTURES
    with np.load(cache / "photos.npz") as stored:
        # Whole 8-bit values, so a picture with no look added is exactly the picture.
        PICTURES = {name: srgb_decode(np.round(srgb_encode(stored[name].astype(np.float64)) * 255) / 255)
                    for name in stored.files}


# Looks


def random_look(random):
    """Evenly spread over everything the fit itself may change."""
    return random.uniform(-1, 1, len(CONTROLS)) * RADII


def operations(look):
    result = deepcopy(NEUTRAL)
    for control, move in zip(CONTROLS, look):
        reference._set(result, control, float(reference._get(NEUTRAL, control) + move))
    return result


def graded(picture, ops):
    """The picture as the app would show and save it: 8 bits a channel."""
    rendered = reference._render(picture.reshape(-1, 3), ops, None)[0].reshape(picture.shape)
    return srgb_decode(np.round(srgb_encode(rendered) * 255) / 255)


def ciede2000(first, second):
    l1, a1, b1 = scene_look.lab(first.reshape(-1, 3)).T
    l2, a2, b2 = scene_look.lab(second.reshape(-1, 3)).T
    mean = ((np.hypot(a1, b1) + np.hypot(a2, b2)) / 2)**7
    a1, a2 = (a * (1 + 0.5 * (1 - np.sqrt(mean / (mean + 25.0**7)))) for a in (a1, a2))
    c1, c2 = np.hypot(a1, b1), np.hypot(a2, b2)
    h1, h2 = (np.degrees(np.arctan2(b, a)) % 360 for a, b in ((a1, b1), (a2, b2)))
    turn = (h2 - h1 + 180) % 360 - 180
    turn = np.where(c1 * c2 == 0, 0, turn)
    hue = np.where(c1 * c2 == 0, h1 + h2, (h1 + ((h2 - h1 + 180) % 360 - 180) / 2) % 360)
    light, chroma = (l1 + l2) / 2, (c1 + c2) / 2
    weight = (1 - 0.17 * np.cos(np.radians(hue - 30)) + 0.24 * np.cos(np.radians(2 * hue))
              + 0.32 * np.cos(np.radians(3 * hue + 6)) - 0.20 * np.cos(np.radians(4 * hue - 63)))
    dl = (l2 - l1) / (1 + 0.015 * (light - 50)**2 / np.sqrt(20 + (light - 50)**2))
    dc = (c2 - c1) / (1 + 0.045 * chroma)
    dh = 2 * np.sqrt(c1 * c2) * np.sin(np.radians(turn / 2)) / (1 + 0.015 * chroma * weight)
    rotate = -2 * np.sqrt(chroma**7 / (chroma**7 + 25.0**7)) * np.sin(np.radians(60 * np.exp(-((hue - 275) / 25)**2)))
    return np.sqrt(np.maximum(0, dl**2 + dc**2 + dh**2 + rotate * dc * dh))


# The worker's own fit


class Memory:
    def __init__(self):
        self.files = {}

    def image(self, role, linear):
        height, width = linear.shape[:2]
        data = np.concatenate([srgb_encode(linear), np.ones((height, width, 1))], axis=2).astype("<f4").tobytes()
        digest = sha256(data).hexdigest()
        self.files[digest] = data
        return {"artifact": {"sha256": digest, "relative_path": f"inputs/{role}.rgba", "byte_length": str(len(data)),
                             "media_type": "application/x-themegrade-rgbaf32le", "role": role},
                "width": width, "height": height, "profile_id": "srgb_display_v1", "sample_encoding": "encoded"}

    def read(self, item, **_):
        return self.files[item["sha256"]]


def match(target, shown, version, *, base=NEUTRAL, strength=1):
    """Today's request, as the app sends it, answered by the worker's code."""
    memory = Memory()
    recipe = {
        "schema_version": SCHEMA, "engine_version": "tg-color-1", "source_asset_id": SCOPE["source_asset_id"],
        "clip_instance_id": SCOPE["clip_instance_id"], "input_profile_id": "srgb_display_v1",
        "working_space_id": "linear_rec709_d65", "output_profile_id": "srgb_display_v1", "global_ops": base,
        "global_keyframes": [], "global_lut": None, "local_layers": [], "appearance_locks": [],
    }
    facets = reference.FACETS if version is None else reference.FACETS | {"shadow_colour"}
    request = {
        "source_image": memory.image("source", target), "reference_image": memory.image("reference", shown),
        "base_recipe": recipe, "base_recipe_digest": canonical_digest(recipe), "reference_id": uid(3),
        "options": {"allowed_facets": sorted(facets), "strength": strength}, "fit_bounds": {},
        "source_time": {"ticks": "0", "timescale": 1}, "global_lut_vertices": None,
    }
    if version is not None:
        request["fit_version"] = version
    return reference.fit(request, SCOPE, memory, lambda: None)


# The table


def measured(job):
    name, look = job
    picture = graded(PICTURES[name], operations(look))
    return scene_look.measure(points(picture))


def points(picture):
    return area_resample(np.concatenate([picture, np.ones(picture.shape[:2] + (1,))], axis=2), 64, 64).reshape(-1, 4)[:, :3]


def observations(pool, photos):
    random = np.random.default_rng(14)
    jobs, groups = [], []
    for group, photo in enumerate(photos):
        for name in [photo["name"]] * 2 + [f"{photo['name']}#{number}" for number in range(CROPS)]:
            for _ in range(LOOKS_PER_PICTURE):
                jobs.append((name, random_look(random)))
                groups.append(group)
    features = np.array(pool.map(measured, jobs, 32))
    return features, np.array([look for _, look in jobs]) / RADII, np.array(groups)


def solve(features, looks):
    """Ridge regression: the one answer of a convex least-squares problem with a penalty on size."""
    means, spreads = features.mean(axis=0), features.std(axis=0) + 1e-9
    scaled = (features - means) / spreads
    weights = np.linalg.solve(scaled.T @ scaled + RIDGE * len(scaled) * np.eye(scaled.shape[1]), scaled.T @ looks)
    return means, spreads, weights


def use(table):
    scene_look.MEANS, scene_look.SPREADS, scene_look.WEIGHTS = table


def write_table(table, count):
    means, spreads, weights = (np.round(values, 6) for values in table)
    lines = [f'"""Written by `tools/evaluation/match_scenes.py train` from {count} pictures that ship with macOS. Don\'t edit."""', ""]
    for name, values in (("MEANS", means), ("SPREADS", spreads)):
        lines.append(f"{name} = (")
        lines += ["    " + " ".join(f"{value:g}," for value in values[i:i + 8]) for i in range(0, len(values), 8)]
        lines.append(")")
    lines.append("# One row for each measurement, one column for each control.")
    lines.append("WEIGHTS = (")
    lines += ["    (" + ", ".join(f"{value:g}" for value in row) + ")," for row in weights]
    lines.append(")")
    TABLE.write_text("\n".join(lines) + "\n")


# Scoring


def score(job):
    group, target, source, look, case, table = job
    if table is not None:
        use(table)
    photo, shown = PICTURES[target], graded(PICTURES[source], operations(look))
    wanted = graded(photo, operations(look))
    row = {"case": case, "target": target, "reference": source, "kind": group,
           "no_edit": float(ciede2000(photo, wanted).mean())}
    for method, version in METHODS.items():
        started = time.perf_counter()
        answer = match(photo, shown, version)
        row[f"{method}_seconds"] = time.perf_counter() - started
        full = answer["candidate_ops"]
        row[method] = float(ciede2000(graded(photo, full), wanted).mean())
        half = deepcopy(full)
        for control in CONTROLS:
            start = reference._get(NEUTRAL, control)
            reference._set(half, control, start + 0.5 * (reference._get(full, control) - start))
        row[f"{method}_half"] = float(ciede2000(graded(photo, half), wanted).mean())
        if method == "v3":
            row["same_scene"] = answer.get("fit_same_scene")
            row["answer"] = canonical_digest(full)
            row["choices"] = {alternative["kind"]: float(ciede2000(graded(photo, alternative["candidate_ops"]), wanted).mean())
                              for alternative in answer.get("fit_alternatives", [])}
    return row


def pairs(photos, seed, others, tables=None):
    """Each photo matched to itself, to photos of other kinds of scene, and to ones with no look at all."""
    random = np.random.default_rng(seed)
    result = []
    for index, target in enumerate(photos):
        different = [number for number, photo in enumerate(photos) if photo["kind"] != target["kind"]]
        cases = [("same", index, True)] * 2 + [("other", None, True)] * others + [("plain", None, False)] * 3
        for case, source, has_look in cases:
            number = source if source is not None else int(random.choice(different))
            look = random_look(random) if has_look else np.zeros(len(CONTROLS))
            result.append((target["kind"], target["name"], photos[number]["name"], look, case,
                           None if tables is None else tables[number]))
    return result


def range_95(rows, photo, statistic):
    """How sure a number is. Tests of one photo rise and fall together, so whole photos are drawn again, not tests."""
    groups = {}
    for row in rows:
        groups.setdefault(photo(row), []).append(row)
    names, random = sorted(groups), np.random.default_rng(99)
    drawn = ([row for name in random.choice(names, len(names)) for row in groups[name]] for _ in range(2000))
    return {"photos": len(names), "tests": len(rows), "value": round(float(statistic(rows)), 4),
            "interval_95": [round(float(edge), 4) for edge in np.quantile([statistic(kept) for kept in drawn], [0.025, 0.975])]}


def summarise(rows):
    report = {}
    methods = ["no_edit"] + [name + half for name in METHODS for half in ("", "_half")]
    for case in ("same", "other", "plain"):
        chosen = [row for row in rows if row["case"] == case]
        report[case] = {"pairs": len(chosen)} | {
            method: {"mean": round(float(np.mean([row[method] for row in chosen])), 3),
                     "median": round(float(np.median([row[method] for row in chosen])), 3)} for method in methods}
    other = [row for row in rows if row["case"] == "other"]
    target = lambda row: row["target"]  # noqa: E731
    for rival in ("no_edit", "v1", "v2"):
        report[f"gain_over_{rival}"] = range_95(
            other, target, lambda kept: 1 - sum(row["v3"] for row in kept) / sum(row[rival] for row in kept))
    report["better_than_no_edit"] = range_95(other, target, lambda kept: np.mean([row["v3"] < row["no_edit"] for row in kept]))
    report["harmed"] = range_95(other, target, lambda kept: np.mean([row["v3"] > 1.1 * row["no_edit"] for row in kept]))
    best = [min([row["v3"], *row["choices"].values()]) for row in other]
    report["best_of_choices_removed"] = round(1 - sum(best) / sum(row["no_edit"] for row in other), 4)
    report["shown_with_choices"] = round(float(np.mean([bool(row["choices"]) for row in other])), 4)
    for kind in ("careful", "stronger", "warmth_is_light", "warmth_is_edit"):
        offered = [row for row in other if kind in row["choices"]]
        if offered:
            report[f"choice_{kind}"] = {"offered": len(offered), "removed": round(1 - sum(row["choices"][kind] for row in offered)
                                        / sum(row["no_edit"] for row in offered), 4),
                                        "v3_removed_there": round(1 - sum(row["v3"] for row in offered) / sum(row["no_edit"] for row in offered), 4)}
    report["v3_seconds_95"] = round(float(np.quantile([row["v3_seconds"] for row in rows], 0.95)), 3)
    report["answers"] = sha256("".join(row["answer"] for row in rows).encode()).hexdigest()
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("prepare", "train", "check", "test"))
    parser.add_argument("cache", type=Path)
    parser.add_argument("report", type=Path, nargs="?")
    arguments = parser.parse_args()
    if arguments.step == "prepare":
        prepare(arguments.cache)
        return
    load(arguments.cache)
    photos = json.loads(PHOTOS.read_text())
    learning = [photo for photo in photos if not photo["held_out"]]
    with Pool(max(1, (os.cpu_count() or 2) - 2), initializer=load, initargs=(arguments.cache,)) as pool:
        if arguments.step == "train":
            features, looks, _ = observations(pool, learning)
            write_table(solve(features, looks), len(learning))
            print(f"{TABLE.name}: {features.shape[1]} measurements from {len(features)} examples")
            return
        if arguments.step == "check":
            features, looks, groups = observations(pool, learning)
            folds = [solve(features[groups % 6 != fold], looks[groups % 6 != fold]) for fold in range(6)]
            jobs = pairs(learning, 15, 5, [folds[number % 6] for number in range(len(learning))])
        else:
            jobs = pairs([photo for photo in photos if photo["held_out"]], 16, 10)
        report = summarise(pool.map(score, jobs, 2))
    text = json.dumps(report, indent=2)
    print(text)
    if arguments.report:
        arguments.report.write_text(text + "\n")


if __name__ == "__main__":
    main()
