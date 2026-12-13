from fractions import Fraction
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np

from camera_pixel_replay import compare, grade, linear, srgb, upsample
from fixtures import digest, ops, time
from native_camera_matrix import development, verify_selection


class CameraPixelTests(unittest.TestCase):
    def test_identity_and_stop_are_display_linear(self):
        pixels = np.array([.01, .2, .8]).reshape(1, 1, 1, 3)
        for kind, profile in (("photo", "srgb_display_v1"), ("video", "rec709_bt1886_zero_black_v1")):
            recipe = {"working_space_id": "linear_rec709_d65", "engine_version": "tg-color-1",
                      "input_profile_id": profile, "output_profile_id": profile, "global_keyframes": [],
                      "global_ops": ops(), "global_lut": None, "appearance_locks": [], "local_layers": []}
            np.testing.assert_allclose(grade(pixels, recipe, kind)[0], pixels, atol=1e-12)
            if kind == "video":
                recipe["global_keyframes"] = [{"ops": ops(1), "interpolation": "hold", "source_time": time(0)}]
                expected = pixels * 2 ** (1 / 2.4)
            else:
                recipe["global_ops"] = ops(1)
                expected = srgb(linear(pixels) * 2)
            actual, clipping = grade(pixels, recipe, kind)
            np.testing.assert_allclose(actual, expected.clip(0, 1))
            self.assertEqual(clipping, {"channels": 3, "below_zero": 0, "above_white": 1})
            with self.assertRaises(ValueError):
                grade(pixels, dict(recipe, global_lut="technical.cube"), kind)

    def test_420_interpolates_left_centred_chroma_at_borders(self):
        thumbnail = np.array([[[0., 1.], [1., 0.]]])
        np.testing.assert_allclose(upsample(thumbnail, 4)[0],
                                   [[0, .5, 1, 1], [.25, .5, .75, .75], [.75, .5, .25, .25], [1, .5, 0, 0]])

    def test_reject_single_bad_frame_double_conversion_and_wrong_grid(self):
        neutral = np.full((60, 10, 10, 3), .5)
        y = neutral[..., 0].copy()
        c = np.zeros((60, 10, 5))
        self.assertLess(compare(neutral, (y, c, c), "video")["mean"], 1e-12)
        c[45] += .05
        with self.assertRaises(ValueError):
            compare(neutral, (y, np.zeros_like(c), c), "video")
        with self.assertRaises(ValueError):
            compare(neutral, (y[:-1], c, c), "video")
        with self.assertRaises(ValueError):
            compare(neutral, (neutral * [.5, 1, 1],), "photo")

    def test_reject_replaced_cube_or_changed_camera_settings(self):
        with TemporaryDirectory() as directory:
            folder = Path(directory)
            cube = folder / "Technical.cube"
            cube.write_bytes(b"test")
            transform = {"route": "logPhoto", "cubeSHA256": digest(b"test"),
                         "profile": "Synthetic Log / Test gamut", "outputEncoding": "sRGB"}
            record = {"version": 1, "originalSHA256": "0" * 64, "outputSHA256": "1" * 64,
                      "transform": transform, "transformSHA256": digest(json.dumps(transform).encode())}
            path = folder / "Developed.png"
            receipt = folder / "Development.json"
            receipt.write_text(json.dumps(record).replace('"transform": ', '"transform":'))
            self.assertEqual(development(path, "logPhoto", record["outputSHA256"])["cube"], digest(b"test"))
            cube.write_bytes(b"other")
            with self.assertRaisesRegex(ValueError, "cube changed"):
                development(path, "logPhoto", record["outputSHA256"])
            cube.write_bytes(b"test")
            receipt.write_text(receipt.read_text().replace("Test gamut", "Other gamut"))
            with self.assertRaisesRegex(ValueError, "transform or record changed"):
                development(path, "logPhoto", record["outputSHA256"])

    def test_selected_frame_is_bound_to_vfr_time(self):
        item = {"sample_index": 1, "kind": "video", "path": "example.mov"}
        timing = [(Fraction(0), Fraction(1, 24)), (Fraction(1, 24), Fraction(1, 12))]
        with patch("native_camera_matrix.probe", return_value=({}, [], timing)):
            verify_selection(item, time(1, 24), 1)
            with self.assertRaises(ValueError):
                verify_selection(item, time(1, 30), 1)
            with self.assertRaises(ValueError):
                verify_selection(item, time(0), 0)
