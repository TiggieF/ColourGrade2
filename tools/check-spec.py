"""Check the specification's identifiers, and that every link in the documents leads somewhere."""
import pathlib
import re
import subprocess

root = pathlib.Path(__file__).resolve().parent.parent
spec = root / "themegrade-spec"
assert len(list(spec.glob("[0-9][0-9]_*.md"))) == 29
assert len(set(re.findall(r"^\| (TG-\d+) \|", (spec / "16_IMPLEMENTATION_BACKLOG.md").read_text(), re.M))) == 81


def anchors(document):
    """The names GitHub gives a document's headings, and any written by hand."""
    text = re.sub(r"^```.*?^```", "", document.read_text(), flags=re.M | re.S)
    names, seen = set(re.findall(r'(?:id|name)="([^"]+)"', text)), {}
    for heading in re.findall(r"^#{1,6} +(.+?) *#*$", text, re.M):
        heading = re.sub(r"!?\[([^\]]*)\]\([^)]*\)|<[^>]+>", r"\1", heading)
        name = re.sub(r"[^\w\- ]", "", heading.lower()).replace(" ", "-")
        names.add(f"{name}-{seen[name]}" if name in seen else name)
        seen[name] = seen.get(name, 0) + 1
    return names


listed = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "*.md"],
                        cwd=root, check=True, capture_output=True, text=True).stdout.split("\n")
documents = [root / name for name in listed if name and (root / name).is_file()]
known, links, broken = {}, 0, []
for document in documents:
    text = re.sub(r"^```.*?^```|`[^`\n]+`", "", document.read_text(), flags=re.M | re.S)
    for link in re.findall(r"\]\(([^)\s]+)\)|(?:src|href)=\"([^\"]+)\"", text):
        path, _, anchor = (link[0] or link[1]).partition("#")
        if re.match(r"[a-z]+:", path):
            continue
        links += 1
        target = (document.parent / path).resolve() if path else document
        if not target.exists():
            broken.append(f"{document.relative_to(root)}: {path}")
        elif anchor and target.suffix == ".md" and anchor not in known.setdefault(target, anchors(target)):
            broken.append(f"{document.relative_to(root)}: {path}#{anchor}")
if broken:
    raise SystemExit("Broken links:\n" + "\n".join(broken))
size = sum(document.stat().st_size for document in documents)
print(f"Checked {links} links in {len(documents)} documents, {size / 1e6:.2f} MB")
