"""Offline Match Look review isolation, playback records and route-level decisions."""

from collections import defaultdict
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import unittest

import test_match_look as fixtures
from match_look import VERSIONS
from match_look_review import json_bytes, pack_review, prepare_reviewer, score_review, summarize_route


class ReviewerTests(unittest.TestCase):
    def setUp(self):
        fixture = fixtures.MatchLookPreparationTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        self.root = fixture.root
        self.study = fixture.study
        self.manifest = fixture.manifest
        self.pack = fixture.output
        self.roster = self.root / "roster.json"
        self.folder = self.root / "reviewer"
        self.response = self.root / "response.json"
        self.study["conditions"]["photo"].update(preference_scope="per_route", preference_analysis=fixtures.PLAN)
        fixture.prepare_pack_fixture(held_out=True)
        fixtures.write_json(self.roster, {"seed": "local-review", "participant_ids": ["one", "private-peer"]})

    def prepare(self):
        fixtures.write_json(self.manifest, self.study)
        pack_review(self.manifest, self.pack, "held_out", self.roster)
        prepare_reviewer(self.pack, "one", self.folder, rehearsal=True)
        assignment = (self.folder / "assignment.json").read_bytes()
        document = json.loads(assignment)
        result = {key: value for key, value in document.items() if key != "trials"}
        result["viewer_assignment_sha256"] = sha256(assignment).hexdigest()
        result["observations"] = []
        for trial in document["trials"]:
            row = {key: trial[key] for key in ("pair_id", "left", "right")}
            row.update(choice="left", left_usable=False, right_usable=True,
                       active_seconds=15, viewing_confirmed=True)
            if trial["source_kind"] == "video":
                row["playback_seconds"] = {"source": 4, "left": 4, "right": 4}
            result["observations"].append(row)
        return result

    def test_private_facts_absent_and_exact_order_and_media_verified(self):
        answer = self.prepare()
        assignment = (self.folder / "assignment.json").read_bytes()
        self.assertEqual({file.name for file in self.folder.iterdir()}, {"assignment.json", "media"})
        for text in ["private-peer", str(self.root), "creator_id", "preference_scope", "minimum_preference_share",
                     "review_nonce", "buildID", "baseline", "enhanced", *VERSIONS.values()]:
            self.assertNotIn(text.encode(), assignment)
        ordered = self.pack / "review" / "presentations" / "reviewer-0001" / "presentation.json"
        pairs = json.loads(ordered.read_bytes())["trials"]
        for trial, original in zip(json.loads(assignment)["trials"], pairs, strict=True):
            self.assertEqual(trial["pair_id"], original["pair_id"])
            for role in ("source", "reference", "left", "right"):
                media = trial["media"][role]
                self.assertEqual(Path(media["path"]).stem, role)
                copied = (self.folder / media["path"]).read_bytes()
                self.assertEqual(sha256(copied).hexdigest(), media["sha256"])
                self.assertEqual(copied, (self.pack / "review" / original["files"][role]).read_bytes())
        fixtures.write_json(self.response, answer)
        score = score_review(self.pack, [self.response])
        self.assertEqual(score["acceptance"], "unmeasured")
        self.assertEqual(len(score["routes"]), 4)
        self.assertTrue(score["routes"]["photo_with_video"]["prespecified"])
        self.assertFalse(score["routes"]["video_with_photo"]["prespecified"])
        self.assertEqual(score["routes"]["video_with_photo"]["viewer_confirmations"], 1)
        self.assertEqual(score["routes"]["photo_with_photo"]["enrolled_cases"], 0)
        self.assertTrue(all(row["decision"] == "retain_baseline" for row in score["routes"].values()))

    def test_refuses_unassigned_destinations_tampering_and_writes_into_review(self):
        self.prepare()
        with self.assertRaisesRegex(ValueError, "outside the private study"):
            prepare_reviewer(self.pack, "one", self.pack / "review" / "one")
        with self.assertRaisesRegex(ValueError, "frozen reviewer roster"):
            prepare_reviewer(self.pack, "other", self.root / "other")
        with self.assertRaisesRegex(ValueError, "outside the participant"):
            prepare_reviewer(self.pack, "private-peer", self.folder / "another")
        with self.assertRaises(FileExistsError):
            prepare_reviewer(self.pack, "one", self.folder)
        report = self.pack / "review" / "report.json"
        script = Path(__file__).with_name("match_look_review.py")
        run = subprocess.run([sys.executable, script, "score", self.pack, "--out", report],
                             capture_output=True, text=True)
        self.assertIn("outside the blinded review folder", run.stderr)
        self.assertFalse(report.exists())
        presentation = self.pack / "review" / "presentations" / "reviewer-0001" / "presentation.json"
        presentation.write_bytes(b"{}")
        with self.assertRaisesRegex(ValueError, "Frozen presentation changed"):
            prepare_reviewer(self.pack, "one", self.root / "bad")
        self.assertFalse((self.root / "bad").exists())

    def test_rehearsal_cannot_change_kind_or_partial_order_and_playback_is_required(self):
        answer = self.prepare()
        cases = []
        cases.append(({**answer, "data_kind": "human"}, "different viewer assignment"))
        forged = json.loads((self.folder / "assignment.json").read_bytes())
        forged["data_kind"] = "human"
        digest = sha256(json_bytes(forged)).hexdigest()
        cases.append(({**answer, "data_kind": "human", "viewer_assignment_sha256": digest}, "different viewer assignment"))
        cases.append(({key: val for key, val in answer.items() if key != "viewer_assignment_sha256"}, "assignment digest"))
        cases.append(({**answer, "observations": list(reversed(answer["observations"]))}, "assigned trial order"))
        cases.append(({**answer, "observations": answer["observations"][:1]}, "assigned trial order"))
        for change, error in [({"playback_seconds": {"left": 2}}, "full normal-speed"),
                              ({"active_seconds": 1}, "full normal-speed"),
                              ({"viewing_confirmed": False}, "confirm the display"),
                              ({"skip_reason": "declined"}, "cannot have a choice")]:
            changed = deepcopy(answer)
            next(item for item in changed["observations"] if "playback_seconds" in item).update(change)
            cases.append((changed, error))
        for changed, message in cases:
            with self.subTest(message=message):
                fixtures.write_json(self.response, changed)
                with self.assertRaisesRegex(ValueError, message):
                    score_review(self.pack, [self.response])

    def test_skip_is_accounted_for_separately_from_neither_and_missing_exports(self):
        self.study["cases"][0]["unavailable_reason"] = "Private technical failure"
        answer = self.prepare()
        row = answer["observations"][0]
        skip = {key: row[key] for key in ("left", "right", "pair_id")}
        answer["observations"] = [{**skip, "skip_reason": "declined"}]
        fixtures.write_json(self.response, answer)
        report = score_review(self.pack, [self.response])
        self.assertEqual(report["observation_count"], 0)
        video = report["routes"]["video_with_photo"]
        self.assertEqual(video["viewer_skips"], {"declined": 1})
        self.assertEqual(video["comparison"]["neither"], 0)
        self.assertEqual(video["unrated_pairs"], 1)
        self.assertEqual(video["unavailable_cases"], 0)
        self.assertEqual(report["routes"]["photo_with_video"]["unavailable_cases"], 1)
        self.assertNotIn("Private technical failure", (self.folder / "assignment.json").read_text())

    def test_source_also_used_as_a_reference_cannot_cross_partitions(self):
        photo, video = self.study["cases"]
        video.update(partition="development", reference=photo["source"], unavailable_reason="Missing exports")
        fixtures.write_json(self.manifest, self.study)
        with self.assertRaisesRegex(ValueError, "source bytes recur across partitions"):
            pack_review(self.manifest, self.pack, "held_out", self.roster)
        self.assertFalse(self.pack.exists())

    def test_route_scope_is_explicit_and_committed_before_scoring(self):
        rule = self.study["conditions"]["photo"]
        for scope, expected in [("subgroup", "choose medium or per_route"), ("per_route", "analysis plan")]:
            rule["preference_scope"] = scope
            rule.pop("preference_analysis", None)
            fixtures.write_json(self.manifest, self.study)
            with self.assertRaisesRegex(ValueError, expected):
                pack_review(self.manifest, self.pack, "held_out")
        rule.update(preference_scope="medium", preference_analysis=fixtures.PLAN)
        fixtures.write_json(self.response, self.prepare())
        audit = self.pack / "private-audit.json"
        private = json.loads(audit.read_bytes())
        private["preference_scopes"]["photo"] = "per_route"
        fixtures.write_json(audit, private)
        with self.assertRaisesRegex(ValueError, "Private analysis plan"):
            score_review(self.pack, [self.response])


class RouteTests(unittest.TestCase):
    def test_held_out_criterion_is_local_to_direction_and_never_approves_a_release(self):
        # Exercise the decision function on in-memory test rows only.
        sample = fixtures.MatchLookStatisticsTests()
        sample.setUp()
        pairs = {key: {"source_kind": "video", "reference_kind": "photo"} for key in sample.private}
        pairs["other"] = {"source_kind": "video", "reference_kind": "video"}
        sample.private["other"] = {"creator_id": "new", "session_id": "new"}
        settings = {**sample.conditions, "uncertainty_rule": "Frozen", "maximum_unavailable_fraction": 0.1}
        audit = {"holdout_unit": "creator", "conditions": {"video": settings}}
        rows = [sample.row(person, pair, "tie" if (person, pair) == (0, 0) else "left") |
                {"active_seconds": 12, "viewer": True, "follow_up": None, "usable": {"left": True, "right": True}}
                for person in range(6) for pair in range(6)]
        unavailable = [{"source_kind": "video", "reference_kind": "video"}]

        def summarize():
            return summarize_route("video", "photo", rows, pairs, sample.private, unavailable, audit, True, defaultdict(list))

        self.assertEqual(summarize()["preference_analysis"]["preference_criterion"], "unmeasured")
        audit["preference_scopes"] = {"video": "per_route"}
        result = summarize()
        self.assertEqual(result["preference_analysis"]["preference_criterion"], "met")
        self.assertEqual(result["decision"], "pending_independent_review")
        self.assertIn("full_clip_quality", result["requires_independent_review"])
        rows[0]["viewer"] = False
        self.assertEqual(summarize()["decision"], "retain_baseline")
        rows[0]["viewer"] = True
        unavailable.append({"source_kind": "video", "reference_kind": "photo"})
        self.assertEqual(summarize()["preference_analysis"]["preference_criterion"], "insufficient_technical_coverage")
        self.assertEqual(summarize()["decision"], "retain_baseline")


if __name__ == "__main__":
    unittest.main()
