"""Exercise the independent LUT check on known integer codes and a real external LUT consumer."""

import array
import importlib.util
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zlib


SPEC = importlib.util.spec_from_file_location("editor_interchange", Path(__file__).with_name("verify-editor-interchange.py"))
EDITOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(EDITOR)


def png(path, width, height, depth, colour_type, rows):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", width, height, depth, colour_type, 0, 0, 0)
    scanlines = b"".join(b"\x00" + row for row in rows)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"sRGB", b"\x00")
                     + chunk(b"IDAT", zlib.compress(scanlines)) + chunk(b"IEND", b""))


class ColourInterchangeTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.photo = self.root / "source.png"
        self.render = self.root / "render.png"
        self.rgb = bytes([100, 99, 255, 0, 1, 181])
        png(self.photo, 2, 1, 8, 2, [self.rgb])
        cube = self.root / "grade.cube"
        cube.write_text("LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n")
        (self.root / "manifest.json").write_text(json.dumps({
            "cube_sha256": EDITOR.sha256(cube), "vertex_order": "r_fastest", "grid_size": 2,
            "intended_placement": "apply_once_to_declared_encoded_input", "grade_scope": "complete_grade",
            "input_profile_id": "srgb_display_v1", "output_profile_id": "srgb_display_v1"
        }))

    def test_exact_rgb_codes_survive_an_identity_lut_and_png16(self):
        expected = array.array("f", [value / 255 for value in (99, 1, 255, 181, 100, 0)])
        self.assertEqual(EDITOR.read_rgb(self.photo), expected)
        rgba = [100, 99, 255, 255, 0, 1, 181, 255]
        png(self.render, 2, 1, 16, 6, [struct.pack(">8H", *(code * 257 for code in rgba))])
        self.assertEqual(EDITOR.read_rgb(self.render), expected)
        report = EDITOR.verify_lut(self.photo, self.render, self.root)
        self.assertLess(report["max_abs_error"], 1e-6)
        self.assertEqual(report["channel_samples"], 6)

    def test_incorrect_render_is_rejected(self):
        png(self.render, 2, 1, 8, 2, [bytes([103]) + self.rgb[1:]])
        with self.assertRaisesRegex(ValueError, "colour error bounds"):
            EDITOR.verify_lut(self.photo, self.render, self.root)

    def test_equal_pixel_count_is_insufficient_for_matching_geometry(self):
        png(self.render, 1, 2, 8, 2, [self.rgb[:3], self.rgb[3:]])
        with self.assertRaisesRegex(ValueError, "geometries differ"):
            EDITOR.verify_lut(self.photo, self.render, self.root)


if __name__ == "__main__":
    unittest.main()
