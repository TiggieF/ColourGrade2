"""Public evaluation CLI regression using the production worker and native renderer."""
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

ROOT = Path(__file__).resolve().parents[2]


class EngineeringEvaluationTest(unittest.TestCase):
    def test_run_freezes_held_out_groups_and_reuses_the_candidate_and_mask_controls(self):
        with TemporaryDirectory() as directory:
            output = Path(directory) / "trial"
            command = [sys.executable, str(ROOT / "tools/evaluation/run.py"), "run",
                       "--renderer", os.environ["THEMEGRADE_EVAL_RENDERER"], "--out", str(output)]
            subprocess.run(command, check=True, capture_output=True, text=True)
            report = json.loads((output / "results.json").read_text())
            split_bytes = (output / "split.json").read_bytes()
            self.assertEqual(report["split"]["sha256"], sha256(split_bytes).hexdigest())
            split = json.loads(split_bytes)["sources"]
            self.assertEqual([sum(row["partition"] == key for row in split)
                              for key in ("development", "validation", "test")], [6, 2, 3])
            self.assertEqual(report["human"]["acceptance"], {"started": 0, "approved": 0, "rate": None})
            self.assertFalse(report["ranker"]["activation_eligible"])
            self.assertIn("SYNTHETIC_EVIDENCE", report["ranker"]["failures"])
            self.assertEqual(report["ranker"]["fixture_decisive_pairs"], 9)
            self.assertEqual(len(report["cases"]), 3)
            for case in report["cases"]:
                self.assertEqual(set(case["methods"]), {"B0", "B1", "B2", "B3", "B4-retrieval", "B4", "B5",
                                                       "B5-no-temporal", "B5-corrected"})
                self.assertEqual(case["methods"]["B3"]["candidate_ids"], case["methods"]["B4"]["candidate_ids"])
                self.assertEqual(case["methods"]["B4-retrieval"]["candidate_ids"], case["methods"]["B4"]["candidate_ids"])
                self.assertEqual(case["methods"]["B5"]["mask_sha256"], case["methods"]["B5-no-temporal"]["mask_sha256"])
                self.assertEqual(case["methods"]["B5-corrected"]["mask"]["mean_iou"], 1.0)
            original = (output / "report.md").read_bytes()
            subprocess.run([sys.executable, str(ROOT / "tools/evaluation/run.py"), "report", str(output)],
                           check=True, capture_output=True)
            self.assertEqual(original, (output / "report.md").read_bytes())
            (output / "split.json").write_bytes(b"{}")
            regenerated = subprocess.run(
                [sys.executable, str(ROOT / "tools/evaluation/run.py"), "report", str(output)], capture_output=True)
            self.assertNotEqual(regenerated.returncode, 0)
