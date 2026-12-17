"""How close is an exported .cube file to the grade it came from? (N22)

100 grades that people might make: 40 gentle, 40 ordinary and 20 that only raise saturation. Each is saved as a LUT, read
back, and compared with the grade on every photo. The photos ship with macOS and Xcode and are never committed; the
wording's limits were set on the development photos, and the result is read on the held-out ones.

  swift build --build-tests -c release -Xswiftc -enable-testing
  python tools/evaluation/lut_files.py [--held-out] [REPORT.json]
"""

import json
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

import numpy as np

PHOTOS = Path(__file__).with_name("match_scenes_photos.json")
SWIFT = "xcrun swift test -c release -Xswiftc -enable-testing --skip-build --filter LUTExportTests/measureOnPhotos"


def grades():
    random = np.random.default_rng(22)
    found = {}
    for kind, size in (("gentle", 0.35), ("ordinary", 1.0)):
        for number in range(40):
            exposure, warmth, tint = random.uniform(-1, 1, 3) * (0.8, 0.45, 0.25) * size
            contrast, saturation = 1 + random.uniform(-0.7, 1, 2) * (0.3, 0.4) * size
            curve = [0, *(np.array([0.25, 0.5, 0.75]) + random.uniform(-0.07, 0.07, 3) * size), 1]
            split = random.uniform(-0.035, 0.035, 6) * size
            found[f"{kind}-{number:02}"] = [exposure, warmth, tint, contrast, *curve, *split, saturation]
    for number, saturation in enumerate(np.linspace(1.05, 1.5, 20)):
        found[f"saturation-{number:02}"] = [0, 0, 0, 1, 0, 0.25, 0.5, 0.75, 1, *[0] * 6, saturation]
    return {name: [float(value) for value in values] for name, values in found.items()}


def main():
    held_out = "--held-out" in sys.argv
    report = [name for name in sys.argv[1:] if not name.startswith("--")]
    photos = [photo for photo in json.loads(PHOTOS.read_text()) if photo["held_out"] == held_out]
    with tempfile.TemporaryDirectory() as folder:
        for photo in photos:
            subprocess.run(["sips", "-s", "format", "png", "-Z", "900", "--matchTo", "/System/Library/ColorSync/Profiles/sRGB Profile.icc",
                            photo["path"], "--out", f"{folder}/{photo['name']}.png"], check=True, capture_output=True)
        Path(folder, "grades.json").write_text(json.dumps(grades()))
        run = subprocess.run(["env", f"THEMEGRADE_EVAL_LUT={folder}", *shlex.split(SWIFT)], capture_output=True, text=True)
        answers = Path(folder, "answers.json")
        if not answers.exists():
            raise SystemExit(run.stdout[-3000:] + run.stderr[-3000:])
        rows = json.loads(answers.read_text())
    print(f"{len(photos)} photos, {len(rows)} grades. Levels of 255; a photo's error covers 99.9% of its pixels.")
    for kind in ("gentle", "ordinary", "saturation"):
        own = [row for row in rows if row["grade"].startswith(kind)]
        words = {word: sum(row["closeness"] == word for row in own) for word in ("looksTheSame", "veryClose", "strongColoursDiffer")}
        print(f"{kind:11} {len(own)} saved, {sum(row['size'] == 65 for row in own)} at 65 points, {words}, worst photo "
              f"median {np.median([row['worst'] for row in own]):.2f}, largest {max(row['worst'] for row in own):.2f}, "
              f"{max(row['seconds'] for row in own):.2f} s at most")
    for word in ("looksTheSame", "veryClose", "strongColoursDiffer"):
        own = [row for row in rows if row["closeness"] == word]
        if own:
            print(f"{word}: {len(own)} grades, largest error on any photo {max(row['worst'] for row in own):.2f}, expected up to {max(row['error'] for row in own):.2f}")
    if report:
        Path(report[0]).write_text(json.dumps({"photos": [photo["name"] for photo in photos], "rows": rows}, indent=1) + "\n")


if __name__ == "__main__":
    main()
