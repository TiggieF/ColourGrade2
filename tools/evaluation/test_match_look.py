"""Regression checks for Match Look study preparation and artifact binding."""

from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from match_look import MEDIA, VERSIONS, prepare


def write_json(path, value):
    data = json.dumps(value).encode()
    path.write_bytes(data)
    return sha256(data).hexdigest()


class MatchLookPreparationTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.manifest = self.root / "study.json"
        self.output = self.root / "output"
        self.study = {
            "version": 1, "study_id": "match-look-fixture", "seed": "frozen-seed", "holdout_unit": "creator",
            "conditions": {kind: {"presentation_mode": mode, "display_conditions": "Same colour-managed display",
                                  "held_out_case_target": 8, "participant_target": 4,
                                  "edit_budget_seconds": 60, "minimum_preference_share": 0.56,
                                  "uncertainty_rule": "Paired interval by session and participant",
                                  "exclusion_rule": "Report all excluded technical failures"}
                           for kind, (_, mode) in MEDIA.items()},
            "cases": [self.case("photo", "video"), self.case("video", "photo")],
        }

    def case(self, source_kind, reference_kind):
        source = f"source-{source_kind}"
        reference = f"reference-{reference_kind}"
        (self.root / source).write_bytes(source.encode())
        (self.root / reference).write_bytes(reference.encode())
        case = {"task_id": source, "source_group": source, "creator_id": source, "session_id": "session-1",
                "partition": "development", "source_kind": source_kind, "reference_kind": reference_kind,
                "brief": {"match": "Cool shadows", "preserve": "Natural skin colours"},
                "source": source, "reference": reference}
        for method, version in VERSIONS.items():
            directory = self.root / f"{source_kind}-{method}"
            directory.mkdir()
            case[method] = directory.name
            recipe_digest = write_json(directory / "recipe.json", {"engine_version": "tg-color-1",
                "input_profile_id": "source-profile", "working_space_id": "working", "output_profile_id": "output"})
            export = f"{source_kind}:{method}".encode()
            (directory / MEDIA[source_kind][0]).write_bytes(export)
            export_digest = sha256(export).hexdigest()
            evidence = {
                "fit_version": version, "source_sha256": sha256(source.encode()).hexdigest(),
                "reference_sha256": sha256(reference.encode()).hexdigest(), "reference_frame_sha256": "3" * 64,
                "reference_time": {"ticks": "13", "timescale": 30} if reference_kind == "video" else None,
                "grade": f"{source_kind}-{method}", "recipe_sha256": recipe_digest, "export_sha256": export_digest,
                "output": {"width": 24, "height": 12} if source_kind == "photo" else {
                    "frame_count": 16, "audio_samples": "48000", "output_sha256": export_digest},
            }
            write_json(directory / "evidence.json", evidence)
        return case

    def test_public_cli_produces_a_bound_audit_and_a_method_free_deterministic_sheet(self):
        manifest_digest = write_json(self.manifest, self.study)
        command = [sys.executable, str(Path(__file__).with_name("match_look.py")), str(self.manifest),
                   "--out", str(self.output)]
        run = subprocess.run(command, check=True, capture_output=True, text=True)
        self.assertIn("Prepared 2 pairs", run.stdout)
        audit = json.loads((self.output / "private-audit.json").read_bytes())
        self.assertEqual(audit["input_manifest_sha256"], manifest_digest)
        self.assertEqual(audit["pair_counts"], {kind: {"development": 1, "held_out": 0} for kind in MEDIA})
        self.assertEqual(audit["acceptance"], "unmeasured")
        self.assertEqual(audit["judgment_count"], 0)
        sheet_bytes = (self.output / "comparison-sheet.json").read_bytes()
        self.assertNotIn(b"baseline", sheet_bytes)
        self.assertNotIn(b"enhanced", sheet_bytes)
        self.assertNotIn(str(self.root).encode(), sheet_bytes)
        sheet = json.loads(sheet_bytes)
        for row, pick in zip(audit["pairs"], sheet["pairs"], strict=True):
            self.assertEqual(row["pair_id"], pick["pair_id"])
            self.assertEqual({row["candidate_key"][pick[side]]["fitter"] for side in ("left", "right")},
                             set(VERSIONS.values()))
            self.assertFalse(row["identical_exports"])
        regenerated = self.root / "regenerated"
        prepare(self.manifest, regenerated)
        self.assertEqual((regenerated / "comparison-sheet.json").read_bytes(), sheet_bytes)

    def test_tampered_export_and_unmatched_reference_frame_fail_before_output(self):
        write_json(self.manifest, self.study)
        export = self.root / "photo-enhanced" / "matched.png"
        original = export.read_bytes()
        export.write_bytes(b"other output")
        with self.assertRaisesRegex(ValueError, "export digest mismatch"):
            prepare(self.manifest, self.output)
        self.assertFalse(self.output.exists())
        export.write_bytes(original)
        evidence = self.root / "photo-enhanced" / "evidence.json"
        data = json.loads(evidence.read_bytes())
        data["reference_time"] = {"ticks": "11", "timescale": 30}
        write_json(evidence, data)
        with self.assertRaisesRegex(ValueError, "different reference frames or times"):
            prepare(self.manifest, self.output)
        self.assertFalse(self.output.exists())

    def test_rejects_cross_partition_creators_and_missing_media_conditions(self):
        photo, video = self.study["cases"]
        video.update(creator_id=photo["creator_id"], session_id="session-2", partition="held_out", rights_cleared=True)
        write_json(self.manifest, self.study)
        with self.assertRaisesRegex(ValueError, "creator crosses partitions"):
            prepare(self.manifest, self.output)
        del self.study["conditions"]["video"]
        write_json(self.manifest, self.study)
        with self.assertRaisesRegex(ValueError, "separate photo and video conditions"):
            prepare(self.manifest, self.output)


if __name__ == "__main__":
    unittest.main()
