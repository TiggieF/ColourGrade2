"""Paired, source-group-held-out validation for the optional preference ranker."""

from dataclasses import asdict, dataclass, replace
from hashlib import sha256
import json
import math

from .contracts import SCHEMA, digest, require, uid
from .preference import ALGORITHM, DIMENSION, SEED, FrozenEvidence, SourceGroupSplit, TrainingFit, _dot, _sigmoid, fit_preference

COEFFICIENT_TOLERANCE = 1e-8
MIN_LOG_LOSS_IMPROVEMENT = 0.02
MIN_DECISIVE_ACCURACY = 0.60

# Colour/recipe validity, immutable grades, stale guards, isolation and lock safety.
PROTECTED_FIXTURE_IDS = frozenset((
    "TG-F004", "TG-F005", "TG-F006", "TG-F012", "TG-F013", "TG-F014",
    "TG-F016", "TG-F023", "TG-F024", "TG-F025", "TG-F046",
))


@dataclass(frozen=True, slots=True)
class CalibrationBin:
    lower: float
    upper: float
    count: int
    total_weight: float
    mean_prediction: float | None
    observed_preference: float | None


@dataclass(frozen=True, slots=True)
class PairwiseMetrics:
    comparison_count: int
    decisive_count: int
    tie_count: int
    decisive_accuracy: float | None
    log_loss: float | None
    calibration_bins: tuple[CalibrationBin, ...]


@dataclass(frozen=True, slots=True)
class SourceMetrics:
    source_asset_id: str
    source_sha256: str
    metrics: PairwiseMetrics | None
    constant: PairwiseMetrics
    incumbent: PairwiseMetrics | None


@dataclass(frozen=True, slots=True)
class PreferenceModel:
    theme_id: str
    training_theme_version_id: str
    algorithm: str
    seed: int
    weights: tuple[float, ...] | None
    training_feedback_ids: tuple[str, ...]
    training_sources: tuple[tuple[str, str], ...]
    evidence_sha256: str

    def artifact_bytes(self) -> bytes:
        return _json_bytes(asdict(self))


@dataclass(frozen=True, slots=True)
class ProtectedFixtureReport:
    """Evidence from the trusted engineering harness for this implementation build."""

    evidence_sha256: str
    outcomes: tuple[tuple[str, bool], ...]


@dataclass(frozen=True, slots=True)
class ValidationReport:
    theme_id: str
    training_theme_version_id: str
    model_sha256: str
    evidence_sha256: str
    evidence_provenance: str
    result_status: str
    activation_eligible: bool
    failures: tuple[str, ...]
    fit: TrainingFit
    reproducible: bool
    max_coefficient_delta: float | None
    candidate: PairwiseMetrics | None
    constant: PairwiseMetrics | None
    incumbent: PairwiseMetrics | None
    incumbent_sha256: str | None
    per_source: tuple[SourceMetrics, ...]
    protected_fixtures: ProtectedFixtureReport | None

    def artifact_bytes(self) -> bytes:
        report = asdict(self)
        if report["fit"]["solver"] is not None:
            report["fit"]["solver"].pop("weights")
        return _json_bytes(report)


@dataclass(frozen=True, slots=True)
class PreferenceEvaluation:
    model: PreferenceModel
    report: ValidationReport


def _json_bytes(fields):
    return json.dumps({"schema_version": SCHEMA, **fields}, ensure_ascii=False, sort_keys=True,
                      allow_nan=False, separators=(",", ":")).encode("utf-8")


def _measure(rows, weights):
    buckets = [[] for _ in range(10)]
    losses = []
    decided = []
    for row in rows:
        score = 0.0 if weights is None else _dot(weights, row.difference)
        prediction = _sigmoid(score)
        losses.append(row.weight * (max(score, 0.0) + math.log1p(math.exp(-abs(score))) - row.target * score))
        buckets[min(9, int(prediction * 10))].append((prediction, row.target, row.weight))
        if row.target != 0.5:
            decided.append(0.5 if score == 0 else float((score > 0) == (row.target == 1.0)))

    calibration = []
    for index, bucket in enumerate(buckets):
        weight = math.fsum(weight for _, _, weight in bucket)
        calibration.append(CalibrationBin(
            index / 10, (index + 1) / 10, len(bucket), weight,
            math.fsum(prediction * q for prediction, _, q in bucket) / weight if weight else None,
            math.fsum(target * q for _, target, q in bucket) / weight if weight else None,
        ))
    return PairwiseMetrics(
        len(rows), len(decided), len(rows) - len(decided),
        math.fsum(decided) / len(decided) if decided else None,
        math.fsum(losses) / math.fsum(row.weight for row in rows) if rows else None,
        tuple(calibration),
    )


def _finite_weights(weights):
    # The reference objective starts at log(2); its 0.005 * ||w||² penalty bounds ||w|| below 12.
    return weights is not None and len(weights) == DIMENSION and all(
        type(weight) in (int, float) and -12 <= weight <= 12 for weight in weights
    )


def _protected_failure(fixtures):
    if fixtures is None:
        return "PROTECTED_FIXTURES_MISSING"
    digest(fixtures.evidence_sha256)
    outcomes = {}
    for name, passed in fixtures.outcomes:
        require(type(name) is str and name in PROTECTED_FIXTURE_IDS
                and type(passed) is bool and name not in outcomes, "Invalid protected fixture result.")
        outcomes[name] = passed
    if any(not passed for passed in outcomes.values()):
        return "PROTECTED_FIXTURE_REGRESSION"
    if outcomes.keys() != PROTECTED_FIXTURE_IDS:
        return "PROTECTED_FIXTURES_MISSING"
    return None


def validate_preference(
    evidence: FrozenEvidence, *, split: SourceGroupSplit | None = None,
    protected_fixtures: ProtectedFixtureReport | None = None, incumbent: PreferenceModel | None = None,
    check_cancel=None,
) -> PreferenceEvaluation:
    """Fit twice, evaluate both models on the same held-out rows, and record the gates."""
    require(evidence.provenance in {"explicit_feedback", "direct_feature_fixture"}, "Unknown evidence provenance.")
    if check_cancel is not None:
        check_cancel()
    fit = fit_preference(evidence, split=split, check_cancel=check_cancel)
    rows = tuple(sorted(evidence.rows, key=lambda row: row.feedback_id))
    manifest = replace(
        evidence, rows=rows,
        exclusions=tuple(sorted(evidence.exclusions, key=lambda row: (row.feedback_id, row.reason))),
        rejections=tuple(sorted(evidence.rejections, key=lambda row: (row.feedback_id, row.grade_id))),
    )
    evidence_sha256 = sha256(_json_bytes(asdict(manifest))).hexdigest()
    group_sources = {row.source_asset_id: row.source_sha256 for row in rows}
    training_sources = tuple((group, group_sources[group]) for group in fit.split.train_groups)
    validation_sources = tuple((group, group_sources[group]) for group in fit.split.validation_groups)
    held_out = frozenset(fit.validation_feedback_ids)
    validation = tuple(row for row in rows if row.feedback_id in held_out)

    failures = []
    if fit.status != "converged":
        failures.append(fit.reason)
    weights = None
    coefficient_delta = None
    reproducible = False
    if fit.status == "converged":
        if not _finite_weights(fit.solver.weights):
            failures.append("INVALID_COEFFICIENTS")
        else:
            weights = fit.solver.weights
            repeat = fit_preference(replace(evidence, rows=tuple(reversed(rows))),
                                    split=fit.split, check_cancel=check_cancel)
            if repeat.status == "converged" and _finite_weights(repeat.solver.weights):
                coefficient_delta = max(abs(a - b) for a, b in zip(weights, repeat.solver.weights))
                reproducible = coefficient_delta <= COEFFICIENT_TOLERANCE
            if not reproducible:
                failures.append("COEFFICIENTS_NOT_REPRODUCIBLE")

    incumbent_metrics = None
    incumbent_sha256 = None
    incumbent_weights = None
    if incumbent is not None:
        require(incumbent.theme_id == evidence.theme_id, "The incumbent belongs to another theme.",
                "E_OUT_OF_SCOPE", subcode="THEME_MISMATCH")
        require(incumbent.algorithm == ALGORITHM and incumbent.seed == SEED and _finite_weights(incumbent.weights),
                "Unsupported incumbent preference model.", "E_VERSION")
        uid(incumbent.training_theme_version_id)
        digest(incumbent.evidence_sha256)
        incumbent_sha256 = sha256(incumbent.artifact_bytes()).hexdigest()
        previous_groups = {uid(group) for group, _ in incumbent.training_sources}
        previous_digests = {digest(source_digest) for _, source_digest in incumbent.training_sources}
        previous_events = {uid(event_id) for event_id in incumbent.training_feedback_ids}
        if (previous_events & held_out
                or any(group in previous_groups or source_digest in previous_digests
                       for group, source_digest in validation_sources)):
            failures.append("INCUMBENT_SOURCE_GROUP_LEAKAGE")
        elif validation:
            incumbent_weights = incumbent.weights
            incumbent_metrics = _measure(validation, incumbent_weights)

    candidate = _measure(validation, weights) if weights is not None else None
    constant = _measure(validation, None) if validation else None
    if candidate is not None:
        if candidate.decisive_accuracy < MIN_DECISIVE_ACCURACY:
            failures.append("VALIDATION_ACCURACY")
        if candidate.log_loss > constant.log_loss - MIN_LOG_LOSS_IMPROVEMENT:
            failures.append("VALIDATION_LOG_LOSS")
        if incumbent_metrics is not None:
            if candidate.decisive_accuracy < incumbent_metrics.decisive_accuracy:
                failures.append("INCUMBENT_ACCURACY_REGRESSION")
            if candidate.log_loss >= incumbent_metrics.log_loss:
                failures.append("INCUMBENT_LOG_LOSS_NOT_IMPROVED")
    grouped = {group: [] for group, _ in validation_sources}
    for row in validation:
        grouped[row.source_asset_id].append(row)
    per_source = []
    for group, source_digest in validation_sources:
        group_rows = grouped[group]
        per_source.append(SourceMetrics(
            group, source_digest, _measure(group_rows, weights) if weights is not None else None,
            _measure(group_rows, None),
            _measure(group_rows, incumbent_weights) if incumbent_weights is not None else None,
        ))

    fixture_failure = _protected_failure(protected_fixtures)
    if fixture_failure is not None:
        failures.append(fixture_failure)
    if protected_fixtures is not None:
        protected_fixtures = replace(protected_fixtures, outcomes=tuple(sorted(protected_fixtures.outcomes)))
    if evidence.provenance != "explicit_feedback":
        failures.append("SYNTHETIC_EVIDENCE")

    eligible = not failures
    status = "validated" if eligible else ("insufficient_evidence" if fit.status == "insufficient_evidence" else "rejected")
    model = PreferenceModel(evidence.theme_id, evidence.theme_version_id, ALGORITHM, SEED, weights,
                            fit.training_feedback_ids, training_sources, evidence_sha256)
    report = ValidationReport(
        evidence.theme_id, evidence.theme_version_id, sha256(model.artifact_bytes()).hexdigest(),
        evidence_sha256, evidence.provenance, status, eligible, tuple(failures), fit, reproducible,
        coefficient_delta, candidate, constant, incumbent_metrics, incumbent_sha256, tuple(per_source), protected_fixtures,
    )
    return PreferenceEvaluation(model, report)
