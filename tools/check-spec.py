"""Check the active local specification's file links and identifiers."""
import pathlib
import re

root = pathlib.Path(__file__).resolve().parent.parent / "docs" / "spec"
docs = sorted(root.glob("[0-9][0-9]_*.md"))
assert len(docs) == 29
links = 0
for item in docs:
    for name in re.findall(r"\]\(([A-Z0-9_]+\.md)(?:#[a-z0-9_-]+)?\)", item.read_text()):
        assert (root / name).is_file(), (item.name, name)
        links += 1
assert len(set(re.findall(r"^\| (TG-\d+) \|",
    (root / "16_IMPLEMENTATION_BACKLOG.md").read_text(), re.M))) == 81
print(f"Checked {len(docs)} specification documents and {links} file links")
