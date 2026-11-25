import argparse
import hashlib
import json
import math
import pathlib
import struct
import zlib

def uid(n):
    return "0195ca00-0000-7000-8000-" + format(n, "012x")

def fixture_json(value):
    # Deliberately limited RFC8785-compatible fixture subset:
    # ASCII keys, finite numbers in fixed-point range, no integral floats.
    # Production code must use the reviewed general canonicalizer.
    def normalize(x):
        if isinstance(x, float):
            if not math.isfinite(x):
                raise ValueError("nonfinite fixture value")
            if x == 0 or x.is_integer():
                return int(x)
            if abs(x) < 0.000001 or abs(x) >= 1e21:
                raise ValueError("fixture subset excludes exponent numbers")
            return x
        if isinstance(x, list):
            return [normalize(v) for v in x]
        if isinstance(x, dict):
            if any(not isinstance(k, str) or not k.isascii() for k in x):
                raise ValueError("fixture keys must be ASCII")
            return {k: normalize(v) for k, v in x.items()}
        return x
    return json.dumps(normalize(value), ensure_ascii=False,
                      sort_keys=True, separators=(",", ":"),
                      allow_nan=False).encode("utf-8")

def png_chunk(tag, data):
    return (struct.pack(">I", len(data)) + tag + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff))

def make_rgb_png(width, height, pixels):
    assert len(pixels) == width * height * 3
    rows = b"".join(b"\x00" + pixels[y*width*3:(y+1)*width*3]
                    for y in range(height))
    return (b"\x89PNG\r\n\x1a\n"
            + png_chunk(b"IHDR", struct.pack(">IIBBBBB",
                                             width, height, 8, 2, 0, 0, 0))
            + png_chunk(b"sRGB", b"\x00")
            + png_chunk(b"IDAT", zlib.compress(rows, level=9))
            + png_chunk(b"IEND", b""))

def identity_ops():
    return [
        {"op_id": "exposure", "params": {"ev": 0}},
        {"op_id": "balance", "params": {"warmth": 0, "tint": 0}},
        {"op_id": "contrast", "params": {"amount": 1}},
        {"op_id": "curve", "params": {"y": [0, 0.25, 0.5, 0.75, 1]}},
        {"op_id": "split_tone",
         "params": {"shadow_rgb": [0, 0, 0], "highlight_rgb": [0, 0, 0]}},
        {"op_id": "saturation", "params": {"amount": 1}}
    ]

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    root = pathlib.Path(args.out).resolve()
    root.mkdir(parents=True, exist_ok=True)
    artifacts = []

    def add(data, media_type, role):
        digest = hashlib.sha256(data).hexdigest()
        rel = "objects/sha256/" + digest[:2] + "/" + digest[2:4] + "/" + digest
        target = root / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists() and target.read_bytes() != data:
            raise RuntimeError("digest collision or corrupt fixture")
        target.write_bytes(data)
        ref = {"sha256": digest, "relative_path": rel,
               "byte_length": str(len(data)), "media_type": media_type,
               "role": role}
        artifacts.append(ref)
        return ref

    # Byte-valued source image and a distinct source; exact hashes distinguish A/B sources.
    png_a = make_rgb_png(2, 2, bytes([99,99,99,137,137,137,
                                    188,188,188,225,225,225]))
    png_b = make_rgb_png(2, 2, bytes([100,99,99,137,137,137,
                                    188,188,188,225,225,225]))
    source_a = add(png_a, "image/png", "source")
    source_b = add(png_b, "image/png", "source")
    rgb = add(struct.pack("<12f", *([0.125,0.125,0.125] * 4)),
              "application/x-themegrade-rgbf32le", "source")
    mask = add(struct.pack("<4H", 65535,0,32768,65535),
               "application/x-themegrade-mask-u16le", "mask")
    confidence = add(struct.pack("<4H", 65535,65535,65535,65535),
                     "application/x-themegrade-confidence-u16le", "mask")

    recipe = {
        "schema_version": "1.0.0", "engine_version": "tg-color-1",
        "source_asset_id": uid(0x20), "clip_instance_id": uid(0x30),
        "input_profile_id": "srgb_display_v1",
        "working_space_id": "linear_rec709_d65",
        "output_profile_id": "srgb_display_v1",
        "global_ops": identity_ops(), "global_keyframes": [],
        "global_lut": None, "local_layers": [], "appearance_locks": []
    }
    identity = add(fixture_json(recipe), "application/json", "manifest")
    exposed_recipe = json.loads(fixture_json(recipe))
    exposed_recipe["global_ops"][0]["params"]["ev"] = 1
    exposed = add(fixture_json(exposed_recipe), "application/json", "manifest")

    mock = {
        "schema_version": "1.0.0", "proposal_id": uid(0x201),
        "context_id": uid(0x202), "expected_project_revision": "7",
        "base_grade_version_id": uid(0x101),
        "theme_id": uid(0x10), "theme_version_id": uid(0x11),
        "source_asset_id": uid(0x20), "clip_instance_id": uid(0x30),
        "status": "proposed",
        "candidates": [{
            "candidate_id": uid(0x203), "label": "Gentler contrast",
            "edits": [{"edit_type": "set_global_parameter",
                       "path": "/global_ops/2/params/amount",
                       "value": 0.9, "purpose": "aesthetic"}],
            "rationale": {"summary": "Reduce contrast.",
                          "evidence_ids": [uid(0x204)],
                          "edit_paths": ["/global_ops/2/params/amount"]}}],
        "needs_input": None,
        "planner_identity": {"adapter_id": "recorded_mock_v1",
                            "model_id": "recorded-fixture-contrast-001",
                            "is_mock": True}
    }
    mock_ref = add(fixture_json(mock), "application/json", "proposal")

    manifest = {
        "schema_version": "1.0.0",
        "generator_id": "tg-fixture-generator-1", "seed": 1729,
        "ids": {"project": uid(1), "theme_a": uid(0x10),
                "theme_a_v1": uid(0x11), "theme_b": uid(0x12),
                "theme_b_v1": uid(0x13), "source_a": uid(0x20),
                "source_b": uid(0x21), "clip_a": uid(0x30),
                "identity_grade": uid(0x101),
                "exposure_grade": uid(0x102)},
        "artifacts": artifacts,
        "named_inputs": {"source_a": source_a, "source_b": source_b,
                         "linear_rgb": rgb, "mask": mask,
                         "confidence": confidence,
                         "identity_recipe": identity,
                         "exposure_recipe": exposed,
                         "recorded_proposal": mock_ref},
        "render_vectors": [
            {"id": "C01", "linear_input": [0.125,0.125,0.125],
             "ev": 0, "expected_linear": [0.125,0.125,0.125]},
            {"id": "C02", "linear_input": [0.125,0.125,0.125],
             "ev": 1, "expected_linear": [0.25,0.25,0.25]},
            {"id": "C03", "linear_input": [0.25,0.25,0.25],
             "expected_srgb": [0.5370987304831942] * 3},
            {"id": "C04", "linear_input": [0.25,0.25,0.25],
             "expected_bt1886": [0.5612310241546865] * 3}
        ]
    }
    (root / "fixture-inputs.json").write_bytes(fixture_json(manifest))
    (root / "README.txt").write_text(
        "Synthetic inputs only. No renderer or AI result has been executed.\n",
        encoding="utf-8")
    for ref in artifacts:
        data = (root / ref["relative_path"]).read_bytes()
        assert hashlib.sha256(data).hexdigest() == ref["sha256"]
        assert str(len(data)) == ref["byte_length"]
    print(json.dumps({"artifact_count": len(artifacts),
                      "manifest": str(root / "fixture-inputs.json")}))

if __name__ == "__main__":
    main()
