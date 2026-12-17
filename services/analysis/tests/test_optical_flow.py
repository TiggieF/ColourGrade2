"""Optical flow on pictures with a known movement, and against OpenCV where the developer environment has it."""

import unittest

import numpy as np

from themegrade_worker.mask_track import FARNEBACK_CONFIG
from themegrade_worker.optical_flow import OpticalFlow

try:
    import cv2
except ImportError:
    cv2 = None


def texture(height, width, seed=7):
    """Smooth detail at several sizes, so every part of the picture has something to follow."""
    rng = np.random.default_rng(seed)
    total = np.zeros((height, width))
    for size in (3, 7, 17):
        noise = rng.random((height + size, width + size))
        for axis in (0, 1):
            noise = np.apply_along_axis(np.convolve, axis, noise, np.hanning(size + 2)[1:-1], "same")
        noise = noise[:height, :width]
        total += (noise - noise.mean()) / noise.std()
    return np.clip(np.rint(128 + 30 * total), 0, 255).astype(np.uint8)


class OpticalFlowTests(unittest.TestCase):
    def test_follows_a_known_shift_both_ways(self):
        wide = texture(140, 220)
        previous, current = wide[10:130, 10:202], wide[13:133, 5:197]
        forward, backward = OpticalFlow(**FARNEBACK_CONFIG).both(previous, current)
        inner = (slice(20, -20), slice(20, -20))
        # The second crop starts five columns earlier and three rows later, so its detail sits right and up.
        np.testing.assert_allclose(np.median(forward[inner], axis=(0, 1)), (5, -3), atol=0.05)
        np.testing.assert_allclose(np.median(backward[inner], axis=(0, 1)), (-5, 3), atol=0.05)
        self.assertLess(np.abs(forward[inner] - (5, -3)).mean(), 0.1)

    def test_still_and_flat_pictures_do_not_move(self):
        picture, flat = texture(48, 64), np.full((48, 64), 90, np.uint8)
        # The last row and column have no neighbour to compare, which leaves a trace of movement beside them.
        for frame, limit in ((picture, 0.05), (flat, 1e-3)):
            forward, backward = OpticalFlow(**FARNEBACK_CONFIG).both(frame, frame.copy())
            self.assertLess(max(np.abs(forward).max(), np.abs(backward).max()), limit)

    def test_reused_frames_give_the_same_answer_as_fresh_ones(self):
        frames = [texture(80, 96, seed) for seed in (1, 2, 3)]
        running = OpticalFlow(**FARNEBACK_CONFIG)
        for previous, current in zip(frames, frames[1:]):
            for kept, fresh in zip(running.both(previous, current), OpticalFlow(**FARNEBACK_CONFIG).both(previous, current)):
                np.testing.assert_array_equal(kept, fresh)
        self.assertEqual(len(running.recent), 2)

    def test_tiny_pictures_are_handled(self):
        for shape in ((1, 1), (1, 9), (2, 3), (5, 7), (33, 2)):
            with self.subTest(shape=shape):
                picture = np.arange(shape[0] * shape[1], dtype=np.uint8).reshape(shape)
                forward, backward = OpticalFlow(**FARNEBACK_CONFIG).both(picture, picture[::-1].copy())
                self.assertEqual(forward.shape, (*shape, 2))
                self.assertTrue(np.isfinite(forward).all() and np.isfinite(backward).all())

    @unittest.skipIf(cv2 is None, "OpenCV is only in the developer environment")
    def test_agrees_with_the_opencv_routine_it_replaced(self):
        cv2.setNumThreads(0)
        wide = texture(330, 560)
        turn = cv2.getRotationMatrix2D((280, 165), 2, 1.03)
        turned = cv2.warpAffine(wide, turn, (560, 330))
        for name, previous, current in (
            ("shift", wide[10:298, 10:522], wide[14:302, 3:515]),
            ("turn and zoom", wide[20:308, 20:532], turned[20:308, 20:532]),
            ("upright", wide[:320, :180], turned[:320, :180]),
            ("small", wide[:40, :64], turned[:40, :64]),
            ("a cut to another scene", wide[:288, :512], texture(288, 512, 99)),
        ):
            with self.subTest(name):
                expected = cv2.calcOpticalFlowFarneback(previous, current, None, flags=0, **FARNEBACK_CONFIG)
                actual = OpticalFlow(**FARNEBACK_CONFIG).both(previous, current)[0]
                distance = np.hypot(*np.moveaxis(actual - expected, -1, 0))
                self.assertLess(np.quantile(distance, 0.999), 0.001)
                self.assertLess(distance.max(), 0.05)


if __name__ == "__main__":
    unittest.main()
