"""Portable, offline preference-training inputs and fit for tg-pref-logistic-1."""

from collections import defaultdict
from dataclasses import dataclass
from fractions import Fraction
from hashlib import sha256
import math
import platform

import numpy as np

from .contracts import SRGB, WorkerError, digest, number, profile, require, uid
from .images import luminance, srgb_encode

ALGORITHM = "tg-pref-logistic-1"
DIMENSION = 32
MAX_COMPARISONS = 4096
SEED = 1729

SourceRange = tuple[Fraction, Fraction]


@dataclass(frozen=True, slots=True)
class SourceContext:
    mean_y: float
    p05_y: float
    p95_y: float
    mean_red_minus_blue: float

    @classmethod
    def from_descriptor(cls, descriptor):
        red, _, blue = descriptor["encoded_channel_means"]
        return cls(descriptor["mean_y"], descriptor["p05_y"], descriptor["p95_y"], red - blue)


@dataclass(frozen=True, slots=True)
class OutcomeStatistics:
    mean_y: float
    p05_y: float
    median_y: float
    p95_y: float
    mean_saturation: float
    mean_red_minus_blue: float
    mean_green_minus_red_blue: float
    clipped_fraction: float


def extract_outcome(rendered_samples, output_profile_id=SRGB):
    """Summarize equal-geometry, oriented, pre-final-clamp working-linear RGB frames."""
    profile(output_profile_id)
    frame_shape = None
    luma_samples = []
    saturations = []
    red_blue_differences = []
    green_differences = []
    clipped_pixels = 0
    for sample in rendered_samples:
        rgb = np.asarray(sample, dtype=np.float64)
        require(rgb.ndim == 3 and rgb.shape[2] == 3 and rgb.size > 0,
                "Rendered sample must be nonempty working-linear RGB.")
        require(frame_shape is None or frame_shape == rgb.shape,
                "Rendered samples must have matching geometry.")
        require(bool(np.isfinite(rgb).all()), "Rendered samples must be finite.", "E_UNSUPPORTED_MEDIA")
        frame_shape = rgb.shape
        rgb = rgb.reshape(-1, 3)
        clipped_pixels += int(((rgb < 0) | (rgb > 1)).any(axis=1).sum())
        rgb = np.clip(rgb, 0, 1)
        luma_samples.append(luminance(rgb))
        encoded = srgb_encode(rgb) if output_profile_id == SRGB else np.power(rgb, 1 / 2.4)
        red, green, blue = encoded.T
        high = encoded.max(axis=1)
        chroma = high - encoded.min(axis=1)
        saturation = np.divide(chroma, high, out=np.zeros_like(chroma), where=high > 0)
        saturations.append(float(saturation.mean()))
        red_blue_differences.append(float((red - blue).mean()))
        green_differences.append(float((green - (red + blue) / 2).mean()))

    require(bool(luma_samples), "At least one rendered sample is required.")
    y = np.concatenate(luma_samples)
    ranks = [math.ceil(q * y.size) - 1 for q in (0.05, 0.5, 0.95)]
    p05, median, p95 = np.partition(y, ranks)[ranks]
    return OutcomeStatistics(
        float(y.mean()), float(p05), float(median), float(p95),
        math.fsum(saturations) / len(saturations),
        math.fsum(red_blue_differences) / len(red_blue_differences),
        math.fsum(green_differences) / len(green_differences),
        clipped_pixels / y.size,
    )


def features(source: SourceContext, outcome: OutcomeStatistics) -> tuple[float, ...]:
    """Return the fixed context-major outer product in spec 07 §6."""
    context = (
        1.0,
        number(source.mean_y, 0, 1),
        number(source.p95_y, 0, 1) - number(source.p05_y, 0, 1),
        number(source.mean_red_minus_blue, -1, 1),
    )
    require(context[2] >= 0, "Source luminance quantiles must be ordered.")
    statistics = (
        number(outcome.mean_y, 0, 1),
        number(outcome.p05_y, 0, 1),
        number(outcome.median_y, 0, 1),
        number(outcome.p95_y, 0, 1),
        number(outcome.mean_saturation, 0, 1),
        number(outcome.mean_red_minus_blue, -1, 1),
        number(outcome.mean_green_minus_red_blue, -1, 1),
        number(outcome.clipped_fraction, 0, 1),
    )
    require(statistics[1] <= statistics[2] <= statistics[3], "Outcome luminance quantiles must be ordered.")
    return tuple(scale * value for scale in context for value in statistics)


@dataclass(frozen=True, slots=True)
class ComparisonEvidence:
    feedback_id: str
    theme_id: str
    kind: str
    actor: str
    explicit: bool
    scope: str
    clip_instance_id: str | None
    left_grade_id: str | None
    right_grade_id: str | None
    choice: str | None
    comparison_domain: str | None
    source_range: SourceRange | None
    technical_fingerprint: str | None


@dataclass(frozen=True, slots=True)
class GradeEvidence:
    theme_id: str
    source_asset_id: str
    source_sha256: str
    clip_instance_id: str
    clip_mapping_version_id: str
    source_range: SourceRange
    input_profile_id: str
    output_profile_id: str
    renderer_semantics: str
    technical_fingerprint: str
    local_layers_digest: str
    masks_digest: str
    locks_digest: str
    proxy_geometry: tuple[int, int]
    sample_times: tuple[Fraction, ...]
    quality_passed: bool
    blobs_available: bool
    outcome: OutcomeStatistics | None


@dataclass(frozen=True, slots=True)
class TrainingRow:
    feedback_id: str
    source_asset_id: str
    source_sha256: str
    difference: tuple[float, ...]
    target: float
    weight: float


@dataclass(frozen=True, slots=True)
class Exclusion:
    feedback_id: str
    reason: str


@dataclass(frozen=True, slots=True)
class Rejection:
    feedback_id: str
    grade_id: str


@dataclass(frozen=True, slots=True)
class FrozenEvidence:
    theme_id: str
    theme_version_id: str
    rows: tuple[TrainingRow, ...]
    exclusions: tuple[Exclusion, ...]
    rejections: tuple[Rejection, ...]
    provenance: str = "direct_feature_fixture"


_TARGETS = {"left": (1.0, 1.0), "right": (0.0, 1.0), "tie": (0.5, 0.5)}


def _event_reason(event, theme_id, included, revoked):
    if event.theme_id != theme_id:
        return "THEME_MISMATCH"
    if event.feedback_id in revoked:
        return "REVOKED_JUDGMENT"
    if event.feedback_id not in included:
        return "NOT_IN_THEME_VERSION"
    if event.kind != "pairwise_judgment":
        return "NOT_PAIRWISE_JUDGMENT"
    if event.actor != "user":
        return "NON_USER_ACTOR"
    if event.explicit is not True:
        return "NOT_EXPLICIT"
    if event.scope != "theme":
        return "NON_THEME_SCOPE"
    if event.comparison_domain != "whole_frame":
        return "NON_WHOLE_FRAME"
    if event.choice not in _TARGETS and event.choice != "neither":
        return "INVALID_CHOICE"
    if event.left_grade_id == event.right_grade_id and event.left_grade_id is not None:
        return "SAME_GRADE"
    return None


def _grade_reason(event, left, right):
    if left is None or right is None:
        return "MISSING_GRADE"
    if left.theme_id != event.theme_id or right.theme_id != event.theme_id:
        return "THEME_MISMATCH"
    if left.source_asset_id != right.source_asset_id or left.source_sha256 != right.source_sha256:
        return "DIFFERENT_SOURCE"
    if (left.clip_instance_id != event.clip_instance_id or right.clip_instance_id != event.clip_instance_id
            or left.clip_mapping_version_id != right.clip_mapping_version_id):
        return "DIFFERENT_CLIP_MAPPING"
    if left.source_range != event.source_range or right.source_range != event.source_range:
        return "DIFFERENT_SOURCE_RANGE"
    if (left.input_profile_id != right.input_profile_id or left.output_profile_id != right.output_profile_id):
        return "DIFFERENT_PROFILES"
    if left.renderer_semantics != right.renderer_semantics:
        return "DIFFERENT_RENDERER"
    if (left.technical_fingerprint != event.technical_fingerprint
            or right.technical_fingerprint != event.technical_fingerprint):
        return "DIFFERENT_TECHNICAL_CORRECTION"
    if left.local_layers_digest != right.local_layers_digest:
        return "DIFFERENT_LOCAL_LAYERS"
    if left.masks_digest != right.masks_digest:
        return "DIFFERENT_MASKS"
    if left.locks_digest != right.locks_digest:
        return "DIFFERENT_LOCKS"
    if left.proxy_geometry != right.proxy_geometry:
        return "DIFFERENT_PROXY_GEOMETRY"
    if left.sample_times != right.sample_times:
        return "DIFFERENT_SAMPLE_TIMES"
    if left.quality_passed is not True or right.quality_passed is not True:
        return "FAILED_QUALITY_CHECK"
    if left.blobs_available is not True or right.blobs_available is not True:
        return "MISSING_BLOB"
    return None


def _normalized_choice(event):
    if event.choice == "left":
        return event.left_grade_id
    if event.choice == "right":
        return event.right_grade_id
    return event.choice


def _enforce_training_budget(count):
    require(count <= MAX_COMPARISONS, "Eligible comparisons exceed the training budget.",
            "E_RESOURCE_LIMIT", subcode="TRAINING_BUDGET")


def freeze_evidence(
    *, theme_id, theme_version_id, events, included_feedback_ids, revoked_feedback_ids, grades, source_contexts,
) -> FrozenEvidence:
    """Resolve one immutable ThemeVersion's membership before scoring any comparison."""
    uid(theme_id)
    uid(theme_version_id)
    included = frozenset(included_feedback_ids)
    revoked = frozenset(revoked_feedback_ids)
    by_id = {}
    for event in events:
        event_id = uid(event.feedback_id)
        require(by_id.setdefault(event_id, event) == event,
                "An immutable feedback ID resolved to different events.", "E_CONFLICT", subcode="CONFLICTING_EVENT_ID")

    exclusions = {event_id: "MISSING_FEEDBACK" for event_id in included - by_id.keys()}
    pairs = defaultdict(list)
    for event_id in sorted(by_id):
        event = by_id[event_id]
        reason = _event_reason(event, theme_id, included, revoked)
        if reason is None:
            reason = _grade_reason(event, grades.get(event.left_grade_id), grades.get(event.right_grade_id))
        if reason is not None:
            exclusions[event_id] = reason
            continue
        pairs[tuple(sorted((event.left_grade_id, event.right_grade_id)))].append(event)

    rows = []
    rejections = []
    for pair, judgments in pairs.items():
        if len({_normalized_choice(event) for event in judgments}) > 1:
            for event in judgments:
                exclusions[event.feedback_id] = "CONFLICTING_JUDGMENT"
            continue

        first, *retries = judgments
        for event in retries:
            exclusions[event.feedback_id] = "DUPLICATE_JUDGMENT"
        if first.choice == "neither":
            exclusions[first.feedback_id] = "NEITHER"
            rejections.extend(Rejection(first.feedback_id, grade_id) for grade_id in pair)
            continue

        left = grades[first.left_grade_id]
        right = grades[first.right_grade_id]
        source = source_contexts.get(left.source_asset_id)
        if source is None or left.outcome is None or right.outcome is None:
            exclusions[first.feedback_id] = "MISSING_FEATURES"
            continue
        _enforce_training_budget(len(rows) + 1)
        target, weight = _TARGETS[first.choice]
        difference = tuple(a - b for a, b in zip(features(source, left.outcome), features(source, right.outcome)))
        rows.append(TrainingRow(first.feedback_id, left.source_asset_id, left.source_sha256,
                                difference, target, weight))

    return FrozenEvidence(
        theme_id, theme_version_id,
        tuple(sorted(rows, key=lambda row: row.feedback_id)),
        tuple(Exclusion(event_id, exclusions[event_id]) for event_id in sorted(exclusions)),
        tuple(rejections),
        "explicit_feedback",
    )


@dataclass(frozen=True, slots=True)
class SourceGroupSplit:
    train_groups: tuple[str, ...]
    validation_groups: tuple[str, ...]


@dataclass(frozen=True, slots=True)
class SolverResult:
    weights: tuple[float, ...]
    iterations: int
    objective: float
    converged: bool


@dataclass(frozen=True, slots=True)
class TrainingFit:
    status: str
    reason: str | None
    split: SourceGroupSplit
    training_feedback_ids: tuple[str, ...]
    validation_feedback_ids: tuple[str, ...]
    eligible_comparisons: int
    decisive_comparisons: int
    solver: SolverResult | None
    algorithm: str
    seed: int
    python_version: str
    numpy_version: str


def _freeze_split(theme_id, group_sources, declared):
    if declared is not None:
        require(not (set(declared.train_groups) & set(declared.validation_groups)),
                "A source group occurs in both partitions.", "E_CONFLICT", subcode="SOURCE_GROUP_LEAKAGE")

    groups = sorted(
        group_sources,
        key=lambda group: (sha256(f"{theme_id}:{group}:{SEED}".encode("utf-8")).digest(), group),
    )
    train_end = len(groups) - (len(groups) + 3) // 4
    expected = SourceGroupSplit(tuple(groups[:train_end]), tuple(groups[train_end:]))
    require(declared is None or declared == expected,
            "The declared split does not match the frozen grouping.",
            "E_CONFLICT", subcode="SPLIT_MANIFEST_MISMATCH")

    training_sources = {group_sources[group] for group in expected.train_groups}
    validation_sources = {group_sources[group] for group in expected.validation_groups}
    require(not (training_sources & validation_sources),
            "Identical source bytes occur in both partitions.", "E_CONFLICT", subcode="SOURCE_GROUP_LEAKAGE")
    return expected


def fit_preference(evidence: FrozenEvidence, *, split: SourceGroupSplit | None = None, check_cancel=None) -> TrainingFit:
    """Fit the reference model using only the training partition of frozen evidence."""
    uid(evidence.theme_id)
    uid(evidence.theme_version_id)
    _enforce_training_budget(len(evidence.rows))

    rows = sorted(evidence.rows, key=lambda row: row.feedback_id)
    event_ids = set()
    group_sources = {}
    for row in rows:
        event_id = uid(row.feedback_id)
        require(event_id not in event_ids, "An eligible feedback ID occurs more than once.",
                "E_CONFLICT", subcode="DUPLICATE_TRAINING_EVENT")
        event_ids.add(event_id)
        group = uid(row.source_asset_id)
        source_sha256 = digest(row.source_sha256)
        require(group_sources.setdefault(group, source_sha256) == source_sha256,
                "A source group resolved to multiple digests.", "E_CONFLICT", subcode="INCONSISTENT_SOURCE_IDENTITY")
        require(
            len(row.difference) == DIMENSION
            and type(row.target) in (int, float) and row.target in (0.0, 0.5, 1.0)
            and type(row.weight) in (int, float) and 0 < row.weight <= 1
            and all(type(value) in (int, float) and -2 <= value <= 2 for value in row.difference),
            "Invalid training target, weight or bounded feature difference.",
            subcode="INVALID_TRAINING_ROW",
        )

    split = _freeze_split(evidence.theme_id, group_sources, split)
    validation_groups = set(split.validation_groups)
    training = []
    validation = []
    for row in rows:
        (validation if row.source_asset_id in validation_groups else training).append(row)

    decisive = sum(row.target != 0.5 for row in rows)
    solver = None
    reason = None
    if (len(split.train_groups) < 6 or len(split.validation_groups) < 2 or decisive < 24
            or not any(row.target != 0.5 for row in validation)):
        status = "insufficient_evidence"
        reason = "INSUFFICIENT_EVIDENCE"
    else:
        try:
            solver = _solve([(row.difference, row.target, row.weight) for row in training], check_cancel)
        except WorkerError:
            raise
        except (ArithmeticError, ValueError) as error:
            reason = str(error)
        if solver is not None and solver.converged:
            status = "converged"
        else:
            status = "numerical_failure"
            reason = reason or "MAX_ITERATIONS"

    return TrainingFit(
        status, reason, split,
        tuple(row.feedback_id for row in training),
        tuple(row.feedback_id for row in validation),
        len(rows), decisive, solver, ALGORITHM, SEED,
        platform.python_version(), np.__version__,
    )


# Reference solver from spec 07 §6. Use scalar float64 reductions in feedback-ID order.
def _sigmoid(score):
    if score >= 0:
        return 1.0 / (1.0 + math.exp(-score))
    exp_score = math.exp(score)
    return exp_score / (1.0 + exp_score)


def _dot(a, b):
    return math.fsum(x * y for x, y in zip(a, b))


def _cholesky_solve(hessian, rhs):
    size = len(rhs)
    lower = [[0.0] * size for _ in range(size)]
    for i in range(size):
        for j in range(i + 1):
            value = hessian[i][j] - math.fsum(lower[i][k] * lower[j][k] for k in range(j))
            if i == j:
                if not math.isfinite(value) or value <= 0:
                    raise ValueError("NON_POSITIVE_HESSIAN")
                lower[i][j] = math.sqrt(value)
            else:
                lower[i][j] = value / lower[j][j]

    forward = [0.0] * size
    for i in range(size):
        forward[i] = (rhs[i] - math.fsum(lower[i][k] * forward[k] for k in range(i))) / lower[i][i]
    out = [0.0] * size
    for i in range(size - 1, -1, -1):
        out[i] = (forward[i] - math.fsum(lower[k][i] * out[k] for k in range(i + 1, size))) / lower[i][i]
    return out


def _solve(rows, check_cancel=None):
    total = math.fsum(weight for _, _, weight in rows)
    regularization = 0.01

    def objective(weights):
        losses = []
        for difference, target, weight in rows:
            score = _dot(weights, difference)
            loss = max(score, 0.0) + math.log1p(math.exp(-abs(score))) - target * score
            losses.append(weight * loss)
        return math.fsum(losses) / total + regularization * _dot(weights, weights) / 2

    weights = [0.0] * DIMENSION
    for iteration in range(101):
        if check_cancel is not None:
            check_cancel()
        probabilities = [_sigmoid(_dot(weights, difference)) for difference, _, _ in rows]
        gradient = [
            math.fsum(weight * (probability - target) * difference[j]
                      for (difference, target, weight), probability in zip(rows, probabilities)) / total
            + regularization * weights[j]
            for j in range(DIMENSION)
        ]
        if max(abs(value) for value in gradient) <= 1e-8:
            return SolverResult(tuple(weights), iteration, objective(weights), True)
        if iteration == 100:
            break
        hessian = [[
            math.fsum(weight * probability * (1 - probability) * difference[j] * difference[k]
                      for (difference, _, weight), probability in zip(rows, probabilities)) / total
            + (regularization if j == k else 0.0)
            for k in range(DIMENSION)] for j in range(DIMENSION)]
        direction = _cholesky_solve(hessian, [-value for value in gradient])
        derivative = _dot(gradient, direction)
        if derivative >= 0:
            raise ValueError("NON_DESCENT_DIRECTION")
        current = objective(weights)
        step = 1.0
        for _ in range(50):
            candidate = [value + step * delta for value, delta in zip(weights, direction)]
            candidate_objective = objective(candidate)
            if math.isfinite(candidate_objective) and candidate_objective <= current + 1e-4 * step * derivative:
                weights = candidate
                break
            step *= 0.5
        else:
            raise ValueError("LINE_SEARCH_FAILED")
    return SolverResult(tuple(weights), 100, objective(weights), False)
