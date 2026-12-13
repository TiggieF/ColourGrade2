"""Stage 7a synthetic SDR gate, timeline and render-order regressions."""

from dataclasses import replace
from fractions import Fraction
import unittest

import numpy as np

from adaptive_exposure import Correction, Frame, correct, experiment, fixture, propose, score
from fixtures import ops, time
from themegrade_worker.reference import _render, _resolve_keyframes


def sample(tick, y=0.18, *, duration=1, **flags):
    return Frame(Fraction(tick, 24), Fraction(duration, 24), np.full((4, 4, 3), y),
                 np.ones((4, 4), dtype=bool), **flags)


class ExposureExperimentTests(unittest.TestCase):
    def test_fixed_fails_then_adaptive_passes_all_gates(self):
        report = experiment(compare=True)
        for name in ("regular", "irregular"):
            fixed, adapt = (report["cases"][name][key] for key in ("fixed", "adapt"))
            self.assertFalse(fixed["pass"])
            self.assertAlmostEqual(fixed["metrics"]["hold_dark"]["mean_ev"], -1, places=5)
            self.assertAlmostEqual(fixed["metrics"]["hold_bright"]["mean_ev"], 1, places=5)
            self.assertEqual(adapt["coverage"], 1)
            self.assertEqual(adapt["limited_count"], 0)
            self.assertEqual(len(adapt["frames"]), 480)
            self.assertEqual([row["pts"] for row in adapt["frames"]], [row["pts"] for row in fixed["frames"]])
            for segment, metric in adapt["metrics"].items():
                if segment.startswith("ramp"):
                    self.assertLessEqual(metric["p95_abs_ev"], 0.15)
                    self.assertGreater(fixed["metrics"][segment]["p95_abs_ev"], 0.9)
                else:
                    self.assertLessEqual(abs(metric["mean_ev"]), 0.05)
                    self.assertLessEqual(metric["std_ev"], 0.03)
        for name in ("unchanged", "pan"):
            self.assertEqual(report["cases"][name]["adapt"]["metrics"]["max_abs_correction_ev"], 0)
        self.assertTrue(report["pass"])

    def test_skipped_errors_are_scored_and_fail_clean_coverage(self):
        frames, labels = fixture("regular")
        curve = list(propose(frames))
        # A failed encoder that returned the source unchanged must fail even
        # with a good correction proposal. Never apply the correction twice.
        unchanged = score(frames, labels, curve, decoded=(f.linear for f in frames))
        self.assertFalse(unchanged["pass"])
        self.assertAlmostEqual(unchanged["metrics"]["hold_bright"]["mean_ev"], 1, places=5)
        index = labels.index("hold_dark")
        curve[index] = Correction(skipped="occlusion")
        report = score(frames, labels, curve)
        self.assertEqual(report["coverage"], 479 / 480)
        self.assertEqual(len(report["frames"]), 480)
        self.assertAlmostEqual(report["frames"][index]["error_ev"], -1, places=5)
        self.assertGreater(report["metrics"]["hold_dark"]["std_ev"], 0.1)
        self.assertFalse(report["pass"])

    def test_zero_strength_and_chunk_order_independence(self):
        frames, _ = fixture("irregular")
        self.assertEqual(frames[-1].pts + frames[-1].duration, 20)
        self.assertEqual({f.duration for f in frames}, {Fraction(1, 48), Fraction(3, 48)})
        for frame, correction in zip(frames, propose(frames, strength=0), strict=True):
            np.testing.assert_array_equal(correct(frame.linear, correction), frame.linear)
        curve = propose(frames)
        chunks = (frames[i:i + 17] for i in range(0, len(frames), 17))
        streamed = propose(frame for chunk in chunks for frame in chunk)
        for index in np.random.default_rng(2).permutation(len(frames)):
            self.assertEqual(curve[index], streamed[index])
            np.testing.assert_array_equal(correct(frames[index].linear, curve[index]),
                                          correct(frames[index].linear, streamed[index]))


class ExposureTimelineTests(unittest.TestCase):
    def test_rate_uses_source_seconds_then_caps_and_respects_strength(self):
        frames = [sample(0, 0.24, anchor=True), sample(1, 0.12, duration=3), sample(4, 0.12),
                  sample(5, 0.12, duration=24), sample(29, 0.12)]
        curve = propose(frames, max_ev=0.2)
        self.assertAlmostEqual(curve[1].ev, 1 / 24)
        self.assertAlmostEqual(curve[2].ev, 4 / 24)
        self.assertAlmostEqual(curve[3].ev, 0.2)
        self.assertTrue(all(c.limited for c in curve[1:]))
        self.assertAlmostEqual(propose(frames, strength=0.5)[-1].ev, 0.5)

    def test_cut_gap_and_new_anchors_split_analysis(self):
        frames = [sample(0, anchor=True), sample(1), sample(2, 0.09, cut=True),
                  sample(3, 0.09, anchor=True), sample(4, 0.09), sample(7, 0.3),
                  sample(8, 0.3, anchor=True), sample(9, 0.3)]
        curve = propose(frames)
        self.assertEqual([i for i, c in enumerate(curve) if c.skipped == "needs_anchor"], [2, 5])
        self.assertTrue(all(c.ev == 0 for c in curve))
        frames[2] = replace(frames[2], anchor=True)
        self.assertEqual(propose(frames)[2], Correction())

    def test_additional_anchor_is_exact_without_a_jump(self):
        frames = [sample(i, 0.09 if i else 0.18, anchor=i in (0, 24)) for i in range(30)]
        curve = propose(frames)
        self.assertGreater(curve[12].ev, 0.4)
        self.assertTrue(all(c.ev == 0 for c in curve[24:]))
        for before, after in zip(curve, curve[1:]):
            self.assertLessEqual(abs(after.ev - before.ev), 1 / 24 + 1e-10)

    def test_taper_into_excluded_or_clipped_sample_without_crossing_a_cut_or_gap(self):
        # Two-second ramp down one stop, followed by two seconds of steady light.
        frames = [sample(i, 0.18 * 2 ** -min(i / 48, 1), anchor=i == 0) for i in range(96)]
        clipped = sample(96, 0.09)
        clipped.linear[0, 0, 0] = 1
        for boundary, reason in [(sample(96, skip="keep_lighting"), "keep_lighting"),
                                 (clipped, "unreliable_patch")]:
            with self.subTest(reason=reason):
                curve = propose([*frames, boundary, sample(97), sample(98, anchor=True)])
                self.assertAlmostEqual(curve[70].ev, 1)
                self.assertTrue(curve[95].limited)
                self.assertEqual(curve[96], Correction(skipped=reason))
                self.assertEqual(curve[97], Correction(skipped="needs_anchor"))
                self.assertEqual(curve[98], Correction())
                for before, after in zip(curve, curve[1:]):
                    self.assertLessEqual(abs(after.ev - before.ev), 1 / 24 + 1e-10)
        for separate in (sample(96, cut=True), sample(97)):
            curve = propose([*frames, separate])
            self.assertAlmostEqual(curve[95].ev, 1)
            self.assertEqual(curve[96], Correction(skipped="needs_anchor"))

    def test_marked_neutral_patch_with_mixed_brightness_requires_review(self):
        # A bright object covers two thirds of the patch under constant light.
        frames = [replace(sample(i, anchor=i in (0, 100)), patch=np.ones((12, 12), dtype=bool),
                          linear=np.full((12, 12, 3), 0.18)) for i in range(101)]
        for frame in frames[48:96]:
            frame.linear[:, :8] = 0.36
        curve = propose(frames)
        self.assertTrue(all(c.ev == 0 for c in curve))
        self.assertTrue(all(c.skipped == "unreliable_patch" for c in curve[48:96]))
        self.assertTrue(all(c.skipped == "needs_anchor" for c in curve[96:100]))
        self.assertEqual(curve[100], Correction())
        for spread, reason in [(0.24, None), (0.26, "unreliable_patch")]:
            frame = sample(0, anchor=True)
            frame.linear[:2] *= 2 ** spread
            self.assertEqual(propose([frame])[0].skipped, reason)

    def test_explicit_keep_lighting_animation_and_weak_samples_do_not_bleed(self):
        for reason, value in (("keep_flash", 0.75), ("keep_fade", 0.04), ("animated", 0.1),
                              ("occluded", 0.3), (None, 1.0), (None, 0.0), (None, float("nan"))):
            with self.subTest(reason=reason, value=value):
                frames = [sample(0, anchor=True), sample(1), sample(2, value, skip=reason),
                          sample(3, 0.09), sample(4, 0.09, anchor=True), sample(5, 0.09)]
                curve = propose(frames)
                self.assertEqual(curve[2].skipped, reason or "unreliable_patch")
                self.assertEqual(curve[3].skipped, "needs_anchor")
                self.assertTrue(all(c.ev == 0 for c in curve))
        absent = replace(sample(0, anchor=True), patch=np.zeros((4, 4), dtype=bool))
        self.assertEqual(propose([absent])[0].skipped, "unreliable_patch")

    def test_reject_bad_timing_or_settings(self):
        for frames in ([sample(1), sample(1)], [sample(0, duration=0)], [sample(0, duration=4), sample(3)]):
            with self.assertRaises(ValueError):
                propose(frames)
        for kwargs in ({"strength": 1.2}, {"max_ev": -0.2}, {"rate_ev_s": 0}, {"max_ev": float("nan")}):
            with self.assertRaises(ValueError):
                propose([sample(0)], **kwargs)

    def test_pre_grade_order_against_indexed_hold_keys_and_worker_lut(self):
        frames = [sample(0, 0.2, anchor=True, duration=24), sample(24, 0.1, duration=24), sample(48, 0.2)]
        base = ops(0.27)
        base[3]["params"]["y"] = [0, 0.19, 0.54, 0.81, 1]
        grid = np.indices((17, 17, 17))[::-1].reshape(3, -1).T / 16
        lut = (17, 0.8, grid ** np.array([1.1, 1.0, 0.9]))
        keys = []
        curve = propose(frames)
        for frame, correction in zip(frames, curve, strict=True):
            combined = ops(base[0]["params"]["ev"] + correction.ev)
            combined[3] = base[3]
            keys.append({"source_time": time(frame.pts, 1), "interpolation": "hold", "ops": combined})
        recipe = {"global_ops": base, "global_keyframes": keys}
        for i in (2, 1, 0, 1):
            rgb = frames[i].linear.reshape(-1, 3)
            explicit, _ = _render(correct(rgb, curve[i]), base, lut)
            compiled, _ = _render(rgb, _resolve_keyframes(recipe, frames[i].pts), lut)
            np.testing.assert_allclose(explicit, compiled, rtol=0, atol=1e-12)
            if i == 1:
                wrong_order = correct(_render(rgb, base, lut)[0], curve[i])
                self.assertGreater(float(np.max(np.abs(wrong_order - explicit))), 0.01)
        self.assertEqual(base[0]["params"]["ev"], 0.27)


if __name__ == "__main__":
    unittest.main()
