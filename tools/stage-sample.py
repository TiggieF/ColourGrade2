"""Copy the canonical generated PNG into the development app."""
import hashlib
import pathlib
import sys

from_root, destination = map(pathlib.Path, sys.argv[1:])
for item in sorted(from_root.rglob("*")):
    if item.is_file():
        data = item.read_bytes()
        if data.startswith(b"\x89PNG\r\n\x1a\n"):
            destination.write_bytes(data)
            print("Bundled sample", hashlib.sha256(data).hexdigest())
            break
else:
    raise SystemExit("No generated PNG in the fixture store")
