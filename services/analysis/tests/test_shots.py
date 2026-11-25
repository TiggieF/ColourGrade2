import unittest

from themegrade_worker.contracts import WorkerError
from themegrade_worker.shots import analyze_shots, shot_histograms
from test_protocol import suite_scope
from test_reference import InMemoryDerivatives


def clock(ticks, timescale=24):
    return {"ticks": str(ticks), "timescale": timescale}


def no_cancel():
    pass


def scope_for(first, last):
    return suite_scope() | {"source_range": {"start": first, "end": last}}


def make_frames(access, rgb_values, timestamps=None, durations=None):
    return [
        {
            "sample_index": index,
            "pts": clock(index) if timestamps is None else timestamps[index],
            "duration": clock(1) if durations is None else durations[index],
            "image": access.image("preview", (value,) * 3),
        }
        for index, value in enumerate(rgb_values)
    ]


class ShotAnalysisTests(unittest.TestCase):
    def test_flash_suppresses_two_cut_edges_and_partition_uses_exact_vfr(self):
        access = InMemoryDerivatives()
        timestamps = [clock(0), clock(1), clock(1, 8), clock(1, 6), clock(5)]
        durations = [clock(1), clock(1, 12), clock(1), clock(1), clock(1, 12)]
        scope = scope_for(timestamps[0], clock(7))
        payload = {"frame_index_digest": "b" * 64,
                   "frames": make_frames(access, [0, 1, 0, 0.5, 0.5], timestamps, durations)}
        result = analyze_shots(payload, scope, access, no_cancel)
        self.assertEqual([(flash["sample_index"], flash["return_score"]) for flash in result["flashes"]], [(1, 0)])
        self.assertEqual([cut["sample_index"] for cut in result["cuts"]], [3])
        self.assertEqual([cut["score"] for cut in result["cuts"]], [1])
        self.assertEqual([shot["source_range"] for shot in result["shots"]], [
            {"start": clock(0, 1), "end": clock(1, 6)},
            {"start": clock(1, 6), "end": clock(7)},
        ])
        self.assertEqual([sample["sample_index"] for sample in result["shots"][0]["representative_samples"]],
                         [0, 1, 2])
        replaced = analyze_shots(payload | {"manual_cut_sample_indices": [2, 4]}, scope, access, no_cancel)
        self.assertEqual([cut["sample_index"] for cut in replaced["cuts"]], [2, 4])
        self.assertEqual([cut["sample_index"] for cut in replaced["automatic_cuts"]], [3])

    def test_flash_state_spans_histogram_artifact_boundaries(self):
        import hashlib
        import json
        access = InMemoryDerivatives()
        frames = make_frames(access, [0, 1, 0, 0.5, 0.5])
        scope = scope_for(clock(0), clock(5))
        base = {"frame_index_digest": "b" * 64}
        artifacts = []
        for sequence, batch in enumerate((frames[:2], frames[2:])):
            histogram = shot_histograms(base | {"frames": batch}, scope, access, no_cancel)
            data = json.dumps(histogram, separators=(",", ":")).encode("utf-8")
            digest = hashlib.sha256(data).hexdigest()
            access.data[digest] = data
            artifacts.append({"sha256": digest, "relative_path": f"inputs/hist{sequence}.json",
                              "byte_length": str(len(data)), "role": "descriptor", "media_type": "application/json"})
        one = analyze_shots(base | {"frames": frames}, scope, access, no_cancel)
        batch = analyze_shots(base | {"histogram_artifacts": artifacts}, scope, access, no_cancel)
        self.assertEqual(one, batch)

    def test_representative_batches_do_not_drop_shots_beyond_initial_budget(self):
        access = InMemoryDerivatives()
        levels = [float(index // 2 % 2) for index in range(194)]
        scope = scope_for(clock(0), clock(194))
        result = analyze_shots({"frame_index_digest": "b" * 64, "frames": make_frames(access, levels)},
                               scope, access, no_cancel)
        self.assertEqual(len(result["shots"]), 97)
        self.assertEqual([len(batch) for batch in result["representative_batches"]], [96, 2])
        self.assertEqual(result["representative_batches"][0][0]["sample_index"], 0)
        self.assertEqual([row["sample_index"] for row in result["representative_batches"][1]], [192, 193])
        self.assertTrue(all(row["representative_samples"] for row in result["shots"]))

    def test_rejects_a_gap_in_nominally_continuous_source(self):
        access = InMemoryDerivatives()
        frames = make_frames(access, [0, 1], [clock(0), clock(2)])
        with self.assertRaises(WorkerError) as failure:
            analyze_shots({"frame_index_digest": "b" * 64, "frames": frames},
                          scope_for(clock(0), clock(3)), access, no_cancel)
        self.assertEqual(failure.exception.code, "E_UNSUPPORTED_MEDIA")


if __name__ == "__main__":
    unittest.main()
