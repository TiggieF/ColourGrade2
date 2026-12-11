"""Regression checks for Match Look study preparation and artifact binding."""

from base64 import b64decode
from collections import Counter, defaultdict
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from match_look import MEDIA, VERSIONS, prepare
from match_look_review import pack_review, prepare_follow_up, score_review, summarize_medium
from match_look_statistics import METHOD, analyze


PLAN = {"method": METHOD, "confidence_level": 0.95, "resamples": 2000, "seed": 17,
        "minimum_media_clusters": 2, "maximum_empty_fraction": 0.05}
BUILD = {"commit": "a" * 40, "buildID": "b" * 64, "workerVersion": "c" * 64, "sourceTreeDirty": False}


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

    def test_native_study_retains_no_change_and_checks_frozen_options_and_results(self):
        case = self.study["cases"][0]
        self.study["cases"] = [case]
        request = {"version": 1, "allowed_facets": ["exposure"], "strength": 1,
                   "source": {"kind": "photo", "path": case["source"]},
                   "reference": {"kind": "video", "path": case["reference"], "sample_index": 7}}
        published = self.root / "case-request.json"
        case_digest = write_json(published, request)
        write_json(self.manifest, self.study)
        for method, version in VERSIONS.items():
            directory = self.root / case[method]
            evidence_path = directory / "evidence.json"
            evidence = json.loads(evidence_path.read_bytes())
            time = {"ticks": "0", "timescale": 1}
            options = {"allowed_facets": ["exposure"], "strength": 1}
            status = None if method == "baseline" else "kept_base_no_improvement"
            result = {"source_sha256": evidence["source_sha256"], "source_time": time,
                      "options": options, "changed_parameter_paths": []}
            if status:
                result.update(fit_version=version, fit_status=status)
            result_digest = write_json(directory / "fit-result.json", result)
            output = b"same exported saved grade"
            (directory / "matched.png").write_bytes(output)
            evidence.update(study_fit={"case_sha256": case_digest, "source_time": time, "options": options,
                                       "source_sample_index": None, "reference_sample_index": 7,
                                       "outcome": "kept_base", "worker_fit_status": status,
                                       "worker_result_sha256": result_digest},
                            export_sha256=sha256(output).hexdigest())
            write_json(evidence_path, evidence)
        prepare(self.manifest, self.output)
        pair, = json.loads((self.output / "private-audit.json").read_bytes())["pairs"]
        self.assertTrue(pair["identical_exports"])
        self.assertEqual(pair["candidate_conditions"]["study_fit"]["reference_sample_index"], 7)
        self.assertTrue(all(item["study_fit"]["outcome"] == "kept_base" for item in pair["candidate_key"].values()))

        alternative = self.root / "unprepared"
        published.unlink()
        with self.assertRaises(FileNotFoundError):
            prepare(self.manifest, alternative)
        self.assertFalse(alternative.exists())
        self.assertEqual(write_json(published, request), case_digest)
        candidate = self.root / case["enhanced"]
        result_path = candidate / "fit-result.json"
        result = json.loads(result_path.read_bytes())
        result["options"]["strength"] = 0.5
        tampered = write_json(result_path, result)
        with self.assertRaisesRegex(ValueError, "fit result digest mismatch"):
            prepare(self.manifest, alternative)
        evidence_path = candidate / "evidence.json"
        evidence = json.loads(evidence_path.read_bytes())
        evidence["study_fit"]["worker_result_sha256"] = tampered
        write_json(evidence_path, evidence)
        with self.assertRaisesRegex(ValueError, "differs from the study media or options"):
            prepare(self.manifest, alternative)
        self.assertFalse(alternative.exists())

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
                if held_out:
                    evidence["build_info"] = BUILD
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

    def editable_fixture(self):
        self.prepare_pack_fixture()
        case = self.study["cases"][0]
        self.study["cases"] = [case]
        options = {"allowed_facets": ["exposure"], "strength": 1}
        request = {"version": 1, **options, "editable_follow_up": True,
                   "source": {"kind": "photo", "path": case["source"]},
                   "reference": {"kind": "video", "path": case["reference"], "sample_index": 7}}
        case_digest = write_json(self.root / "case-request.json", request)
        for method, version in VERSIONS.items():
            directory = self.root / case[method]
            evidence_path = directory / "evidence.json"
            evidence = json.loads(evidence_path.read_bytes())
            time = {"ticks": "0", "timescale": 1}
            status = "matched" if method == "enhanced" else None
            result = {"source_sha256": evidence["source_sha256"], "source_time": time, "options": options,
                      "changed_parameter_paths": ["/global_ops/0/params/ev"]}
            if status is not None:
                result.update(fit_version=version, fit_status=status)
            evidence["study_fit"] = {"case_sha256": case_digest, "source_time": time, "options": options,
                                     "source_sample_index": None, "reference_sample_index": 7,
                                     "outcome": "applied", "worker_fit_status": status,
                                     "worker_result_sha256": write_json(directory / "fit-result.json", result)}
            bundle = directory / "starter.themegrade"
            bundle.mkdir()
            members, originals = {}, []
            for identity, path in (("source", self.root / case["source"]),
                                   ("reference", self.root / case["reference"]), ("recipe", directory / "recipe.json")):
                data = path.read_bytes()
                digest = sha256(data).hexdigest()
                member = f"objects/sha256/{digest[:2]}/{digest[2:4]}/{digest}"
                (bundle / member).parent.mkdir(parents=True, exist_ok=True)
                (bundle / member).write_bytes(data)
                members[member] = digest
                if identity != "recipe":
                    originals.append({"asset_id": identity, "sha256": digest})
            members["manifest.json"] = write_json(bundle / "manifest.json", {"kind": "project",
                "media_policy": "include_sources", "originals": originals,
                "selected_clip_ids": ["clip"], "object_digests": sorted(members.values())})
            members["entities.json"] = write_json(bundle / "entities.json", {"tables": {
                "clip_instances": [{"id": "clip", "working_grade_version_id": evidence["grade"], "source_asset_id": "source"}],
                "grade_versions": [{"id": evidence["grade"], "recipe_sha256": evidence["recipe_sha256"]}],
            }})
            evidence["editable_starter"] = {"checksums_sha256": write_json(bundle / "checksums.json",
                {"schema_version": "1.0.0", "files": members}), "replay_export_sha256": evidence["export_sha256"]}
            write_json(evidence_path, evidence)
        write_json(self.manifest, self.study)

    def test_editable_follow_up_is_private_and_bound_to_first_pass_candidate_and_budget(self):
        self.editable_fixture()
        self.assertEqual(pack_review(self.manifest, self.output, "development"), 1)
        private, review, response = self.review_data()
        pair, = review["pairs"]
        paired, = private["pairs"]
        candidate = pair["left"]
        packed = self.output / paired["candidate_key"][candidate]["editable_starter"]["packed_path"]
        self.assertFalse(list((self.output / "review").rglob("*.themegrade")))
        self.assertNotIn("editable_starter", json.dumps(review))
        response.update(participant_id="fixture-reviewer", data_kind="synthetic")
        response_path = self.root / "first-pass.json"
        write_json(response_path, response)
        delivery = self.root / "delivery"
        with self.assertRaisesRegex(ValueError, "Complete the frozen first-pass judgment"):
            prepare_follow_up(self.output, response_path, pair["pair_id"], candidate, delivery)
        self.assertFalse(delivery.exists())
        item, = response["observations"]
        item.update(choice="left", active_seconds=4, left_usable=True, right_usable=True)
        write_json(response_path, response)
        with self.assertRaisesRegex(ValueError, "outside the first-pass review folder"):
            prepare_follow_up(self.output, response_path, pair["pair_id"], candidate, self.output / "review/delivery")
        content = next(packed.glob("objects/sha256/*/*/*"))
        original = content.read_bytes()
        content.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "Editable starter member changed"):
            prepare_follow_up(self.output, response_path, pair["pair_id"], candidate, delivery)
        self.assertFalse(delivery.exists())
        content.write_bytes(original)
        prepare_follow_up(self.output, response_path, pair["pair_id"], candidate, delivery)
        self.assertEqual({item.name for item in delivery.iterdir()}, {"starter.themegrade", "starter-receipt.json"})
        receipt = json.loads((delivery / "starter-receipt.json").read_bytes())
        self.assertEqual(receipt["candidate_id"], candidate)
        self.assertEqual(receipt["edit_budget_seconds"], self.study["conditions"]["photo"]["edit_budget_seconds"])
        item["follow_up"] = {"candidate_id": candidate, "status": "approved", "elapsed_seconds": 2, "revisions": 1}
        write_json(response_path, response)
        with self.assertRaisesRegex(ValueError, "not bound to the frozen first pass and starter"):
            score_review(self.output, [response_path])
        item["follow_up"]["starter_receipt"] = receipt
        write_json(response_path, response)
        scored = score_review(self.output, [response_path])
        self.assertEqual(scored["acceptance"], "unmeasured")
        self.assertEqual(sum(method["approved"] for method in scored["media"]["photo"]["edit_follow_up"].values()), 1)
        for changed in ({"choice": "tie"}, {"active_seconds": 5}):
            write_json(response_path, {**response, "observations": [{**item, **changed}]})
            with self.assertRaisesRegex(ValueError, "not bound to the frozen first pass and starter"):
                score_review(self.output, [response_path])

    def test_score_handles_actual_display_order_medians_and_no_synthetic_acceptance(self):
        self.study["cases"][0]["scene_type"] = "portrait"
        self.study["conditions"]["photo"]["preference_analysis"] = PLAN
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
        self.assertEqual(score["evaluation_build"], BUILD)
        photo, video = (score["media"][medium] for medium in ("photo", "video"))
        self.assertEqual(photo["comparison"]["enhanced_preference_share"], 0.75)
        self.assertEqual(photo["participants"], 2)
        self.assertEqual(photo["recording_sessions"], 1)
        self.assertEqual(photo["preference_analysis"]["interval_status"], "insufficient_clusters")
        self.assertEqual(photo["scene_outcomes"], [{"scene_type": "portrait", "enrolled_cases": 1, "unavailable_cases": 0,
                         "packed_pairs": 1, "rated_pairs": 1,
                         "observations": 2, "neither": 0, "unusable": {"baseline": 0, "enhanced": 0}}])
        self.assertEqual(photo["edit_follow_up"]["enhanced"]["approved_revisions"]["median"], 2)
        self.assertEqual(photo["edit_follow_up"]["enhanced"]["unfinished_elapsed_seconds"], [60])
        self.assertEqual(video["comparison"]["enhanced_preference_share"], 0)
        self.assertEqual(video["comparison"]["neither_rate"], 0.5)

    def test_unavailable_enrollment_keeps_the_reason_private_and_all_failed_medium_in_counts(self):
        self.prepare_pack_fixture(held_out=True)
        unavailable = self.study["cases"][1]
        unavailable.update(unavailable_reason="Enhanced export timed out.", scene_type="interior")
        del unavailable["enhanced"]
        manifest_digest = write_json(self.manifest, self.study)
        self.assertEqual(pack_review(self.manifest, self.output, "held_out"), 1)
        private, public, response = self.review_data()
        self.assertEqual(private["input_manifest_sha256"], manifest_digest)
        self.assertEqual([(case["task_id"], case["reason"]) for case in private["unavailable_cases"]],
                         [(unavailable["task_id"], unavailable["unavailable_reason"])])
        self.assertEqual([pair["source_kind"] for pair in public["pairs"]], ["photo"])
        roster = self.root / "roster.json"
        write_json(roster, {"seed": "fixture-order", "participant_ids": ["reviewer-01", "reviewer-02"]})
        roster_pack = self.root / "roster-pack"
        self.assertEqual(pack_review(self.manifest, roster_pack, "held_out", roster), 1)
        for folder in (self.output, roster_pack):
            for file in (folder / "review").rglob("*.json"):
                data = file.read_bytes()
                for private_text in (str(self.root), unavailable["unavailable_reason"], *VERSIONS.values()):
                    self.assertNotIn(private_text.encode(), data)
        response.update(participant_id="fixture-reviewer", data_kind="synthetic")
        path = self.root / "blank-response.json"
        write_json(path, response)
        report = score_review(self.output, [path])
        self.assertEqual(report["observation_count"], 0)
        self.assertEqual(report["acceptance"], "unmeasured")
        stills, clips = (report["media"][name] for name in ("photo", "video"))
        self.assertEqual(stills["unrated_pairs"], 1)
        self.assertEqual([clips[key] for key in ("enrolled_cases", "unavailable_cases", "packed_pairs", "rated_pairs")],
                         [1, 1, 0, 0])
        self.assertEqual(clips["scene_outcomes"][0]["scene_type"], "interior")
        self.assertEqual(clips["scene_outcomes"][0]["unavailable_cases"], 1)
        self.assertIsNone(clips["comparison"]["enhanced_preference_share"])
        self.assertEqual(clips["usability"]["enhanced"], {"usable": 0, "reviewed": 0})
        private["unavailable_cases"][0]["reason"] = "Changed after publication."
        write_json(self.output / "private-audit.json", private)
        with self.assertRaisesRegex(ValueError, "Private analysis plan or candidate mapping changed"):
            score_review(self.output, [path])

    def test_fully_unavailable_pack_can_be_reported_without_responses(self):
        self.prepare_pack_fixture(held_out=True)
        for case in self.study["cases"]:
            case["unavailable_reason"] = "Source unavailable at the assigned session."
            (self.root / case["source"]).unlink()
            del case["baseline"], case["enhanced"]
        write_json(self.manifest, self.study)
        self.assertEqual(pack_review(self.manifest, self.output, "held_out"), 0)
        report = score_review(self.output, [])
        self.assertEqual(report["acceptance"], "unmeasured")
        self.assertIsNone(report["data_kind"])
        self.assertEqual(report["observation_count"], 0)
        self.assertEqual(report["response_sha256"], [])
        self.assertEqual(len(report["unavailable_cases"]), 2)
        self.assertTrue(all(case["source_sha256"] is None for case in report["unavailable_cases"]))
        self.assertTrue(all(result["unavailable_cases"] == result["enrolled_cases"] == 1
                            for result in report["media"].values()))
        for file in (self.output / "review").rglob("*.json"):
            data = file.read_bytes()
            for private_text in (str(self.root), self.study["cases"][0]["unavailable_reason"], *VERSIONS.values()):
                self.assertNotIn(private_text.encode(), data)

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

    def test_score_binds_private_threshold_and_method_before_review(self):
        rule = self.study["conditions"]["photo"]
        rule["preference_analysis"] = {**PLAN, "seed": True}
        self.prepare_pack_fixture()
        with self.assertRaisesRegex(ValueError, "nonnegative seed"):
            pack_review(self.manifest, self.output, "development")
        rule["preference_analysis"] = PLAN
        write_json(self.manifest, self.study)
        pack_review(self.manifest, self.output, "development")
        private, public, response = self.review_data()
        self.assertEqual(public["version"], 2)
        self.assertNotIn("review_nonce", public)
        self.assertNotIn("preference_analysis", public["conditions"]["photo"])
        response.update(participant_id="synthetic-a", data_kind="synthetic")
        path = self.root / "response.json"
        write_json(path, response)
        self.assertEqual(score_review(self.output, [path])["observation_count"], 0)
        private["conditions"]["photo"]["minimum_preference_share"] = 0.99
        write_json(self.output / "private-audit.json", private)
        with self.assertRaisesRegex(ValueError, "Private analysis plan or candidate mapping changed"):
            score_review(self.output, [path])

    def test_held_out_analysis_requires_matching_clean_candidate_builds(self):
        self.study["conditions"]["photo"]["preference_analysis"] = PLAN
        self.prepare_pack_fixture(held_out=True)
        path = self.root / "photo-enhanced" / "evidence.json"
        evidence = json.loads(path.read_bytes())
        write_json(path, {**evidence, "build_info": {**BUILD, "buildID": "d" * 64}})
        with self.assertRaisesRegex(ValueError, "different recorded build"):
            pack_review(self.manifest, self.output, "held_out")
        write_json(path, {**evidence, "build_info": None})
        baseline = self.root / "photo-baseline" / "evidence.json"
        baseline_evidence = json.loads(baseline.read_bytes())
        write_json(baseline, {**baseline_evidence, "build_info": None})
        with self.assertRaisesRegex(ValueError, "requires a clean packaged build"):
            pack_review(self.manifest, self.output, "held_out")
        write_json(path, evidence)
        write_json(baseline, baseline_evidence)
        self.assertEqual(pack_review(self.manifest, self.output, "held_out"), 2)

    def test_rosters_freeze_blinded_and_counterbalanced_presentations(self):
        self.prepare_pack_fixture()
        roster = self.root / "roster.json"
        for count in (4, 5):
            with self.subTest(participants=count):
                participants = [f"reviewer {index}" for index in range(count)]
                write_json(roster, {"seed": "fixed", "participant_ids": participants})
                output = self.root / f"roster-{count}"
                self.assertEqual(pack_review(self.manifest, output, "development", roster), 2)
                audit = json.loads((output / "private-audit.json").read_bytes())
                review = output / "review"
                keys = {row["pair_id"]: row["candidate_key"] for row in audit["pairs"]}
                sides = defaultdict(Counter)
                responses = []
                for participant in participants:
                    record = audit["presentations"][participant]
                    folder = review / record["folder"]
                    data = (folder / "presentation.json").read_bytes()
                    trials = json.loads(data)["trials"]
                    response = json.loads((folder / "responses-template.json").read_bytes())
                    self.assertEqual(response["participant_id"], participant)
                    self.assertEqual(response["presentation_sha256"], sha256(data).hexdigest())
                    self.assertNotIn(b"baseline", data)
                    self.assertNotIn(b"enhanced", data)
                    for pair, row in zip(trials, response["observations"], strict=True):
                        self.assertEqual(pair["pair_id"], row["pair_id"])
                        candidates = keys[pair["pair_id"]]
                        sides[pair["pair_id"]][candidates[pair["left"]]["fitter"]] += 1
                        for side in ("left", "right"):
                            self.assertEqual(pair[side], row[side])
                            given = (review / pair["files"][side]).read_bytes()
                            self.assertEqual(sha256(given).hexdigest(), candidates[row[side]]["export_sha256"])
                        row.update(choice="left", active_seconds=4, left_usable=True, right_usable=True)
                    path = self.root / f"{participant}.json"
                    write_json(path, {**response, "data_kind": "synthetic"})
                    responses.append(path)
                self.assertTrue(all(abs(wins[VERSIONS["enhanced"]] - wins[VERSIONS["baseline"]]) <= 1 for wins in sides.values()))
                report = score_review(output, responses)
                self.assertEqual(report["counterbalanced_roster_size"], count)
                self.assertEqual(report["observation_count"], 2 * count)
                self.assertEqual(report["acceptance"], "unmeasured")
        write_json(roster, {"seed": "fixed", "participant_ids": ["one", "one"]})
        with self.assertRaisesRegex(ValueError, "duplicate pseudonyms"):
            pack_review(self.manifest, self.output, "development", roster)

    def test_frozen_presentation_refuses_altered_sides_and_other_reviewers(self):
        self.prepare_pack_fixture()
        roster = self.root / "roster.json"
        write_json(roster, {"seed": "fixed", "participant_ids": ["reviewer-01", "reviewer-02"]})
        pack_review(self.manifest, self.output, "development", roster)
        folder = self.output / "review" / "presentations" / "reviewer-0001"
        response = json.loads((folder / "responses-template.json").read_bytes())
        path = self.root / "response.json"
        write_json(path, {**response, "participant_id": "reviewer-02"})
        with self.assertRaisesRegex(ValueError, "does not match a frozen presentation"):
            score_review(self.output, [path])
        row = response["observations"][0]
        row["left"], row["right"] = row["right"], row["left"]
        write_json(path, response)
        with self.assertRaisesRegex(ValueError, "submitted sides differ"):
            score_review(self.output, [path])
        assignment = folder / "presentation.json"
        assignment.write_bytes(assignment.read_bytes() + b"\n")
        with self.assertRaisesRegex(ValueError, "Frozen presentation changed"):
            score_review(self.output, [path])


class MatchLookStatisticsTests(unittest.TestCase):
    def setUp(self):
        self.conditions = {"preference_analysis": PLAN, "held_out_case_target": 3,
                           "participant_target": 3, "minimum_preference_share": 0.55}
        self.private = {str(index): {"creator_id": f"creator-{index // 2}", "session_id": f"session-{index}"}
                        for index in range(6)}

    def row(self, participant, pair_id, choice):
        return {"participant": str(participant), "pair_id": str(pair_id), "choice": choice,
                "method": {"left": "enhanced", "right": "baseline"}}

    def test_predeclared_interval_groups_repeated_raters_and_creator_sessions(self):
        rows = [self.row(participant, pair, "tie" if (participant, pair) == (0, 0) else "left")
                for participant in range(6) for pair in range(6)]
        rows.append(self.row(20, 0, "neither"))
        result = analyze(rows, self.private, self.conditions, "creator", True)
        self.assertEqual(result, analyze(list(reversed(rows)), self.private, self.conditions, "creator", True))
        self.assertEqual(result["media_clusters_contributing"], 3)
        self.assertEqual(result["pairs_contributing"], 6)
        self.assertEqual(result["participants_contributing"], 6)
        self.assertEqual(result["occupied_cells"], 18)
        self.assertEqual(result["nonempty_resamples"], PLAN["resamples"])
        self.assertEqual(result["interval_status"], "estimated")
        self.assertEqual(result["preference_criterion"], "met")
        self.assertGreaterEqual(result["percentile_interval"][0], 0.55)
        self.assertEqual(result["percentile_interval"][1], 1)
        rehearsal = analyze(rows, self.private, self.conditions, "creator", False)
        self.assertEqual(rehearsal["percentile_interval"], result["percentile_interval"])
        self.assertEqual(rehearsal["preference_criterion"], "unmeasured")
        self.assertEqual(analyze(rows, self.private, self.conditions, "source_group", False)["media_clusters_contributing"], 6)

    def test_withholds_criterion_for_missing_overlap_and_degenerate_interval(self):
        rows = [self.row(0, 0, "left"), self.row(1, 2, "right")]
        sparse = analyze(rows, self.private, self.conditions, "creator", True)
        self.assertEqual(sparse["interval_status"], "sparse_overlap")
        self.assertIsNone(sparse["percentile_interval"])
        self.assertGreater(sparse["empty_resamples"], PLAN["maximum_empty_fraction"] * PLAN["resamples"])
        agreement = [self.row(participant, pair, "left") for participant in range(4) for pair in range(6)]
        degenerate = analyze(agreement, self.private, self.conditions, "creator", True)
        self.assertEqual(degenerate["interval_status"], "degenerate")
        self.assertEqual(degenerate["preference_criterion"], "unmeasured")

    def test_technical_exclusions_require_a_prospective_limit_for_qualification(self):
        cases = set(self.private)
        rows = [self.row(participant, pair, "tie" if (participant, pair) == (0, 0) else "left") |
                {"active_seconds": 8, "follow_up": None, "usable": {"left": True, "right": True}}
                for participant in range(6) for pair in range(6)]
        rule = {**self.conditions, "uncertainty_rule": "The lower endpoint must reach the threshold."}
        unavailable = [{"scene_type": "interior"}]
        for limit, coverage, criterion in ((None, "missing_limit", "insufficient_technical_coverage"),
                                           (0.10, "above_limit", "insufficient_technical_coverage"),
                                           (0.15, "within_limit", "met")):
            with self.subTest(limit=limit):
                settings = rule if limit is None else {**rule, "maximum_unavailable_fraction": limit}
                report = summarize_medium(rows, cases, self.private, settings, "creator", True, unavailable)
                self.assertEqual(report["enrolled_cases"], 7)
                self.assertEqual(report["unavailable_cases"], 1)
                self.assertEqual(report["preference_analysis"]["preference_criterion"], criterion)
                self.assertEqual(report["technical_coverage"]["status"], coverage)
                self.assertEqual(report["comparison"]["enhanced_wins"], 35)
        settings = {**rule, "held_out_case_target": 7, "maximum_unavailable_fraction": 0.15}
        report = summarize_medium(rows, cases, self.private, settings, "creator", True, unavailable)
        self.assertEqual(report["enrolled_cases"], 7)
        self.assertEqual(report["rated_pairs"], 6)
        self.assertEqual(report["preference_analysis"]["pairs_contributing"], 6)
        self.assertEqual(report["preference_analysis"]["preference_criterion"], "insufficient_coverage")

if __name__ == "__main__":
    unittest.main()
