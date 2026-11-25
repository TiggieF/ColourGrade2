# ThemeGrade — Theme Memory, Retrieval and Preference Learning

Version: 1.0.0-spec. Normative except sections labelled research. Read 02_SCOPE_AND_DECISIONS.md first. This document owns feedback interpretation, retrieval eligibility and preference-model activation. It does not claim that the application or model has already been implemented or evaluated.

## 1. Product behaviour and learning boundaries

A theme is an explicit collection of aesthetic intentions, accepted examples and scoped corrections. It is not a mutable global personality. A project pins one ThemeVersion. Changing the default version of a theme MUST NOT modify an accepted clip or an existing project's pin. Every new grade records the theme version that informed it, even if the user subsequently switches themes.

There are three separate promises:

1. Replay an existing GradeVersion with its original recipe, masks, colour profiles and engine semantics.
2. Adapt approved examples to a new source while preserving their theme's intent.
3. Improve proposal ranking after observing additional explicit preferences.

Only the first is a reproducibility contract. The second and third require perceptual evaluation. An accepted sunset does not determine the correct exposure for a night scene. One reference is an anchor, not evidence that every aesthetic variable has been identified.

All retrieval MUST filter by theme_id before similarity computation, including approximate indexes, caches, model training and comparison generation. A global nearest-neighbour search followed by removing other themes is forbidden because its intermediate results and statistics would violate the isolation contract. Shared pretrained feature extractors MAY be used, but the user's exemplars, preference observations and learned ranker remain theme-scoped.

## 2. Evidence types and commands

RecordFeedback appends an immutable event. The exact kind values are:

| Kind | Meaning | Persistent learning eligibility |
|---|---|---|
| user_utterance | The user's actual instruction, with its explicit scope. | Retain as context; no inferred preference becomes an active rule without a theme-scoped confirmation. |
| candidate_selected | User displayed or chose a candidate to continue editing. | Never approval, never a positive training label by itself. |
| candidate_rejected | User explicitly rejected a candidate. | Negative context only when theme-scoped; not a pairwise ordering without a comparator. |
| pairwise_judgment | User compared two candidates on the same source. | Eligible only under the conditions below. |
| grade_approved | User explicitly accepted a specific immutable grade. | Theme example only when scope is theme; shot/project approval is not theme learning. |
| theme_rule_confirmed | User explicitly confirmed a structured persistent rule. | Eligible for the next version of that theme. |
| feedback_revoked | User revoked an earlier feedback event. | Excludes the target in subsequent theme versions; never rewrites old versions. |

actor is user, planner or system. Only actor=user and explicit=true may supply persistent preference evidence. Saving, exporting, inactivity, continued playback and a model saying “the user probably liked this” do not count as approval.

ApproveGradeVersion is the convenience command which appends grade_approved and updates the occurrence's accepted-grade pointer atomically. Its ordinary default scope is shot. A “Remember for this theme” action explicitly uses scope=theme, creates an approved example in the same transaction; CreateThemeDraft subsequently selects that evidence into a new immutable ThemeVersion. The UI MUST display the chosen scope. A natural-language instruction explicitly saying “for this theme” can request the equivalent operation; ambiguous wording stays at the narrower current scope.

The four scope values are exactly region, shot, project and theme. No synonym such as global is accepted on the wire.

| Scope | Required target fields | Effect |
|---|---|---|
| region | project_id, clip_instance_id, region_id, source_range | Applies to the specified mask/region and range only. |
| shot | project_id, clip_instance_id, shot_id, source_range | Applies to this shot occurrence; another use of the same source remains independent. |
| project | project_id | Applies within this project and pinned theme version. |
| theme | theme_id, theme_version_id | Eligible for an explicitly versioned update to this theme. |

A region-scoped correction is not promoted because it recurs. The application MAY offer a concise promotion suggestion, but MUST preserve the user's original event and record a separate theme_rule_confirmed event if accepted.

## 3. Feedback payload and provenance

FeedbackEvent common fields are defined in 09. Each event includes source references, exact source presentation range, candidate IDs where applicable, the context ID used to create the candidates, and the user's text without an invented explanation.

A valid pairwise payload is:

~~~json
{
  "schema_version": "1.0.0",
  "kind": "pairwise_judgment",
  "left_grade_version_id": "0195ca00-0000-7000-8000-000000000101",
  "right_grade_version_id": "0195ca00-0000-7000-8000-000000000102",
  "choice": "left",
  "reason_text": "The right version makes the skin too yellow.",
  "comparison_domain": "whole_frame",
  "source_range": {
    "start": {"ticks": "0", "timescale": 24},
    "end": {"ticks": "120", "timescale": 24}
  },
  "technical_fingerprint": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "presentation_order_seed": 1729
}
~~~

choice is left, right, tie or neither. A tie means no preference between the shown alternatives; it does not imply either is acceptable. Neither rejects both without creating an arbitrary ranking. Presentation order is randomized reproducibly when generating a comparison, then stored. Training labels are resolved against immutable left/right grade IDs, never screen position after reordering.

An approved example retains original source identity, grade version, representative-frame digests, source descriptor digest, recipe digest, optional masks, feedback event ID, and the full theme-version provenance. Keeping only the finished image would confound scene content with the edit.

Every canonical parameter path has a purpose tag: technical_correction or aesthetic. Default exposure and balance paths are technical_correction; contrast, curve, split_tone and saturation paths are aesthetic. The user may change a purpose explicitly. The technical_fingerprint hashes the input profile, source mapping and sorted canonical path/value pairs tagged technical_correction. It permits training to hold correction constant while comparing creative alternatives. Purpose tags are provenance, not extra rendering operations.

## 4. Structured rules and conflicting instructions

A confirmed rule has rule_id, source_feedback_id, target, preference, applicability, precedence and nullable copied_from. copied_from, when present, contains source theme_id, theme_version_id, rule_id and feedback_event_id and is permitted only for an explicit rules_only DuplicateTheme operation. V1 target is one of palette, contrast, saturation, exposure, skin_appearance, highlight_detail or specific_parameter. preference is a plain-language statement plus optional validated parameter constraint. specific_parameter requires a path from 08's allowlist, an operator of equal, minimum or maximum, and a finite numeric value within 05's domain.

Applicability is an explicit conjunction of source conditions: media_kind still/video; shot_luminance dark/mid/bright; optional source_profile_id; optional user-tag strings. Automatic skin labels are not required in P1. User tags are case-sensitive NFC strings, at most 64 bytes each, maximum 16 per condition set.

Precedence is: appearance lock; current explicit region/shot instruction; current explicit project instruction; confirmed applicable theme rule; approved reference suggestion; model inference. A temporary correction can override a stylistic rule for one shot without modifying the rule. Hard numerical contradictions produce E_CONFLICT with subcode RULE_CONTRADICTION and the conflicting rule IDs. Do not silently average “saturation at most 0.8” and “saturation at least 1.3.”

Rules inferred from a conversation are saved as proposals with inferred=true in the context log. They cannot appear among active confirmed rules until backed by theme_rule_confirmed. There is no automatic “latest message wins” policy for durable theme rules. Replacing a rule requires a new version which references the earlier rule as superseded and preserves both feedback events.

## 5. Deterministic P1 retrieval baseline

P1 does not depend on embeddings, downloaded research weights or a network model. The feature extractor is named tg-source-descriptor-1. Its input is an orientation-normalized representative source frame converted through the declared input profile into linear Rec.709 D65 by 05. Clip components to [0,1] for descriptor computation only; retain the unclipped source for rendering.

Area-average in linear light to a maximum long edge of 256 pixels, preserving aspect ratio; round the shorter dimension to the nearest positive integer, ties upward. Rectangular area integration uses source pixel boxes and float64 accumulation. Encode the resulting RGB with srgb_display_v1 only for HSV/chroma statistics. No borders or letterboxing participate.

Compute:

- Linear luminance Y = 0.2126R + 0.7152G + 0.0722B.
- Y mean, median, p05 and p95, using sorted nearest-rank quantiles: index max(0, ceil(p*N)-1).
- Sixteen-bin normalized Y histogram; bin=min(15,floor(16Y)).
- Encoded channel means R, G, B; mean HSV saturation, with saturation=0 when max RGB=0.
- Twelve-bin hue histogram weighted by encoded chroma=max(R,G,B)-min(R,G,B). If total chroma is zero, all twelve values are zero.
- Fraction of pixels with any pre-clipped linear component below 0 or above 1.
- source_mean_luminance_class: dark if meanY<0.1, bright if meanY>0.55, otherwise mid.

A descriptor stores extractor_version, source_asset_id, representative sample times, profile and proxy hash. For video, use the median of each scalar/histogram coordinate over the selected shot frames and renormalize each nonzero histogram.

Eligible exemplars are members of the exact requested ThemeVersion, explicitly approved for that theme, not revoked by that version, available locally, with matching descriptor version. If none exist, return an empty list and use manual reference selection or the neutral baseline; do not search another theme.

Distance between candidate source x and exemplar e is:

D = 0.35 * L1(Yhist_x,Yhist_e)/2
  + 0.20 * abs(meanY_x-meanY_e)
  + 0.15 * abs((p95-p05)_x-(p95-p05)_e)
  + 0.15 * L1(huehist_x,huehist_e)/2
  + 0.10 * abs(meanSat_x-meanSat_e)
  + 0.05 * abs(clippedFraction_x-clippedFraction_e).

A grayscale hue histogram versus a normalized coloured histogram contributes at most 0.5 before its weight; this is intentional. Sort by ascending D, then approved-example UUID lexical order. Return at most three examples. Example combination uses weights proportional to exp(-D/0.1); weights sum to one. These weights guide initial candidate recipes, not direct pixel averaging and not automatic blending of incompatible masks. An explicit user-selected approved outcome takes first priority; the other examples remain optional comparison suggestions.

This is a deterministic engineering baseline, not a claim that the descriptor captures aesthetic similarity. P3 evaluation must compare it against approved manual retrieval before replacing it.

### Selected references and adapting a saved outcome

A user may attach a new reference independently of theme approval. Its original asset and selected frame are retained through ReferenceSelectionVersion in 09; no grade_approved, ApprovedExample or training label is created. The context uses the explicit selection even when the theme has no examples. A saved approved outcome remains a same-theme member and can be selected directly. Replay uses its original immutable recipe; adaptation fits or proposes changes against the new source/base.

Both paths expose the ReferenceFitOptionsV1 facet choices defined in 05/08. The deterministic fitter permits balance warmth/tint for palette, exposure ev for exposure, contrast amount for contrast, curve y[1] for shadow depth, curve y[3] for highlight softness, and saturation amount for saturation. Unselected parameters, curve endpoints/midpoint, split tones and the existing LUT stay frozen. Strength interpolates permitted parameters from the resolved base, with zero giving exact base. This preserves parameter choices, not independent perceptual attributes. Automated skin-treatment matching remains E_OUT_OF_SCOPE until a paired-mask adapter is separately validated; a manually reviewed local correction or appearance lock is available through P3.

Reference selection/options are active project intent, so changes create a new immutable selection and increment semantic project_revision. Attaching a manual reference never expands similarity retrieval to another theme. A user can explicitly import media they possess; this adds that selected media only, without importing any foreign theme's hidden examples, rules or feedback. Selecting or fitting a reference does not teach the theme unless the user subsequently supplies eligible explicit theme-scoped evidence.

## 6. Optional P3 contextual preference ranker

The ranker is tg-pref-logistic-1, a small theme-specific float64 linear model. It never fine-tunes the VLM.

Training eligibility is deliberately strict:

1. User-generated, explicit, theme-scoped pairwise judgment included in the candidate ThemeVersion.
2. Both immutable grades belong to the same theme, source hash, clip mapping, source time range, input/output profiles and renderer semantics.
3. Equal technical_fingerprint, equal local-layer/mask and lock digests; only creative global adjustments may differ.
4. comparison_domain=whole_frame; region-only examples remain structured memory until a separately validated regional model exists.
5. Both previews use the same proxy geometry and sample times.
6. Neither candidate has a failed quality check, a missing blob or a subsequently revoked judgment.
7. Repeated identical pair/order/outcome events from retries count once; conflicting repeated judgments remain logged but are excluded until resolved.

left and right use target y=1 and y=0 respectively. tie uses y=0.5 and weight 0.5. neither is excluded from the ranking objective and retained as two rejections. Ordinary choices use weight 1.0. Candidate-selected and grade-approved alone never manufacture pairwise labels.

For each candidate, compute eight outcome statistics on the same rendered samples: meanY, p05Y, medianY, p95Y, mean HSV saturation, mean encoded R-B, mean encoded G-(R+B)/2, and clipped fraction. These form a in the given order. Source context c is [1, source meanY, source(p95-p05), source mean encoded R-B]. The feature vector phi is the 32 entries c_i*a_j ordered by i then j. No batch-learned normalization is used; finite bounded features make fixture replay straightforward.

The preference probability is sigmoid(w dot (phi_left-phi_right)). Fit w by minimizing weighted mean binary cross entropy plus 0.01*||w||²/2. No intercept is fitted because it cancels in differences. Initialize all weights to zero. Use the standard-library reference damped-Newton solver below with an analytic gradient/Hessian, deterministic Cholesky solve, Armijo backtracking and float64 operations. No SciPy or BLAS is required. seed=1729 governs only deterministic ordering and evaluation permutations. A training snapshot exceeding 4096 eligible comparisons returns E_RESOURCE_LIMIT/TRAINING_BUDGET rather than silently discarding evidence; increasing this limit requires a measured configuration update. Record implementation/library versions and the exact ordered training-event IDs.

### Reference numerical solver

Rows are ordered by feedback UUID. Each row is (difference_vector, target, weight); difference_vector has 32 finite components. Weights are positive and targets are 0, 0.5 or 1. The initial model is zero, regularization is 0.01, and the data term is divided by the sum of weights. No stochastic minibatches, early acceptance on loss alone or random restarts are used.

Extract this block as the reference solver. A faster implementation must match its fitted coefficients within the gate on a pinned platform before use.

~~~python
import math

def _sigmoid(s):
    if s >= 0:
        return 1.0 / (1.0 + math.exp(-s))
    e = math.exp(s)
    return e / (1.0 + e)

def _dot(a, b):
    return math.fsum(x*y for x, y in zip(a, b))

def _cholesky_solve(H, rhs):
    n = len(rhs)
    L = [[0.0]*n for _ in range(n)]
    for i in range(n):
        for j in range(i+1):
            z = H[i][j] - math.fsum(L[i][k]*L[j][k] for k in range(j))
            if i == j:
                if not math.isfinite(z) or z <= 0:
                    raise ValueError("NON_POSITIVE_HESSIAN")
                L[i][j] = math.sqrt(z)
            else:
                L[i][j] = z / L[j][j]
    forward = [0.0]*n
    for i in range(n):
        forward[i] = (rhs[i] - math.fsum(L[i][k]*forward[k]
                                         for k in range(i))) / L[i][i]
    out = [0.0]*n
    for i in range(n-1, -1, -1):
        out[i] = (forward[i] - math.fsum(L[k][i]*out[k]
                                          for k in range(i+1, n))) / L[i][i]
    return out

def fit_preference(rows, dimension=32):
    if not rows or len(rows) > 4096:
        raise ValueError("TRAINING_BUDGET")
    for d, y, q in rows:
        if (len(d) != dimension or y not in (0.0, 0.5, 1.0)
                or not math.isfinite(q) or q <= 0
                or any(not math.isfinite(v) for v in d)):
            raise ValueError("INVALID_TRAINING_ROW")
    total = math.fsum(q for _, _, q in rows)
    regularization = 0.01

    def objective(w):
        values = []
        for d, y, q in rows:
            score = _dot(w, d)
            loss = max(score, 0.0) + math.log1p(math.exp(-abs(score))) - y*score
            values.append(q*loss)
        return (math.fsum(values)/total
                + regularization*_dot(w, w)/2.0)

    w = [0.0]*dimension
    for iteration in range(101):
        probabilities = [_sigmoid(_dot(w, d)) for d, _, _ in rows]
        gradient = [
            math.fsum(q*(p-y)*d[j]
                      for (d,y,q),p in zip(rows,probabilities))/total
            + regularization*w[j]
            for j in range(dimension)
        ]
        if max(abs(g) for g in gradient) <= 1e-8:
            return {"weights": w, "iterations": iteration,
                    "objective": objective(w), "converged": True}
        if iteration == 100:
            break
        H = [[
            math.fsum(q*p*(1-p)*d[j]*d[k]
                      for (d,_,q),p in zip(rows,probabilities))/total
            + (regularization if j == k else 0.0)
            for k in range(dimension)] for j in range(dimension)]
        direction = _cholesky_solve(H, [-g for g in gradient])
        directional_derivative = _dot(gradient, direction)
        if directional_derivative >= 0:
            raise ValueError("NON_DESCENT_DIRECTION")
        current = objective(w)
        step = 1.0
        accepted = False
        for _ in range(50):
            candidate = [a+step*b for a,b in zip(w,direction)]
            value = objective(candidate)
            if math.isfinite(value) and value <= current + 1e-4*step*directional_derivative:
                w = candidate
                accepted = True
                break
            step *= 0.5
        if not accepted:
            raise ValueError("LINE_SEARCH_FAILED")
    return {"weights": w, "iterations": 100,
            "objective": objective(w), "converged": False}
~~~

The maximum number of accepted Newton steps is 100. A false converged field or any numerical exception creates an inactive rejected result, not a usable model. math.fsum and fixed scalar ordering define the reference reductions; changing compiler or math-library implementations still requires the repeatability checks below.

## 7. Training split, validation and activation

Train/validation groups are source_asset_id, never adjacent video frames. A group cannot occur in both partitions. Hash UTF-8 theme_id + ":" + source_asset_id + ":1729" with SHA-256; lexical digest order determines grouping. The last ceil(0.25*group_count) groups are validation and the remainder training. Require at least eight unique eligible source groups overall, six training groups, two validation groups and at least 24 non-tie comparisons overall. These are minimum engineering guards, not claims that this quantity is sufficient to learn taste.

With fewer examples, report INSUFFICIENT_EVIDENCE, continue retrieval and structured memory, and collect no artificial labels. Validation must contain at least one decisive left/right observation. Evaluate decisive pairwise accuracy, mean probabilistic log loss including ties, calibration bins and per-source outcomes. Equal predicted scores count 0.5 accuracy; ties are excluded from accuracy.

Activation requires all of:

- Solver converged, finite weights, reproducible fit within absolute coefficient tolerance 1e-8 on the same pinned environment.
- Validation mean log loss at least 0.02 lower than the constant 0.5 predictor.
- Decisive validation accuracy at least 0.60.
- No regression on the protected engineering fixtures in 19.
- If an active ranker exists, lower validation log loss than that model on the same evaluation set and no decrease in decisive accuracy.
- Candidate ThemeVersion explicitly includes the resulting model artifact and validation report.

These thresholds are provisional product gates and must be revised through an ADR if experiments show they are uninformative. A passing ranker may change proposal ordering only for new unapproved work. It cannot regrade an accepted result, modify hard constraints, or select a new theme. A failing fit is retained as an inactive research artifact with its failure reason.

## 8. Active comparison selection

Generate at most eight candidate creative recipes within operation bounds and confirmed rules. Remove exact duplicates, failed quality checks and appearance-lock conflicts. The default visible set is the best retrieved candidate plus up to two alternatives.

When a ranker is active, choose the informative pair with the greatest p*(1-p)*d, where p is predicted preference and d=min(1,||phi_left-phi_right||2/sqrt(32)). Break ties lexically by ordered grade IDs. Do not ask a comparison when d<0.02, when fewer than two valid candidates remain, or after two comparison requests in one editing turn. Without a ranker, choose the highest-distance valid pair from the deterministic candidate set. The user can skip; skipping records no preference.

This utility is an implementable baseline, not a claim of optimal Bayesian experimental design. A later preferential Bayesian optimizer may replace it only with versioned algorithm metadata and evidence that it reduces corrections without reducing perceived quality.

## 9. Theme version construction and acceptance

A ThemeVersion manifest contains parent version, explicit included feedback IDs, approved-example IDs, active rule IDs, revocation IDs, descriptor version, retrieval version and optional ranker artifact. Arrays are unique and sorted by UUID. Construction is deterministic after explicit user choices, and the manifest is content-addressed.

RecordFeedback(scope=theme) records eligible evidence without activating it. CreateThemeDraft constructs a candidate child version from an explicit evidence selection. ActivateThemeVersion atomically changes the theme's default active-version pointer when expected_theme_version_id matches. PinProjectThemeVersion separately changes a project's pin when expected_project_revision matches; existing accepted grades retain their own pins. Rollback selects a previous immutable version through the same appropriate command. Theme-only changes do not borrow an unrelated project revision.

All compared candidates are materialized as immutable unapproved GradeVersions before a judgment is recorded; see 08. Their materialization and non-user-utterance feedback logging preserve the project's semantic revision. New user instructions or active grade/mapping/theme-pin changes increment it and stale earlier planning contexts. A theme-default activation alone does not change a project's existing pin.

Feedback arriving during training does not contaminate an in-flight training snapshot. It can trigger a later job. A completed job whose source ThemeVersion no longer matches its context is marked stale and cannot activate automatically.

### Theme management and explicit copying

CreateTheme allocates a new theme UUID and initial ThemeVersion. Its expected predecessor is null. Theme metadata starts with metadata_revision=1. RenameTheme and ArchiveTheme require expected_theme_metadata_revision and increment only that metadata revision. They do not change a ThemeVersion or a project's semantic revision. Archived themes disappear from the ordinary new-project picker, but existing pinned projects and historical renders remain readable; archival is not deletion.

DuplicateTheme v1 supports exactly mode=rules_only and requires an explicit source_theme_version_id, destination name and user action. It allocates a new theme and new theme_rule_confirmed events/rule IDs, with copied_from provenance naming the original theme/version/rule/confirming event. This is a disclosed user-directed copy, not automatic cross-theme learning. Approved examples, comparisons, rejected alternatives, preference models, memberships and conversational history are not copied. New feedback belongs only to the destination theme. Copying one theme must never keep shared mutable preference pointers.

### “Add to theme” action

The product button is a disclosed macro, not a hidden broad approval. It identifies the exact selected GradeVersion and target theme. Its ordered steps are:

1. Append explicit theme-scoped grade_approved or theme_rule_confirmed evidence, retaining the selected outcome and original source.
2. CreateThemeDraft with an explicit predecessor and selected eligible evidence. Construct an immutable candidate ThemeVersion.
3. Validate membership, rule consistency, required artifacts and replay dependencies. A missing/failed optional ranker is not a blocker: the draft may use retrieval and structured memory only.
4. ActivateThemeVersion with the expected active predecessor.
5. PinProjectThemeVersion for the current project using its latest valid receipt revision and the new immutable version.

Each committed step is durable. Allocate one UUIDv7 command ID per step before execution and persist the macro-ID/step-to-command-ID mapping; retries reuse that mapping rather than generating a new ID or a UUID of another version. The macro stores current step/receipts, allowing restart without duplicate evidence. No step infers approval for other clips. Accepted grades remain pinned to their original versions; the new project pin affects future proposals only.

If a genuine project semantic change happens before pinning, abort the pin and show that the theme update is saved and awaiting project adoption. If the theme head changes before activation, retain the draft/evidence as pending and resolve the predecessor explicitly; do not silently merge conflicting rules. Retry with the same macro ID resumes from receipts. A failed later step never deletes already recorded feedback. Optional ranker training runs afterward as a separate job and potentially a separate ThemeVersion; the normal Add action does not wait for enough training examples or model convergence.

## 10. Acceptance and research references

P1 passes only when a selected approved example can be replayed, source/result pairing survives restart, every scope is isolated, and theme-B feedback cannot change theme-A retrieval. P3 adds ranker eligibility, validation, non-regression and blocked stale activation fixtures. Improvement claims require held-out source clips and user preference evaluation; a larger memory database is not sufficient.

Relevant primary research: RefRetouch's paired-example retrieval [S11, https://arxiv.org/abs/2602.17044]; pairwise photographic preferences [S12, https://hello-jinwoo.github.io/pps/]; interactive parameter search [S13, https://koyama.xyz/project/sequential_line_search/]. These justify investigating the mechanisms. The exact feature definitions, gates and state rules above are ThemeGrade design decisions and are not claimed as methods reproduced from those papers.
