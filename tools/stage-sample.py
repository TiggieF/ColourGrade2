"""Copy the named synthetic sample and verify its content address."""
import hashlib
import json
from pathlib import Path
import re
import sys


from_root, destination = map(Path, sys.argv[1:])
manifest = json.loads((from_root / "fixture-inputs.json").read_bytes())
sample = manifest["named_inputs"]["source_b"]
digest = sample["sha256"]
if re.fullmatch(r"[a-f0-9]{64}", digest) is None or sample["media_type"] != "image/png":
    raise SystemExit("Generated sample has invalid metadata")
item = from_root / "objects" / "sha256" / digest[:2] / digest[2:4] / digest
data = item.read_bytes()
if (not data.startswith(b"\x89PNG\r\n\x1a\n") or str(len(data)) != sample["byte_length"]
        or hashlib.sha256(data).hexdigest() != digest):
    raise SystemExit("Generated sample does not match its content address")
destination.write_bytes(data)
print("Bundled sample", digest)
