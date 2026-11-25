from dataclasses import replace
from fractions import Fraction
from hashlib import sha256
import math
import unittest

import numpy as np

from themegrade_worker.contracts import WorkerError
from themegrade_worker.preference import (
    ComparisonEvidence,
    FrozenEvidence,
    GradeEvidence,
    OutcomeStatistics,
    SourceContext,
    SourceGroupSplit,
    TrainingRow,
    extract_outcome,
    features,
    fit_preference,
    freeze_evidence,
)
from test_protocol import uid


class PreferenceFeatureTests(unittest.TestCase):
    def test_rendered_statistics_use_nearest_rank_and_preclip_fraction(self):
        rgb = np.array([[[1.2, 0, 0], [0, 0, 1]], [[0, 0, 0], [1, 1, 1]]])
        outcome = extract_outcome([rgb])
        self.assertAlmostEqual(outcome.mean_y, 0.3212)
        self.assertEqual(outcome.p05_y, 0)
        self.assertAlmostEqual(outcome.median_y, 0.0722)
        self.assertAlmostEqual(outcome.p95_y, 1)
        self.assertAlmostEqual(outcome.mean_saturation, 0.5)
        self.assertAlmostEqual(outcome.mean_red_minus_blue, 0)
        self.assertAlmostEqual(outcome.mean_green_minus_red_blue, -0.25)
        self.assertEqual(outcome.clipped_fraction, 0.25)

    def test_pools_matching_video_samples_and_uses_the_output_profile(self):
        red = np.array([[[0.25, 0, 0]]])
        black = np.zeros((1, 1, 3))
        outcome = extract_outcome([red, black], "rec709_bt1886_zero_black_v1")
        self.assertAlmostEqual(outcome.mean_y, 0.026575)
        self.assertAlmostEqual(outcome.mean_red_minus_blue, 0.28061551207734325)
        self.assertEqual(outcome.median_y, 0)
        self.assertAlmostEqual(outcome.p95_y, 0.05315)
        self.assertEqual(outcome.mean_saturation, 0.5)
        with self.assertRaises(WorkerError):
            extract_outcome([red, np.zeros((1, 2, 3))])

    def test_exact_feature_order_and_scaling(self):
        source = SourceContext.from_descriptor({
            "mean_y": 0.25, "p05_y": 0.125, "p95_y": 0.625, "encoded_channel_means": [0.25, 0.5, 0.75],
        })
        outcome = OutcomeStatistics(0.5, 0.125, 0.375, 0.875, 0.5, 0.25, -0.5, 0.125)
        self.assertEqual(features(source, outcome), (
            0.5, 0.125, 0.375, 0.875, 0.5, 0.25, -0.5, 0.125,
            0.125, 0.03125, 0.09375, 0.21875, 0.125, 0.0625, -0.125, 0.03125,
            0.25, 0.0625, 0.1875, 0.4375, 0.25, 0.125, -0.25, 0.0625,
            -0.25, -0.0625, -0.1875, -0.4375, -0.25, -0.125, 0.25, -0.0625,
        ))


THEME = uid(1)
VERSION = uid(2)
SOURCE = uid(10)
FIRST_GRADE = uid(20)
SECOND_GRADE = uid(21)
INTERVAL = (Fraction(0), Fraction(1))


def candidate(saturation):
    return GradeEvidence(
        theme_id=THEME, source_asset_id=SOURCE, source_sha256="a" * 64, clip_instance_id=uid(11),
        clip_mapping_version_id=uid(12), source_range=INTERVAL, input_profile_id="srgb_display_v1",
        output_profile_id="srgb_display_v1", renderer_semantics="tg-color-1",
        technical_fingerprint="b" * 64, local_layers_digest="c" * 64, masks_digest="d" * 64,
        locks_digest="e" * 64, proxy_geometry=(32, 32), sample_times=(Fraction(0),),
        quality_passed=True, blobs_available=True,
        outcome=OutcomeStatistics(0.5, 0.1, 0.5, 0.9, saturation, 0, 0, 0),
    )


def comparison(identifier=100, **changes):
    event = ComparisonEvidence(
        feedback_id=uid(identifier), theme_id=THEME, kind="pairwise_judgment", actor="user", explicit=True,
        scope="theme", clip_instance_id=uid(11), left_grade_id=FIRST_GRADE, right_grade_id=SECOND_GRADE,
        choice="left", comparison_domain="whole_frame", source_range=INTERVAL, technical_fingerprint="b" * 64,
    )
    return replace(event, **changes)


def evidence(events, *, grades=None, included=None, revoked=()):
    return freeze_evidence(
        theme_id=THEME, theme_version_id=VERSION,
        events=events,
        included_feedback_ids=[event.feedback_id for event in events] if included is None else included,
        revoked_feedback_ids=revoked,
        grades={FIRST_GRADE: candidate(0.25), SECOND_GRADE: candidate(0.75)} if grades is None else grades,
        source_contexts={SOURCE: SourceContext(0.5, 0.25, 0.75, 0)},
    )


class PreferenceEvidenceTests(unittest.TestCase):
    def test_targets_and_rejections_for_each_explicit_choice(self):
        for choice, expected in (("left", (1, 1)), ("right", (0, 1)), ("tie", (0.5, 0.5))):
            with self.subTest(choice=choice):
                result = evidence([comparison(choice=choice)])
                self.assertEqual(len(result.rows), 1)
                row = result.rows[0]
                self.assertEqual((row.target, row.weight), expected)
                self.assertEqual(row.difference[4], -0.5)
                self.assertEqual(result.exclusions, ())
        neither = evidence([comparison(choice="neither")])
        self.assertEqual(neither.rows, ())
        self.assertEqual([(item.feedback_id, item.grade_id) for item in neither.rejections],
                         [(uid(100), FIRST_GRADE), (uid(100), SECOND_GRADE)])
        self.assertEqual(neither.exclusions[0].reason, "NEITHER")

    def test_mismatches_have_explicit_exclusion_reasons(self):
        baseline = comparison()
        for changes, reason in (
            ({"kind": "candidate_selected"}, "NOT_PAIRWISE_JUDGMENT"),
            ({"kind": "grade_approved"}, "NOT_PAIRWISE_JUDGMENT"),
            ({"theme_id": uid(99)}, "THEME_MISMATCH"),
            ({"scope": "shot"}, "NON_THEME_SCOPE"),
            ({"actor": "planner"}, "NON_USER_ACTOR"),
            ({"explicit": False}, "NOT_EXPLICIT"),
            ({"comparison_domain": "region"}, "NON_WHOLE_FRAME"),
            ({"technical_fingerprint": "f" * 64}, "DIFFERENT_TECHNICAL_CORRECTION"),
            ({"source_range": (Fraction(0), Fraction(2))}, "DIFFERENT_SOURCE_RANGE"),
            ({"right_grade_id": uid(98)}, "MISSING_GRADE"),
        ):
            with self.subTest(changes=changes):
                result = evidence([replace(baseline, **changes)])
                self.assertEqual(result.rows, ())
                self.assertEqual(result.exclusions[0].reason, reason)

        for changes, reason in (
            ({"theme_id": uid(99)}, "THEME_MISMATCH"),
            ({"source_sha256": "f" * 64}, "DIFFERENT_SOURCE"),
            ({"clip_instance_id": uid(99)}, "DIFFERENT_CLIP_MAPPING"),
            ({"clip_mapping_version_id": uid(99)}, "DIFFERENT_CLIP_MAPPING"),
            ({"output_profile_id": "rec709_bt1886_zero_black_v1"}, "DIFFERENT_PROFILES"),
            ({"renderer_semantics": "other-renderer"}, "DIFFERENT_RENDERER"),
            ({"technical_fingerprint": "f" * 64}, "DIFFERENT_TECHNICAL_CORRECTION"),
            ({"local_layers_digest": "f" * 64}, "DIFFERENT_LOCAL_LAYERS"),
            ({"masks_digest": "f" * 64}, "DIFFERENT_MASKS"),
            ({"locks_digest": "f" * 64}, "DIFFERENT_LOCKS"),
            ({"proxy_geometry": (16, 16)}, "DIFFERENT_PROXY_GEOMETRY"),
            ({"sample_times": (Fraction(1, 2),)}, "DIFFERENT_SAMPLE_TIMES"),
            ({"quality_passed": False}, "FAILED_QUALITY_CHECK"),
            ({"blobs_available": False}, "MISSING_BLOB"),
        ):
            with self.subTest(changes=changes):
                grades = {FIRST_GRADE: candidate(0.25), SECOND_GRADE: replace(candidate(0.75), **changes)}
                result = evidence([baseline], grades=grades)
                self.assertEqual(result.rows, ())
                self.assertEqual(result.exclusions[0].reason, reason)

        omitted = evidence([baseline], included=[])
        self.assertEqual(omitted.exclusions[0].reason, "NOT_IN_THEME_VERSION")

    def test_retry_reversal_conflicting_judgments_and_version_scoped_revocation(self):
        first = comparison()
        retry = comparison(101)
        reversed_order = comparison(102, left_grade_id=SECOND_GRADE, right_grade_id=FIRST_GRADE, choice="right")
        duplicate = evidence([reversed_order, retry, first, first])
        self.assertEqual([row.feedback_id for row in duplicate.rows], [first.feedback_id])
        self.assertEqual([item.reason for item in duplicate.exclusions], ["DUPLICATE_JUDGMENT"] * 2)
        reverse_row = evidence([reversed_order]).rows[0]
        self.assertEqual(reverse_row.target, 0)
        self.assertEqual(reverse_row.difference[4], 0.5)

        conflicting = comparison(103, choice="right")
        conflicted_snapshot = evidence([conflicting, first])
        self.assertEqual(conflicted_snapshot.rows, ())
        self.assertEqual([item.reason for item in conflicted_snapshot.exclusions], ["CONFLICTING_JUDGMENT"] * 2)
        restored = evidence([conflicting, first], included=[first.feedback_id], revoked=[conflicting.feedback_id])
        self.assertEqual([row.feedback_id for row in restored.rows], [first.feedback_id])
        self.assertEqual(restored.exclusions[0].reason, "REVOKED_JUDGMENT")
        self.assertEqual(conflicted_snapshot.rows, ())


def direct_feature_fixture():
    """TG-F021 synthetic feature manifest, with no claim of observed user feedback."""
    rows = []
    for group in range(8):
        source = SourceContext((group + 1) / 10, 0.0, 0.5, 0.0)
        source_digest = sha256(f"fixture-source-{group}".encode()).hexdigest()
        for comparison_index in range(4):
            left = (comparison_index + 1) / 5
            right = (4 - comparison_index) / 5
            a = OutcomeStatistics(0.5, 0.1, 0.5, 0.9, left, 0, 0, 0)
            b = replace(a, mean_saturation=right)
            difference = tuple(x - y for x, y in zip(features(source, a), features(source, b)))
            rows.append(TrainingRow(uid(300 + group * 4 + comparison_index), uid(200 + group), source_digest,
                                    difference, float(left < right), 1))
    return FrozenEvidence(THEME, VERSION, tuple(rows), (), ())


class PreferenceFitTests(unittest.TestCase):
    def test_frozen_groups_and_solver_match_reference_coefficients(self):
        manifest = direct_feature_fixture()
        fit = fit_preference(manifest)
        self.assertEqual(fit.status, "converged")
        self.assertEqual(fit.split.train_groups, tuple(uid(200 + index) for index in (2, 1, 0, 3, 6, 7)))
        self.assertEqual(fit.split.validation_groups, (uid(205), uid(204)))
        self.assertEqual(fit.training_feedback_ids, tuple(row.feedback_id for row in manifest.rows
                                                         if row.source_asset_id not in (uid(204), uid(205))))
        self.assertEqual(fit.solver.iterations, 5)
        self.assertAlmostEqual(fit.solver.objective, 0.26853766313335664, delta=1e-12)
        expected = {4: -3.7707474785589707, 12: -1.4720506839012502, 20: -1.8853737392794852}
        self.assertEqual(len(fit.solver.weights), 32)
        for index, weight in enumerate(fit.solver.weights):
            self.assertTrue(math.isfinite(weight))
            self.assertAlmostEqual(weight, expected.get(index, 0), delta=1e-8)
        repeated = fit_preference(replace(manifest, rows=tuple(reversed(manifest.rows))), split=fit.split)
        self.assertEqual(repeated, fit)

        inverted_validation = tuple(
            replace(row, target=1 - row.target) if row.source_asset_id in (uid(204), uid(205)) else row
            for row in manifest.rows
        )
        self.assertEqual(fit_preference(replace(manifest, rows=inverted_validation)).solver, fit.solver)

    def test_insufficient_evidence_includes_counts_and_no_solving(self):
        manifest = direct_feature_fixture()
        short = fit_preference(replace(manifest, rows=manifest.rows[:8]))
        self.assertEqual(short.status, "insufficient_evidence")
        self.assertEqual(short.reason, "INSUFFICIENT_EVIDENCE")
        self.assertEqual(short.eligible_comparisons, 8)
        self.assertEqual(short.decisive_comparisons, 8)
        self.assertEqual(len(short.split.train_groups), 1)
        self.assertEqual(len(short.split.validation_groups), 1)
        self.assertIsNone(short.solver)

        validation_ties = replace(manifest, rows=tuple(
            replace(row, target=0.5, weight=0.5) if row.source_asset_id in (uid(204), uid(205)) else row
            for row in manifest.rows
        ))
        tied = fit_preference(validation_ties)
        self.assertEqual(tied.decisive_comparisons, 24)
        self.assertEqual(tied.status, "insufficient_evidence")
        self.assertIsNone(tied.solver)

    def test_split_rejects_overlapping_groups_and_duplicate_source_bytes(self):
        manifest = direct_feature_fixture()
        overlapping = SourceGroupSplit((uid(200), uid(201)), (uid(201), uid(205)))
        with self.assertRaises(WorkerError) as raised:
            fit_preference(manifest, split=overlapping)
        self.assertEqual(raised.exception.subcode, "SOURCE_GROUP_LEAKAGE")

        fitted_split = fit_preference(manifest).split
        swapped = SourceGroupSplit(fitted_split.validation_groups, fitted_split.train_groups)
        with self.assertRaises(WorkerError) as raised:
            fit_preference(manifest, split=swapped)
        self.assertEqual(raised.exception.subcode, "SPLIT_MANIFEST_MISMATCH")

        source_a_digest = manifest.rows[0].source_sha256
        alias = replace(manifest, rows=tuple(
            replace(row, source_sha256=source_a_digest) if row.source_asset_id == uid(204) else row
            for row in manifest.rows
        ))
        with self.assertRaises(WorkerError) as raised:
            fit_preference(alias)
        self.assertEqual(raised.exception.subcode, "SOURCE_GROUP_LEAKAGE")

    def test_budget_and_invalid_numbers_fail_closed(self):
        manifest = direct_feature_fixture()
        with self.assertRaises(WorkerError) as raised:
            fit_preference(replace(manifest, rows=(manifest.rows[0],) * 4097))
        self.assertEqual((raised.exception.code, raised.exception.subcode), ("E_RESOURCE_LIMIT", "TRAINING_BUDGET"))

        invalid = replace(manifest.rows[0], difference=(math.nan,) * 32)
        with self.assertRaises(WorkerError) as raised:
            fit_preference(replace(manifest, rows=(invalid,) + manifest.rows[1:]))
        self.assertEqual(raised.exception.subcode, "INVALID_TRAINING_ROW")
