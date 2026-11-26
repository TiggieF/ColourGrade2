import json
from pathlib import Path
import unittest

from themegrade_worker.contracts import WorkerError, canonical_digest, canonical_json


class CanonicalJSONTests(unittest.TestCase):
    def test_swift_and_worker_share_expected_bytes_and_digest(self):
        vector_path = Path(__file__).resolve().parents[3] / "fixtures" / "canonical-json-vector.json"
        vector = json.loads(vector_path.read_bytes())
        value = json.loads(vector["wire"])
        self.assertEqual(canonical_json(value).encode(), vector["canonical"].encode())
        self.assertEqual(canonical_digest(value), vector["sha256"])

    def test_nonfinite_values_are_rejected(self):
        for value in (float("nan"), float("inf"), float("-inf")):
            with self.subTest(value=value), self.assertRaises(WorkerError):
                canonical_digest({"value": value})
