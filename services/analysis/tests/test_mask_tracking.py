"""P3 tracking seams: pair propagation, exact source sequences and staged RPC."""

from fractions import Fraction
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory, TemporaryFile
import unittest

import numpy as np

from themegrade_worker.contracts import WorkerError, canonical_json
from themegrade_worker.tracking import Anchor, Invisible, SourceFrame, TrackedMask, propagate_pair, track_sequence
from test_protocol import request, suite_scope, uid
from test_worker_subprocess import call, staged, wrap


class PropagationFixtures(unittest.TestCase):
    def setUp(self):
        self.gray = np.arange(36, dtype=np.uint8).reshape(6, 6)
        self.coverage = np.zeros((6, 6))
        self.coverage[2:4, 2:4] = 1
        self.coverage[1, 2] = 0.25
        self.zero_flow = np.zeros((6, 6, 2))

    def test_v08_identity_preserves_raw_coverage_and_has_unit_confidence(self):
        result = propagate_pair(self.coverage, self.gray, self.gray, self.zero_flow, self.zero_flow)
        np.testing.assert_array_equal(result.coverage, self.coverage)
        np.testing.assert_array_equal(result.confidence, np.ones((6, 6)))
        self.assertEqual(result.frame_confidence, 1)
        self.assertEqual(result.review_reasons, ())

    def test_v09_inverse_flow_shifts_exactly_one_pixel_with_zero_error_interior(self):
        current_gray = np.pad(self.gray[:, :-1], ((0, 0), (1, 0)))
        expected_coverage = np.pad(self.coverage[:, :-1], ((0, 0), (1, 0)))
        forward = self.zero_flow.copy()
        backward = self.zero_flow.copy()
        forward[:, :, 0] = 1
        backward[:, :, 0] = -1
        result = propagate_pair(self.coverage, self.gray, current_gray, forward, backward)
        np.testing.assert_array_equal(result.coverage, expected_coverage)
        np.testing.assert_array_equal(result.confidence[:, 1:], np.ones((6, 5)))
        np.testing.assert_array_equal(result.confidence[:, 0], np.zeros(6))
        self.assertEqual(result.frame_confidence, 1)


    def test_photometric_and_round_trip_errors_reduce_confidence_only(self):
        bright = self.gray + 64
        bad_forward = self.zero_flow.copy()
        bad_forward[:, :, 0] = 1.5
        result = propagate_pair(self.coverage, self.gray, bright, bad_forward, self.zero_flow)
        expected = np.exp(-1 - (64 / 255 / 0.08) ** 2)
        self.assertAlmostEqual(result.frame_confidence, expected, places=14)
        np.testing.assert_array_equal(result.coverage, self.coverage)
        self.assertEqual(result.review_reasons, ("low_confidence",))


def both(flow):
    return lambda previous, current: (flow(previous, current), flow(current, previous))


class SequenceFixtures(unittest.TestCase):
    def test_inverse_fractional_motion_limits_exterior_spill_and_core_loss(self):
        coverage = np.zeros((20, 28), dtype="<u2")
        coverage[6:14, 8:20] = 65535
        coverage[6:14, 7] = 16_384
        coverage[6:14, 20] = 49_151
        frames = [SourceFrame(index, Fraction(index, 24), Fraction(1, 24)) for index in range(81)]

        def read_gray(frame):
            return np.full(coverage.shape, 100 + frame.sample_index % 2, dtype=np.uint8)

        def flow(previous, current):
            vectors = np.zeros((*coverage.shape, 2))
            vectors[:, :, 0] = 0.5 * (int(current[0, 0]) - int(previous[0, 0]))
            return vectors

        with TemporaryFile() as scratch:
            result = list(track_sequence(frames, {0: Anchor(coverage)}, {}, read_gray, both(flow), scratch, lambda: None))
        self.assertTrue(all(mask.visibility == "visible" for mask in result))
        for mask in result[::2]:
            plane = np.frombuffer(mask.coverage, dtype="<u2").reshape(coverage.shape) / 65535
            self.assertGreaterEqual(plane[6:14, 12:16].min(), 0.98)
            self.assertLessEqual(plane[:, :5].max(), 0.07)
            self.assertLessEqual(plane[:, 23:].max(), 0.07)
            np.testing.assert_array_equal(plane >= 0.5, coverage >= 32768)

    def test_return_from_frame_edge_does_not_restore_cropped_coverage(self):
        coverage = np.zeros((10, 12), dtype="<u2")
        coverage[2:8, :5] = 65535
        frames = [SourceFrame(index, Fraction(index, 24), Fraction(1, 24)) for index in range(3)]

        def read_gray(frame):
            return np.full(coverage.shape, 100 - frame.sample_index % 2, dtype=np.uint8)

        def flow(previous, current):
            vectors = np.zeros((*coverage.shape, 2))
            vectors[:, :, 0] = 2 * (int(current[0, 0]) - int(previous[0, 0]))
            return vectors

        with TemporaryFile() as scratch:
            result = list(track_sequence(frames, {0: Anchor(coverage)}, {}, read_gray, both(flow), scratch, lambda: None))
        expected = coverage.copy()
        expected[:, :2] = 0
        self.assertEqual(result[-1].coverage, expected.tobytes())

    def test_cumulative_fractional_cropping_limits_coverage_on_return(self):
        coverage = np.zeros((12, 24), dtype="<u2")
        coverage[3:9, :12] = 65535
        frames = [SourceFrame(index, Fraction(index, 24), Fraction(1, 24)) for index in range(21)]

        def read_gray(frame):
            offset = min(frame.sample_index, 20 - frame.sample_index)
            return np.full(coverage.shape, 100 - offset, dtype=np.uint8)

        def flow(previous, current):
            vectors = np.zeros((*coverage.shape, 2))
            vectors[:, :, 0] = 0.4 * (int(current[0, 0]) - int(previous[0, 0]))
            return vectors

        with TemporaryFile() as scratch:
            result = list(track_sequence(frames, {0: Anchor(coverage)}, {}, read_gray, both(flow), scratch, lambda: None))
        plane = np.frombuffer(result[-1].coverage, dtype="<u2").reshape(coverage.shape) / 65535
        self.assertEqual(plane[:, :3].max(), 0)
        self.assertLessEqual(plane[:, 3].max(), 0.2)
        self.assertGreaterEqual(plane[3:9, 7:10].min(), 0.97)
        expected = coverage >= 32768
        expected[:, :4] = False
        np.testing.assert_array_equal(plane >= 0.5, expected)

    def test_cached_boundary_keeps_confidence_and_approved_anchor_checkpoint_distance(self):
        coverage = np.zeros((8, 8), dtype="<u2")
        coverage[2:6, 2:6] = 65535
        confidence = np.full((8, 8), 60000, dtype="<u2").tobytes()
        cached = TrackedMask(coverage.tobytes(), confidence, 0.92, "visible", "propagated", (201,), "forward",
                             last_reliable_sample_index=249)
        seed = Anchor(coverage, cached=cached, approved_origin_index=100)
        frames = [SourceFrame(index, Fraction(index, 24), Fraction(1, 24)) for index in (249, 250)]
        gray = np.full((8, 8), 100, dtype=np.uint8)
        zero_flow = np.zeros((8, 8, 2))
        with TemporaryFile() as scratch:
            result = list(track_sequence(
                frames, {249: seed}, {}, lambda frame: gray, lambda a, b: (zero_flow, zero_flow), scratch, lambda: None,
            ))
        self.assertEqual(result[0], cached)
        self.assertEqual(result[1].anchor_indices, (249,))
        self.assertEqual(result[1].review_reasons, ("periodic_checkpoint",))

    def test_v10_occlusion_preserves_coverage_and_requires_reentry_anchor(self):
        mask = np.zeros((8, 8), dtype="<u2")
        mask[2:6, 2:6] = 65535
        frames = [SourceFrame(index, Fraction(index, 24), Fraction(1, 24)) for index in range(5)]
        gray = [np.full((8, 8), shade, dtype=np.uint8) for shade in (100, 240, 240, 100, 100)]
        zero_flow = np.zeros((8, 8, 2))

        with TemporaryFile() as scratch:
            result = list(track_sequence(
                frames, {0: Anchor(mask), 3: Anchor(mask)}, {}, lambda frame: gray[frame.sample_index],
                lambda a, b: (zero_flow, zero_flow), scratch, lambda: None,
            ))
        for index in (1, 2):
            self.assertEqual(result[index].visibility, "unknown")
            self.assertEqual(result[index].coverage, mask.tobytes())
            self.assertTrue({"low_confidence", "anchor_required"} & set(result[index].review_reasons))
        self.assertEqual(result[3].kind, "manual_anchor")
        self.assertEqual(result[4].visibility, "visible")
        self.assertEqual(result[4].anchor_indices, (3,))

    def test_two_anchors_use_exact_pts_ties_then_flag_disagreement_at_direction_switch(self):
        left_mask = np.zeros((8, 8), dtype="<u2")
        right_mask = left_mask.copy()
        left_mask[1:3, 1:3] = 65535
        right_mask[5:7, 5:7] = 65535
        times = [Fraction(0), Fraction(3, 20), Fraction(1, 2), Fraction(3, 5), Fraction(1), Fraction(5, 4)]
        frames = [SourceFrame(20 + index, times[index], times[index + 1] - times[index]) for index in range(5)]
        gray = np.full((8, 8), 100, dtype=np.uint8)
        zero_flow = np.zeros((8, 8, 2))
        with TemporaryFile() as scratch:
            result = list(track_sequence(
                frames, {20: Anchor(left_mask), 24: Anchor(right_mask)}, {}, lambda frame: gray,
                lambda a, b: (zero_flow, zero_flow), scratch, lambda: None,
            ))
        self.assertEqual([entry.direction for entry in result], ["none", "forward", "forward", "backward", "none"])
        self.assertEqual(result[2].anchor_indices, (20,))
        self.assertEqual(result[3].anchor_indices, (24,))
        self.assertEqual(result[3].review_reasons, ("direction_disagreement",))
        self.assertEqual(result[3].coverage, right_mask.tobytes())


    def test_review_checkpoint_and_explicit_invisibility(self):
        mask = np.full((3, 3), 65535, dtype="<u2")
        gray = np.full((3, 3), 100, dtype=np.uint8)
        zero_flow = np.zeros((3, 3, 2))
        frames = [SourceFrame(i, Fraction(i, 24), Fraction(1, 24)) for i in range(153)]
        event = uid(1500)
        with TemporaryFile() as scratch:
            result = list(track_sequence(
                frames, {0: Anchor(mask)}, {151: Invisible((151,), event)}, lambda frame: gray,
                lambda a, b: (zero_flow, zero_flow), scratch, lambda: None,
            ))
        self.assertEqual(result[149].review_reasons, ())
        self.assertEqual(result[150].visibility, "visible")
        self.assertEqual(result[150].review_reasons, ("periodic_checkpoint",))
        self.assertEqual(result[151].visibility, "invisible")
        self.assertEqual(result[151].kind, "explicit_invisible")
        self.assertEqual(result[151].review_event_id, event)
        self.assertEqual(result[151].coverage, bytes(mask.nbytes))
        self.assertEqual(result[152].visibility, "unknown")
        self.assertEqual(result[152].last_reliable_sample_index, 150)
        self.assertEqual(result[152].review_reasons, ("anchor_required",))

    def test_chunk_rejects_gaps_duplicate_pts_and_duration_overage(self):
        mask = np.full((3, 3), 65535, dtype="<u2")
        duration = Fraction(1, 24)
        anchor = SourceFrame(0, Fraction(0), duration)
        for last, code in (
            (SourceFrame(1, Fraction(0), duration), "E_UNSUPPORTED_MEDIA"),
            (SourceFrame(1, Fraction(1, 12), duration), "E_UNSUPPORTED_MEDIA"),
            (SourceFrame(1, duration, Fraction(120)), "E_RESOURCE_LIMIT"),
        ):
            with self.subTest(last=last), TemporaryFile() as scratch, self.assertRaises(WorkerError) as failure:
                list(track_sequence([anchor, last], {0: Anchor(mask)}, {}, None, None, scratch, lambda: None))
            self.assertEqual(failure.exception.code, code)


class WorkerTrackingFixtures(unittest.TestCase):
    def _stage(self, root, *, bad_pts=False, bad_output=False):
        def pts(ticks):
            return {"ticks": str(ticks), "timescale": 24}

        scope = suite_scope() | {"source_range": {"start": pts(0), "end": pts(2)}}
        width = height = 64
        rng = np.random.default_rng(32)
        gray = rng.uniform(0.03, 0.9, size=(height, width))
        rgba = np.ones((height, width, 4), dtype="<f4")
        rgba[:, :, :3] = gray[:, :, None]
        moved = rgba.copy()
        moved[:, 2:] = rgba[:, :-2]
        mask = np.zeros((height, width), dtype="<u2")
        mask[20:40, 20:40] = 65535
        inputs = {}

        def ref(name, data, media_type, role):
            reference = {"relative_path": "inputs/" + name, "byte_length": str(len(data)),
                         "sha256": sha256(data).hexdigest(), "media_type": media_type, "role": role}
            inputs[name] = (reference, data)
            return reference

        def frame(index, pixels):
            time = pts(index + 1 if bad_pts and index == 1 else index)
            return {"sample_index": index, "pts": pts(index), "duration": pts(1), "image": {
                "width": width, "height": height, "profile_id": "srgb_display_v1", "sample_encoding": "working_linear",
                "source_time": time, "linear_provenance": {
                    "source_sha256": scope["source_sha256"], "conversion_version": "tg-color-1", "source_time": time,
                },
                "artifact": ref(f"frame-{index}.rgba", pixels.tobytes(), "application/x-themegrade-rgbaf32le", "preview"),
            }}

        payload = {
            "frame_index_digest": "b" * 64, "orientation_transform_digest": "c" * 64,
            "mask_track_id": uid(42), "revision_id": uid(43), "source_width": width, "source_height": height,
            "width": width, "height": height, "feather_radius_px": 0, "tracker": {"adapter_id": "farneback_v1"},
            "frames": [frame(0, rgba), frame(1, moved)], "invisible_spans": [],
            "anchors": [{"sample_index": 0, "review_event_id": None,
                         "mask": ref("anchor.u16le", mask.tobytes(), "application/x-themegrade-mask-u16le", "mask")}],
        }
        attempt = staged(root, scope, [ref for ref, _ in inputs.values()])
        for ref, data in inputs.values():
            (attempt / ref["relative_path"]).write_bytes(data)
        if bad_output:
            (attempt / "outputs").rmdir()
            (attempt / "outputs").symlink_to(root, target_is_directory=True)
        return attempt, scope, payload, mask

    def test_staged_track_emits_canonical_manifest_and_verified_plane_digests(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            attempt, scope, payload, anchor = self._stage(root)
            rpc_id = uid(44)
            reply = call(root, request("mask.track", wrap(scope, payload), rpc_id))[rpc_id]
            self.assertNotIn("error", reply, reply)
            result = reply["result"]
            tracker = result["tracker"]
            self.assertEqual(tracker["adapter_version"], "tg-farneback-3")
            self.assertEqual(tracker["numpy_version"], np.__version__)
            ref = result["manifest"]
            manifest_bytes = (attempt / ref["relative_path"]).read_bytes()
            bundle = json.loads(manifest_bytes)
            self.assertEqual(manifest_bytes, canonical_json(bundle).encode())
            self.assertEqual(sha256(manifest_bytes).hexdigest(), ref["sha256"])
            self.assertEqual(bundle["review_state"], "proposed")
            self.assertEqual(bundle["source_asset_id"], scope["source_asset_id"])
            self.assertEqual(bundle["source_media_digest"], scope["source_sha256"])
            self.assertEqual(bundle["samples"][1]["pts"], {"ticks": "1", "timescale": 24})
            self.assertIsNone(bundle["model_weights_digest"])
            self.assertEqual(result["review_spans"], [])
            for index, entry in enumerate(bundle["samples"]):
                for key in ("mask_blob_sha256", "confidence_blob_sha256"):
                    digest = entry[key]
                    path = attempt / result["planes_directory"] / (digest + ".u16le")
                    plane = path.read_bytes()
                    self.assertEqual(sha256(plane).hexdigest(), digest)
                    if key != "mask_blob_sha256":
                        continue
                    coverage = np.frombuffer(plane, dtype="<u2").reshape(anchor.shape)
                    expected = np.roll(anchor, 2 * index, axis=1)
                    np.testing.assert_array_equal(coverage >= 32768, expected >= 32768)

    def test_tracks_reject_bad_provenance_and_output_symlinks_without_publishing(self):
        for problems, error in (({"bad_pts": True}, "E_OUT_OF_SCOPE"), ({"bad_output": True}, "E_IO")):
            with self.subTest(problems=problems), TemporaryDirectory() as directory:
                root = Path(directory)
                attempt, scope, payload, _ = self._stage(root, **problems)
                rpc_id = uid(45)
                reply = call(root, request("mask.track", wrap(scope, payload), rpc_id))[rpc_id]
                self.assertEqual(reply["error"]["data"]["code"], error)
                self.assertFalse((attempt / "outputs" / "mask-track").exists())
                self.assertFalse((root / "mask-track").exists())
