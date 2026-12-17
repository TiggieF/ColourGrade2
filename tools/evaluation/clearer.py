"""Does Make Clearer bring photos closer to the truth, without outlines or more grain? (N21)

Each sharp photo is blurred by a known amount in three ways, with three noise levels, and saved like a camera would. The
app's own code makes it clearer, and the result is compared with the sharp photo. The best fixed ordinary sharpening found
in development (radius 1.5, amount 0.5) is the one to beat. Any folder of sharp photos works. The ones used for N21 ship
with macOS and its apps: they were read in place and are never committed.

  swift build --build-tests -c release -Xswiftc -enable-testing
  python tools/evaluation/clearer.py FOLDER_OF_PHOTOS REPORT.json [--swift "xcrun swift test ... --skip-build"]
"""

import argparse
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

import match_scenes as scenes  # Sets one thread for each process before numpy loads.
import cv2
import numpy as np

BLURS = (0, 0.8, 1.2, 1.8, 2.5)
NOISE = (0, 0.006, 0.015)
KINDS = ("light", "curve", "stored")
ORDINARY = (1.5, 0.5)
AMOUNTS = (0.25, 0.5, 0.75, 1, 1.5)
LEVEL = 1 / 255
SWIFT = "xcrun swift test -c release -Xswiftc -enable-testing --skip-build"


def luma(rgb):
    return scenes.srgb_encode(scenes.srgb_decode(rgb) @ np.array([0.2126, 0.7152, 0.0722])).astype(np.float32)


def blurred(image, sigma):
    return cv2.GaussianBlur(image, (0, 0), sigma, borderType=cv2.BORDER_REPLICATE) if sigma else image


def toned(encoded):
    """A camera-like S curve on stored values."""
    return encoded + 0.7 * encoded * (1 - encoded) * (encoded - 0.5) * 2


def taken(sharp, kind, sigma, noise):
    """The sharp photo and what a soft, noisy camera would have saved of it."""
    if kind == "stored":
        soft = blurred(sharp, sigma)
    else:
        soft = scenes.srgb_encode(blurred(scenes.srgb_decode(sharp), sigma))
    if kind == "curve":
        sharp, soft = toned(sharp), toned(soft)
    soft = soft + np.random.default_rng(3).normal(0, noise, soft.shape)
    return sharp, np.clip(np.round(soft * 255) / 255, 0, 1)


def closeness(first, second):
    return float(10 * np.log10(1 / max(float(np.mean((first - second) ** 2)), 1e-12)))


def fine(image):
    return image - blurred(image, 1.5)


def detail(result, source):
    return float(np.sqrt(np.mean(fine(result) ** 2) / np.mean(fine(source) ** 2)))


def outlines(result, truth):
    """Of the pixels beside strong edges, the share that passes the true photo's own range there by over 3 levels."""
    near = np.ones((7, 7))
    low, high = cv2.erode(truth, near), cv2.dilate(truth, near)
    beside = high - low > 0.25
    return float(np.mean(np.maximum(low - result, result - high)[beside] > 3 * LEVEL)) if beside.any() else 0.0


def grain(result, source, block=16):
    """How much the noise changed in the flattest tenth of the photo."""
    height, width = (side // block * block for side in source.shape)

    def spread(image):
        blocks = image[:height, :width].reshape(height // block, block, width // block, block)
        return blocks.std((1, 3)).ravel()
    slow = spread(blurred(source, 1.5))
    flat = slow <= np.quantile(slow, 0.1)
    return float(np.median(spread(fine(result))[flat] / np.maximum(spread(fine(source))[flat], 1e-4)))


def ordinary(source, radius, amount):
    return np.clip(source + amount * (source - blurred(source, radius)), 0, 1)


def measured(result, source, truth):
    return {"gain": closeness(result, truth) - closeness(source, truth), "outlines": outlines(result, truth),
            "grain": grain(result, source), "detail": detail(result, source),
            "change": float(np.mean(np.abs(result - source)) / LEVEL)}


def read(path):
    image = cv2.imread(str(path), cv2.IMREAD_UNCHANGED)
    if image is None:
        raise SystemExit(f"{path} could not be read.")
    return image[:, :, 2::-1] / np.iinfo(image.dtype).max


def write(path, image):
    cv2.imwrite(str(path), np.round(image[:, :, ::-1] * 255).astype(np.uint8))


def score(photo, swift):
    sharp = read(photo)[100:1000, :1100]
    cases = [(kind, sigma, noise) for kind in KINDS for sigma in BLURS for noise in NOISE]
    rows = []
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        pairs = [taken(sharp, *case) for case in cases]
        for number, (_, soft) in enumerate(pairs):
            write(folder / f"{number}.png", soft)
        write(folder / "whole.png", read(photo))
        listed = [{"id": str(number), "photo": f"{number}.png"} for number in range(len(cases))]
        (folder / "pairs.json").write_text(json.dumps(listed + [{"id": "whole", "photo": "whole.png", "preview": True}]))
        run = subprocess.run([*shlex.split(swift), "--filter", "ClearerPhotoEvaluationTests"], capture_output=True, text=True,
                             env={**os.environ, "THEMEGRADE_EVAL_CLEARER": str(folder)})
        if not (folder / "answers.json").exists():
            raise SystemExit(run.stdout[-2000:] + run.stderr[-2000:])
        answers = {row["id"]: row for row in json.loads((folder / "answers.json").read_text())}
        for number, ((truth, _), (kind, sigma, noise)) in enumerate(zip(pairs, cases)):
            source, truth = luma(read(folder / f"{number}.png")), luma(truth)
            rows.append({"photo": photo.stem, "kind": kind, "blur": sigma, "noise": noise, "found": answers[str(number)]["blur"],
                         "sharpness": measured(luma(read(folder / f"{number}.sharp.png")), source, truth),
                         "both": measured(luma(read(folder / f"{number}.auto.png")), source, truth),
                         "ordinary": measured(ordinary(source, *ORDINARY), source, truth),
                         "ladder": [] if sigma or noise else
                         [(detail(shown, source), outlines(shown, truth))
                          for shown in (ordinary(source, ORDINARY[0], amount) for amount in AMOUNTS)]})
        shown, saved = (scenes.srgb_decode(read(folder / f"whole.{name}.png")) for name in ("preview", "shrunk"))
        preview = float(np.mean(scenes.ciede2000(shown.reshape(-1, 3), saved.reshape(-1, 3))))
    return rows, {"photo": photo.stem, "preview": preview, "measure": answers["whole"]["measure"], "apply": answers["whole"]["apply"]}


def summary(rows, photos):
    soft, sharp = [r for r in rows if r["blur"]], [r for r in rows if not r["blur"]]
    noisy, plain = [r for r in rows if r["noise"] == max(NOISE)], [r for r in sharp if not r["noise"]]

    def of(chosen, method, name):
        return np.array([row[method][name] for row in chosen])
    result = {"cases": len(rows)}
    for method in ("sharpness", "both", "ordinary"):
        gain = of(soft, method, "gain")
        result[method] = {
            "closer_by_db": gain.mean(), "share_closer": np.mean(gain > 0),
            "share_closer_95": scenes.range_95(soft, lambda row: row["photo"], lambda kept: np.mean(of(kept, method, "gain") > 0)),
            "share_not_further": np.mean(gain > -0.05), "lowest_twentieth": np.quantile(gain, 0.05),
            "outlines_on_blurred": of(soft, method, "outlines").mean(), "outlines_on_sharp": of(sharp, method, "outlines").mean(),
            "change_on_sharp": [np.median(of(sharp, method, "change")), np.quantile(of(sharp, method, "change"), 0.95)],
            "grain": [np.median(of(noisy, method, "grain")), np.quantile(of(noisy, method, "grain"), 0.95)],
            "detail_on_sharp": of(plain, method, "detail").mean()}
    ladder = np.array([row["ladder"] for row in plain]).mean(0)
    same = float(np.interp(result["both"]["detail_on_sharp"], ladder[:, 0], ladder[:, 1]))
    result["texture_on_sharp"] = {"detail": result["both"]["detail_on_sharp"], "outlines": of(plain, "both", "outlines").mean(),
                                  "ordinary_outlines_at_that_detail": same}
    result["preview_to_export_ciede2000"] = [np.mean([p["preview"] for p in photos]), max(p["preview"] for p in photos)]
    return json.loads(json.dumps(result, default=float))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("photos", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--swift", default=SWIFT)
    options = parser.parse_args()
    rows, photos = [], []
    for photo in sorted(options.photos.glob("*.png")):
        found, whole = score(photo, options.swift)
        rows += found
        photos.append(whole)
        print(photo.stem, f"{np.mean([r['sharpness']['gain'] for r in found if r['blur']]):+.2f} dB", flush=True)
    if not photos:
        raise SystemExit("No .png photos were found.")
    result = summary(rows, photos)
    options.report.write_text(json.dumps({"summary": result, "photos": photos, "rows": rows}))
    print(json.dumps(result, indent=1))


if __name__ == "__main__":
    main()
