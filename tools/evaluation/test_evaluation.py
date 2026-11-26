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
            run = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertIn("3/3", run.stdout)
            report = json.loads((output / "results.json").read_text())
            split_bytes = (output / "split.json").read_bytes()
            self.assertEqual(report["split"]["sha256"], sha256(split_bytes).hexdigest())
            split = json.loads(split_bytes)["sources"]
            self.assertEqual([sum(row["partition"] == key for row in split)
                              for key in ("development", "validation", "test")], [9, 3, 3])
            dev_source_ids = {row["source_group_id"] for row in split if row["partition"] == "development"}
            test_source_ids = {row["source_group_id"] for row in split if row["partition"] == "test"}
            references = json.loads((output / "protocol/development-references.json").read_text())
            self.assertTrue(all(row["source_group_id"] in dev_source_ids for row in references))
            self.assertTrue(all(row["source_group_id"] in test_source_ids for row in report["cases"]))
            self.assertEqual(report["human"]["acceptance"], {"started": 0, "approved": 0, "rate": None})
            self.assertFalse(report["ranker"]["activation_eligible"])
            self.assertIn("SYNTHETIC_EVIDENCE", report["ranker"]["failures"])
            self.assertEqual(report["ranker"]["fixture_decisive_pairs"], 9)
            ranker = report["ranker"]
            self.assertEqual(ranker["calibration_decisive_pairs"] + ranker["calibration_ties"], 36)
            self.assertEqual(report["ranker"]["coefficient_delta"], 0)
            self.assertEqual(report["test_counts"], {"started": 3, "completed": 3, "failed": 0})
            self.assertFalse(report["ranker"]["active"])
            model = json.loads((output / "ranker/model.json").read_text())
            self.assertEqual({source_id for source_id, _ in model["training_sources"]}, dev_source_ids)
            self.assertEqual(len(report["cases"]), 3)
            for case in report["cases"]:
                self.assertEqual(set(case["methods"]), {"B0", "B1", "B2", "B3", "B4-retrieval", "B4", "B5",
                                                       "B5-no-temporal", "B5-corrected"})
                self.assertEqual(case["methods"]["B3"]["candidate_ids"], case["methods"]["B4"]["candidate_ids"])
                self.assertEqual(case["methods"]["B4-retrieval"]["candidate_ids"], case["methods"]["B4"]["candidate_ids"])
                self.assertEqual(case["methods"]["B5"]["mask_sha256"], case["methods"]["B5-no-temporal"]["mask_sha256"])
                self.assertEqual(case["methods"]["B5"]["local_exposure_ev"],
                                 case["methods"]["B5-corrected"]["local_exposure_ev"])
                self.assertEqual(case["methods"]["B5-corrected"]["mask"]["mean_iou"], 1.0)
                self.assertEqual(case["foreign_theme_retrieval_canaries_rejected"], 1)
                self.assertLessEqual(case["methods"]["B0"]["linear_identity_max_error"], 2e-6)
                self.assertEqual([frame["sha256"] for frame in case["methods"]["B3"]["frames"]],
                                 [frame["sha256"] for frame in case["methods"]["B4-retrieval"]["frames"]])
            moving = next(case for case in report["cases"] if case["scenario"] == "translation")
            self.assertLess(moving["methods"]["B5"]["temporal"]["edit_residual"],
                            moving["methods"]["B5-no-temporal"]["temporal"]["edit_residual"])
            occlusion = next(case for case in report["cases"] if case["scenario"] == "occlusion_reentry")
            self.assertGreater(occlusion["methods"]["B5"]["mask"]["frames"][2]["false_positive_area_pixels"], 0)
            cut = next(case for case in report["cases"] if case["scenario"] == "cut_and_exposure")
            self.assertIn({"current": 3, "excluded": "cut"}, cut["methods"]["B5"]["temporal"]["pairs"])
            self.assertEqual(cut["methods"]["B5"]["local_exposure_ev"][3],
                             cut["methods"]["B5-no-temporal"]["local_exposure_ev"][3])
            original = (output / "report.md").read_bytes()
            subprocess.run([sys.executable, str(ROOT / "tools/evaluation/run.py"), "report", str(output)],
                           check=True, capture_output=True)
            self.assertEqual(original, (output / "report.md").read_bytes())
            regenerate_command = [sys.executable, str(ROOT / "tools/evaluation/run.py"), "report", str(output)]
            frame = output / moving["methods"]["B5"]["frames"][0]["path"]
            frame_bytes = frame.read_bytes()
            frame.write_bytes(b"\xff" + frame_bytes[1:])
            regenerated = subprocess.run(regenerate_command, capture_output=True, text=True)
            self.assertNotEqual(regenerated.returncode, 0)
            self.assertIn(frame.name, regenerated.stderr)
            self.assertEqual(original, (output / "report.md").read_bytes())
            frame.write_bytes(frame_bytes)
            (output / "split.json").write_bytes(b"{}")
            regenerated = subprocess.run(regenerate_command, capture_output=True, text=True)
            self.assertNotEqual(regenerated.returncode, 0)
            self.assertIn("split.json", regenerated.stderr)
