"""Free photos to test matching on (N31). Only CC0 files from Wikimedia Commons, each checked one by one.

The list, with the source, author and licence of every photo, is kept in `free_photos.json`. The photos themselves go to
a cache outside the repository.

  python tools/evaluation/free_photos.py list            finds photos and writes free_photos.json
  python tools/evaluation/free_photos.py download CACHE  fetches them at 1600 pixels wide and checks each one
"""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://commons.wikimedia.org/w/api.php"
AGENT = "ThemeGrade-evaluation/0.3 (photo test set)"
LIST = Path(__file__).with_name("free_photos.json")
CATEGORY = "Category:Images from Unsplash"
WIDTH = 1600
# What each kind of scene is called in file names. The first that matches wins.
KINDS = {
    "people": r"\b(portrait|woman|women|man|men|girl|boy|people|person|couple|child|children|bride|face|smil|model|lady|guy)",
    "night": r"\b(night|neon|stars|milky|aurora|evening lights|fireworks)",
    "city": r"\b(city|street|building|architecture|skyline|bridge|road|urban|downtown|alley|tower)",
    "inside": r"\b(room|interior|cafe|coffee|kitchen|desk|table|library|restaurant|bar|office|home)",
    "food": r"\b(food|fruit|breakfast|dinner|cake|bread|pizza|salad|drink|cocktail|wine)",
    "land": r"\b(mountain|beach|sea|ocean|forest|lake|landscape|sunset|sunrise|field|desert|river|snow|waterfall|coast|tree|valley|hill|sky|cloud)",
}
PER_KIND = 24


def ask(**parameters):
    """One request at a time with a pause after each, and a long wait when Commons asks for fewer."""
    query = urllib.parse.urlencode(parameters | {"format": "json", "maxlag": 5})
    request = urllib.request.Request(f"{API}?{query}", headers={"User-Agent": AGENT})
    for attempt in range(6):
        try:
            with urllib.request.urlopen(request, timeout=60) as answer:
                time.sleep(2)
                return json.load(answer)
        except urllib.error.HTTPError as error:
            time.sleep(90 if error.code == 429 else 5 + 5 * attempt)
        except OSError:
            time.sleep(5 + 5 * attempt)
    raise RuntimeError("Wikimedia Commons didn't answer")


def kind(title):
    words = title.lower().replace("_", " ")
    return next((name for name, pattern in KINDS.items() if re.search(pattern, words)), None)


def plain(html):
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", html or "")).strip()


def find():
    """Walks the category in a fixed order, so the same list comes out each time."""
    chosen, counts, cursor = [], {name: 0 for name in KINDS}, {}
    while min(counts.values()) < PER_KIND:
        page = ask(action="query", generator="categorymembers", gcmtitle=CATEGORY, gcmtype="file", gcmlimit=40,
                   gcmsort="sortkey", prop="imageinfo", iiprop="url|extmetadata|size|mime", **cursor)
        for item in sorted(page.get("query", {}).get("pages", {}).values(), key=lambda item: item["title"]):
            info = (item.get("imageinfo") or [{}])[0]
            meta = info.get("extmetadata", {})
            group = kind(item["title"])
            licence = meta.get("LicenseShortName", {}).get("value", "")
            if (group is None or counts[group] >= PER_KIND or licence != "CC0" or info.get("mime") != "image/jpeg"
                    or min(info.get("width", 0), info.get("height", 0)) < 1000):
                continue
            counts[group] += 1
            name = item["title"].removeprefix("File:")
            chosen.append({
                "name": name, "kind": group, "page": info["descriptionurl"], "licence": "CC0",
                "author": plain(meta.get("Artist", {}).get("value")) or "Unknown",
                # A third of every kind is held out, fixed by the name before anything is measured.
                "held_out": int(sha256(name.encode()).hexdigest()[:8], 16) % 3 == 0,
            })
        if "continue" not in page:
            break
        cursor = {"gcmcontinue": page["continue"]["gcmcontinue"]}
    return chosen, counts


def download(cache):
    cache.mkdir(parents=True, exist_ok=True)
    photos = json.loads(LIST.read_text())
    changed = False
    for photo in photos:
        target = cache / (sha256(photo["name"].encode()).hexdigest()[:16] + ".jpg")
        if not target.exists():
            info = ask(action="query", titles="File:" + photo["name"], prop="imageinfo", iiprop="url|extmetadata",
                       iiurlwidth=WIDTH)
            item = next(iter(info["query"]["pages"].values()))["imageinfo"][0]
            if item["extmetadata"].get("LicenseShortName", {}).get("value") != "CC0":
                raise RuntimeError(f"{photo['name']} is no longer marked CC0")
            request = urllib.request.Request(item["thumburl"], headers={"User-Agent": AGENT})
            with urllib.request.urlopen(request, timeout=120) as answer:
                target.write_bytes(answer.read())
            time.sleep(2)
        digest = sha256(target.read_bytes()).hexdigest()
        if photo.get("sha256") not in (None, digest):
            raise RuntimeError(f"{photo['name']} differs from the file first downloaded")
        if photo.get("sha256") is None:
            photo["sha256"], changed = digest, True
    if changed:
        LIST.write_text(json.dumps(photos, indent=1, ensure_ascii=False) + "\n")
    total = sum(path.stat().st_size for path in cache.glob("*.jpg"))
    print(f"{len(photos)} photos, {total / 1e6:.1f} MB in {cache}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("list", "download"))
    parser.add_argument("cache", type=Path, nargs="?")
    arguments = parser.parse_args()
    if arguments.step == "list":
        photos, counts = find()
        LIST.write_text(json.dumps(photos, indent=1, ensure_ascii=False) + "\n")
        print(f"{len(photos)} photos: {counts}")
    else:
        download(arguments.cache)


if __name__ == "__main__":
    main()
