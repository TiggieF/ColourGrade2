"""Regression checks for Match Look study preparation and artifact binding."""

from base64 import b64decode
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from match_look import MEDIA, VERSIONS, prepare
from match_look_review import pack_review, score_review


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

    def prepare_pack_fixture(self, held_out=False):
        png = b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
        frame = sha256(png).hexdigest()
        for case in self.study["cases"]:
            if held_out:
                case.update(partition="held_out", rights_cleared=True)
            source = self.root / case["source"]
            suffix = ".png" if case["source_kind"] == "photo" else ".mov"
            source = source.rename(source.with_suffix(suffix))
            case["source"] = source.name
            for method in VERSIONS:
                folder = self.root / case[method]
                evidence_path = folder / "evidence.json"
                evidence = json.loads(evidence_path.read_bytes())
                evidence["reference_frame_sha256"] = frame
                write_json(evidence_path, evidence)
                store = folder / "Library" / "objects" / "sha256" / frame[:2] / frame[2:4]
                store.mkdir(parents=True)
                (store / frame).write_bytes(png)
        write_json(self.manifest, self.study)
        return png

    def review_data(self):
        private = json.loads((self.output / "private-audit.json").read_bytes())
        review = self.output / "review"
        public = json.loads((review / "review.json").read_bytes())
        template = json.loads((review / "responses-template.json").read_bytes())
        return private, public, template

    def test_pack_materializes_frozen_source_reference_and_blinded_outputs(self):
        reference = self.prepare_pack_fixture()
        self.assertEqual(pack_review(self.manifest, self.output, "development"), 2)
        private, public, template = self.review_data()
        review_root = self.output / "review"
        self.assertEqual(private["review_pack"]["review_sha256"], template["review_sha256"])
        private_cases = {row["pair_id"]: row for row in private["pairs"]}
        for case in public["pairs"]:
            evidence = private_cases[case["pair_id"]]
            files = case["files"]
            self.assertEqual((review_root / files["reference"]).read_bytes(), reference)
            self.assertEqual((review_root / files["source"]).read_bytes(), Path(evidence["source_path"]).read_bytes())
            for side in ("left", "right"):
                copy = (review_root / files[side]).read_bytes()
                self.assertEqual(sha256(copy).hexdigest(), evidence["candidate_key"][case[side]]["export_sha256"])
        public_data = (review_root / "review.json").read_bytes()
        self.assertNotIn(str(self.root).encode(), public_data)
        self.assertNotIn(b"baseline", public_data)
        self.assertNotIn(b"enhanced", public_data)
        self.assertFalse((review_root / "private-audit.json").exists())

    def test_score_handles_actual_display_order_medians_and_no_synthetic_acceptance(self):
        self.prepare_pack_fixture(held_out=True)
        pack_review(self.manifest, self.output, "held_out")
        private, public, template = self.review_data()
        keys = {row["pair_id"]: row["candidate_key"] for row in private["pairs"]}
        cases = {row["pair_id"]: row["source_kind"] for row in public["pairs"]}
        responses = []
        for participant in ("synthetic-a", "synthetic-b"):
            result = json.loads(json.dumps(template))
            result.update(participant_id=participant, data_kind="synthetic")
            for row in result["observations"]:
                pair_id = row["pair_id"]
                if participant.endswith("b"):
                    row["left"], row["right"] = row["right"], row["left"]
                enhanced = next(side for side in ("left", "right") if keys[pair_id][row[side]]["fitter"] == VERSIONS["enhanced"])
                baseline = "right" if enhanced == "left" else "left"
                row.update(active_seconds=8, left_usable=True, right_usable=True)
                if cases[pair_id] == "photo":
                    row["choice"] = enhanced if participant.endswith("a") else "tie"
                    row["follow_up"] = {"candidate_id": row[enhanced], "status": "approved" if participant.endswith("a") else "timeout",
                                        "elapsed_seconds": 20 if participant.endswith("a") else 60, "revisions": 2}
                else:
                    row["choice"] = baseline if participant.endswith("b") else "neither"
            path = self.root / f"{participant}.json"
            write_json(path, result)
            responses.append(path)
        score = score_review(self.output, responses)
        self.assertEqual(score, score_review(self.output, list(reversed(responses))))
        self.assertEqual(score["observation_count"], 4)
        self.assertEqual(score["acceptance"], "unmeasured")
        photo, video = (score["media"][medium] for medium in ("photo", "video"))
        self.assertEqual(photo["comparison"]["enhanced_preference_share"], 0.75)
        self.assertEqual(photo["participants"], 2)
        self.assertEqual(photo["recording_sessions"], 1)
        self.assertEqual(photo["edit_follow_up"]["enhanced"]["approved_revisions"]["median"], 2)
        self.assertEqual(photo["edit_follow_up"]["enhanced"]["unfinished_elapsed_seconds"], [60])
        self.assertEqual(video["comparison"]["enhanced_preference_share"], 0)
        self.assertEqual(video["comparison"]["neither_rate"], 0.5)

    def test_score_rejects_unbound_duplicate_and_modified_observations_or_media(self):
        self.prepare_pack_fixture()
        pack_review(self.manifest, self.output, "development")
        _, public, response = self.review_data()
        response.update(participant_id="synthetic-a", data_kind="synthetic")
        response["observations"][0].update(choice="left", active_seconds=3, left_usable=True, right_usable=False)
        path = self.root / "response.json"
        write_json(path, response)
        with self.assertRaisesRegex(ValueError, "duplicate observation"):
            score_review(self.output, [path, path])
        bad_response = {**response, "review_sha256": "0" * 64}
        write_json(path, bad_response)
        with self.assertRaisesRegex(ValueError, "another review pack"):
            score_review(self.output, [path])
        write_json(path, response)
        file = self.output / "review" / public["pairs"][0]["files"]["left"]
        file.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "Review media changed"):
            score_review(self.output, [path])


if __name__ == "__main__":
    unittest.main()
