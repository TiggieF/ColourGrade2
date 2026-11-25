from dataclasses import replace
import math
import unittest

from themegrade_worker.contracts import WorkerError
from themegrade_worker.preference_validation import (
    PROTECTED_FIXTURE_IDS, ProtectedFixtureReport, validate_preference,
)
from test_preference import direct_feature_fixture
from test_protocol import uid


class PreferenceValidationTests(unittest.TestCase):
    def test_only_held_out_comparisons_are_reported_and_ties_enter_log_loss(self):
        evidence = direct_feature_fixture()
        tie_id = uid(316)
        evidence = replace(evidence, rows=tuple(
            replace(row, target=0.5, weight=0.5, difference=(0.0,) * 32)
            if row.feedback_id == tie_id else row for row in evidence.rows
        ))
        evaluation = validate_preference(evidence)
        report = evaluation.report
        self.assertEqual(report.fit.split.validation_groups, (uid(205), uid(204)))
        self.assertEqual(report.candidate.comparison_count, 8)
        self.assertEqual(report.candidate.decisive_count, 7)
        self.assertEqual(report.candidate.tie_count, 1)
        self.assertEqual(report.candidate.decisive_accuracy, 1)
        self.assertAlmostEqual(report.constant.log_loss, math.log(2))
        self.assertEqual(report.constant.decisive_accuracy, 0.5)
        self.assertEqual(sum(bucket.count for bucket in report.candidate.calibration_bins), 8)
        self.assertEqual(sum(bucket.total_weight for bucket in report.candidate.calibration_bins), 7.5)
        self.assertEqual(sum(group.metrics.tie_count for group in report.per_source), 1)
        self.assertEqual(report.per_source[0].source_asset_id, uid(205))
        self.assertTrue(report.reproducible)
        self.assertFalse(report.activation_eligible)
        self.assertIn("SYNTHETIC_EVIDENCE", report.failures)
        self.assertEqual(evaluation, validate_preference(replace(evidence, rows=tuple(reversed(evidence.rows)))))

    def test_insufficient_evidence_retains_an_inactive_model_and_report(self):
        fixture = direct_feature_fixture()
        evidence = replace(fixture, rows=fixture.rows[:8])
        result = validate_preference(evidence)
        report = result.report
        self.assertEqual(report.result_status, "insufficient_evidence")
        self.assertFalse(report.activation_eligible)
        self.assertIsNone(result.model.weights)
        self.assertIsNone(report.candidate)
        self.assertEqual(report.fit.eligible_comparisons, 8)
        self.assertEqual(report.constant.comparison_count, 4)
        self.assertEqual(report.per_source[0].constant.comparison_count, 4)

    def test_protected_fixture_failures_block_activation_even_after_good_held_out_metrics(self):
        fixtures = ProtectedFixtureReport("a" * 64, tuple((name, True) for name in sorted(PROTECTED_FIXTURE_IDS)))
        fixture = direct_feature_fixture()
        good = validate_preference(fixture, protected_fixtures=fixtures)
        self.assertEqual(good.report.failures, ("SYNTHETIC_EVIDENCE",))
        failed_fixtures = replace(fixtures, outcomes=(("TG-F004", False),) + fixtures.outcomes[1:])
        regression = validate_preference(fixture, protected_fixtures=failed_fixtures)
        self.assertIn("PROTECTED_FIXTURE_REGRESSION", regression.report.failures)
        missing = validate_preference(fixture, protected_fixtures=replace(fixtures, outcomes=fixtures.outcomes[1:]))
        self.assertIn("PROTECTED_FIXTURES_MISSING", missing.report.failures)

    def test_incumbent_is_paired_on_identical_feedback_and_cannot_train_on_held_out_sources(self):
        fixture = direct_feature_fixture()
        fitted = validate_preference(fixture)
        incumbent = fitted.model
        unchanged = validate_preference(fixture, incumbent=incumbent)
        report = unchanged.report
        self.assertEqual(report.candidate, report.incumbent)
        self.assertEqual(report.per_source[0].metrics, report.per_source[0].incumbent)
        self.assertIn("INCUMBENT_LOG_LOSS_NOT_IMPROVED", report.failures)
        self.assertNotIn("INCUMBENT_ACCURACY_REGRESSION", report.failures)

        aliased_group = (uid(900), report.per_source[0].source_sha256)
        contaminated = replace(incumbent, training_sources=incumbent.training_sources + (aliased_group,))
        leakage = validate_preference(fixture, incumbent=contaminated).report
        self.assertIn("INCUMBENT_SOURCE_GROUP_LEAKAGE", leakage.failures)
        self.assertIsNone(leakage.incumbent)
        with self.assertRaises(WorkerError) as failure:
            validate_preference(fixture, incumbent=replace(incumbent, theme_id=uid(901)))
        self.assertEqual(failure.exception.subcode, "THEME_MISMATCH")

    def test_incumbent_higher_accuracy_blocks_a_candidate_with_lower_log_loss(self):
        fixture = direct_feature_fixture()
        fitted = validate_preference(fixture)
        # Seven left and right labels get 0.9 on the preferred option; one gets 0.49.
        # The incumbent ranks all of them correctly but assigns only 0.51 to each winner.
        rows = []
        for index, row in enumerate(fixture.rows):
            if row.feedback_id not in fitted.report.fit.validation_feedback_ids:
                rows.append(row)
                continue
            candidate_win_probability = 0.49 if index == 16 else 0.9
            sign = 1 if row.target == 1 else -1
            d = [0.0] * 32
            score = math.log(candidate_win_probability / (1 - candidate_win_probability))
            d[4] = sign * score / fitted.model.weights[4]
            d[0] = sign * math.log(0.51 / 0.49)
            rows.append(replace(row, difference=tuple(d)))
        previous = replace(fitted.model, weights=(1.0,) + (0.0,) * 31)
        report = validate_preference(replace(fixture, rows=tuple(rows)), incumbent=previous).report
        self.assertEqual(report.candidate.decisive_accuracy, 0.875)
        self.assertEqual(report.incumbent.decisive_accuracy, 1)
        self.assertLess(report.candidate.log_loss, report.incumbent.log_loss)
        self.assertIn("INCUMBENT_ACCURACY_REGRESSION", report.failures)
        self.assertNotIn("INCUMBENT_LOG_LOSS_NOT_IMPROVED", report.failures)

    def test_accuracy_and_log_loss_gate_boundaries(self):
        fixture = direct_feature_fixture()
        fitted = validate_preference(fixture)
        held_out = set(fitted.report.fit.validation_feedback_ids)
        for correct in (2, 3):
            validation_index = 0
            rows = []
            for row in fixture.rows:
                if row.feedback_id in held_out:
                    if validation_index >= 5:
                        row = replace(row, target=0.5, weight=0.5)
                    elif validation_index >= correct:
                        row = replace(row, target=1 - row.target)
                    validation_index += 1
                rows.append(row)
            report = validate_preference(replace(fixture, rows=tuple(rows))).report
            self.assertEqual(report.candidate.decisive_accuracy, correct / 5)
            self.assertEqual("VALIDATION_ACCURACY" in report.failures, correct == 2)

        for improvement in (0.019, 0.020):
            expected_loss = math.log(2) - improvement
            score = -math.log(math.expm1(expected_loss))
            rows = []
            for row in fixture.rows:
                if row.feedback_id in held_out:
                    sign = 1 if row.target == 1 else -1
                    difference = [0.0] * 32
                    difference[4] = sign * score / fitted.model.weights[4]
                    row = replace(row, difference=tuple(difference))
                rows.append(row)
            report = validate_preference(replace(fixture, rows=tuple(rows))).report
            self.assertAlmostEqual(report.constant.log_loss - report.candidate.log_loss, improvement, places=14)
            self.assertEqual("VALIDATION_LOG_LOSS" in report.failures, improvement < 0.02)


if __name__ == "__main__":
    unittest.main()
