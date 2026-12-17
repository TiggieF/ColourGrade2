# ThemeGrade — Evaluation, Benchmarks and Evidence Gates

Version: 1.0.0-spec. Date: 2026-11-25. All datasets, experiments and thresholds below are proposed unless explicitly identified as published external material. No ThemeGrade implementation, benchmark result or collected user dataset exists merely because this specification describes one.

## 1. Questions the evaluation must answer

Engineering correctness, perceived usefulness and research contribution are different questions. A correct renderer can produce an unwanted aesthetic; a preferred screenshot can hide unstable video; a lower revision count can reflect a better reference rather than learning. Reports must keep those distinctions explicit.

The evaluation asks:

1. Can a saved recipe reproduce the intended pixels and timing across supported backends?
2. Can users reach an acceptable grade with less effort than specified baselines?
3. Does theme memory improve results on genuinely unseen source shots and recording sessions?
4. Does preference ranking add value beyond storing and retrieving good examples?
5. Do local edits respect region, time and appearance constraints during motion?
6. Can finished media survive the supported standalone/editor round trip without silent losses?

No success condition requires claiming novelty or outperforming all commercial software. Competitor capabilities overlap the proposal, including reusable styles and agent-controlled grading [S01–S04]. Any external product comparison must record the actual installed version, workflow and settings rather than infer quality from marketing.

## 2. Benchmark families and baseline controls

All comparable variants receive the same source colour interpretation, display transform, candidate budget, references allowed by the protocol and rendering engine where applicable. If one variant uses a stronger planner, more feedback or a larger search budget, report that as a separate factor.

| ID | Variant | Purpose |
|---|---|---|
| B0 | Original under the validated display pipeline | Establish the source, clipping and existing temporal instability. Not an aesthetic target. |
| B1 | One manually selected fixed global LUT per theme | Practical preset baseline. Lock selection using development data; no test-shot tuning. |
| B2 | Reference-only fit | Same reference analysis and bounded renderer, without personal history or a preference ranker. |
| B3 | Structured theme memory | Confirmed rules and saved approved examples; deterministic reference routing; no learned ranking. |
| B4 | Same-theme retrieval plus contextual preference ranker | Test the incremental value of preference data and ranking over B3. |
| B5 | B4 plus tracked local edits and temporal handling | Full proposed pipeline; evaluate local/temporal benefits separately from preference learning. |

For B4, include a **retrieval-only ranking control** using the identical candidate pool, selecting by retrieval similarity without learned preferences. Otherwise retrieval improvements can be mistaken for ranking improvements. For B5, compare local edits with and without temporal regularisation on the same masks, and tracking with manually corrected masks where available. Separate mask quality from grading quality.

The same-source pairwise interface is motivated by existing preference research [S12]. It is an evaluation design choice, not evidence that ThemeGrade will learn successfully from a particular number of clicks.

## 3. Data collection plan

### 3.1 Engineering fixtures: generated locally

P0 should generate known colour patches, neutral ramps, saturated ramps, smooth gradients, alpha boundaries and over/under-range values in the precise supported profiles from document 05. Generate small video sequences with deterministic timestamps, moving geometric masks, hard cuts, repeated frames, orientation metadata and synchronised audio impulses. Source generators, seeds and output hashes belong in the repository; these fixtures are not cinematic footage or a substitute for perceptual evaluation.

Each fixture declares its analytic target. A mask fixture can have an exact raster ground truth; a colour fixture can have an exact transfer-function result. A synthetic “skin-like” swatch must be labelled synthetic and cannot establish performance on real faces or skin tones.

### 3.2 Personal pilot: proposed, not already available

Collect approximately 24 short source shots from at least six separate recording sessions, with at least three intended themes. Include daylight, interiors, night lighting, faces, sky/foliage, mixed illumination, camera movement and objects crossing a local mask. Existing user footage may be used only when supplied or deliberately selected. Record the actual camera/profile instead of assuming a particular iPhone or camera mode.

The pilot is for identifying failure modes and estimating study variance. It cannot support a population-wide superiority claim. Keep original media, editable recipes, feedback scopes and recording-session identifiers. Before/after exports alone are insufficient for verifying the operations used or theme-learning provenance.

### 3.3 External material

PPSD contains photographic pairwise preferences and is relevant to preference evaluation [S12]. MIT–Adobe FiveK and PPR10K are relevant to still-image retouching; their image and annotation permissions must be checked before ingestion or redistribution [S52–S53]. They do not establish video temporal performance. A paper's availability is not permission to bundle its dataset.

Any broader creator study is a separate collection step. An exploratory target of 8–12 participants and a manageable number of counterbalanced short tasks per participant is a planning estimate, not a power calculation. Use the pilot's variance, attrition and task durations to set the final sample size and minimum meaningful effect before confirming a comparative study.

## 4. Splits and leakage prevention

The primary split unit is the **recording session**, with source-shot and source-asset grouping nested inside it. All frames, proxies, crops, alternate encodes, repeated timeline occurrences and grades derived from one source belong to one split. A sequence's adjacent frames cannot appear in training and test as nominally different examples.

Assign sessions to development, validation and held-out test partitions before fitting rules, reference selectors or rankers. Every theme has disjoint training/test source groups. A source reused to evaluate several themes retains the same partition everywhere. Freeze split manifests with content hashes. Keep a test set locked while choosing hyperparameters and performance thresholds.

Evaluate two different generalisation questions separately:

- **Known user, unseen footage:** preference history belongs to the same user/theme, but test recording sessions are unseen.
- **New user adaptation:** any shared learned feature model is fixed; participant-specific feedback is restricted to a declared adaptation set and budget. Test preferences are not fed back until evaluation is complete.

Do not merge feedback across themes. A cross-theme retrieval leak is an engineering failure even if the resulting image is preferred. If training data provenance of an external model is unknown, disclose possible benchmark exposure and avoid describing that experiment as contamination-free.

## 5. Recorded experiment contract

Each run stores experiment ID, schema version, code commit, engine version, model/weight hashes, provider/model identifier where applicable, prompt/template version, seed, split manifest digest, theme version, reference IDs, candidate IDs, source profiles, display pipeline, device/OS and timestamps. Also record warm/cold state, proxy/full resolution, concurrency, thermal/power conditions and failure reasons.

A human comparison record includes participant pseudonym, task ID, source group, theme, left/right candidate IDs, randomised ordering, response `left|right|tie|neither`, elapsed active time and optional reason. The evaluation dataset is not an automatic theme-learning source. Importing a judgment into a product theme requires the same user-scoped eligibility contract as other feedback.

An export record includes the requested and actual codec, profile tags, audio route, source/output duration, frame/PTS checks, unsupported elements and completion status. No failed task or excluded clip disappears from the denominator without a recorded reason.

### 5.1 Preparing paired Match Look exports

Use the packaged `tools/themegrade smoke-reference` workflow with the same four media files for both runs, adding `--enhanced` only for the enhanced run. For an individually specified source and reference, use the [single-case exporter](../docs/archive/match-look-stage-plans.md#prepare-a-single-customer-case). Each run writes a directory for every pairing, with `evidence.json`, `recipe.json` and `matched.png` or `matched.mov`. A study manifest links these directories and the original source and reference files. Declare the protocol before preparing held-out cases.

```json
{
  "version": 1,
  "study_id": "match-look-pilot",
  "seed": "freeze-before-scoring",
  "holdout_unit": "creator",
  "conditions": {
    "photo": {
      "presentation_mode": "full_resolution_still",
      "display_conditions": "Same calibrated display and zoom for both candidates",
      "held_out_case_target": 12,
      "participant_target": 6,
      "edit_budget_seconds": 90,
      "minimum_preference_share": 0.55,
      "uncertainty_rule": "Compare the lower endpoint with the declared useful preference share",
      "preference_analysis": {
        "method": "pigeonhole_percentile_v1", "confidence_level": 0.95,
        "resamples": 10000, "seed": 184, "minimum_media_clusters": 6, "maximum_empty_fraction": 0.05
      },
      "exclusion_rule": "List missing exports and technical failures by task"
    },
    "video": {
      "presentation_mode": "full_at_source_cadence",
      "display_conditions": "Same calibrated display and audio level for the complete pair",
      "held_out_case_target": 12,
      "participant_target": 6,
      "edit_budget_seconds": 120,
      "minimum_preference_share": 0.55,
      "uncertainty_rule": "Compare the lower endpoint with the declared useful preference share",
      "preference_analysis": {
        "method": "pigeonhole_percentile_v1", "confidence_level": 0.95,
        "resamples": 10000, "seed": 273, "minimum_media_clusters": 6, "maximum_empty_fraction": 0.05
      },
      "exclusion_rule": "List missing exports and technical failures by task"
    }
  },
  "cases": [
    {
      "task_id": "interior-photo-1",
      "source_group": "interior-capture-group",
      "creator_id": "creator-01",
      "session_id": "capture-01",
      "scene_type": "interior",
      "partition": "development",
      "source_kind": "photo",
      "reference_kind": "video",
      "brief": {"match": "Cooler shadows", "preserve": "Natural skin colour"},
      "source": "media/source.jpg",
      "reference": "media/reference.mov",
      "baseline": "baseline/photo-with-video",
      "enhanced": "enhanced/photo-with-video"
    }
  ]
}
```

Use study-specific targets and rules in place of the example. Paths are relative to the manifest or absolute. A `held_out` case needs `rights_cleared: true` to record the study owner's clearance declaration. Keep near-duplicates together in `source_group`, give each recording session one `session_id` within the creator, and use `creator` for new-creator evaluation or `source_group` otherwise. Held-out cases using `preference_analysis` must come from a single clean package whose smoke receipts identify the build, commit and worker. Archived smoke inputs belong to `development`.

Keep an enrolled case whose source, reference or export could not be reviewed in the manifest with its split identity, media paths, brief and `unavailable_reason`. It can omit the candidate directories. The private audit retains the reason and the media hashes where available. The shared pack contains no case or response assignment for that unavailable pair.

Declare any acceptable `maximum_unavailable_fraction` for each medium before freezing the review pack. The scorer reports enrolled, unavailable, packed, rated and unrated counts. Preference and usability observations come from rated pairs. A held-out medium with unavailable cases needs a prospective fraction limit and must stay within it to qualify from the remaining evidence. A partition with zero reviewable pairs can be scored without response files. It records zero judgments and unmeasured acceptance.

```sh
.build/venv/bin/python tools/evaluation/match_look.py study.json --out .build/match-look-study
.build/venv/bin/python -m unittest discover -s tools/evaluation -p test_match_look.py
```

The verifier hashes original media, recipes and exports. It checks shared reference sample identity, recorded recipe profiles and the native output shapes for each pair. The private audit includes candidate methods, paths and hashes. Keep the build, exclusion log, observed judgments and acceptance analysis with the eventual study record.

Keep each candidate's `Library` next to its `evidence.json` so the packer can retrieve the exact saved PNG reference frame. Prepare the held-out pack and score the returned response files with the following commands. Use `--partition development` for a rehearsal.

```sh
.build/venv/bin/python tools/evaluation/match_look_review.py pack study.json \
  --partition held_out --out .build/match-look-review
.build/venv/bin/python tools/evaluation/match_look_review.py score .build/match-look-review \
  responses/participant-01.json responses/participant-02.json --out .build/match-look-scores.json
```

For a manual study without a roster, share only `review/`. It contains the signed-off brief, original source, exact reference frame, both anonymous full exports and a response template. The presentation order in `review.json` is the starting order. Counterbalance it across participants and record the candidate ID each participant actually sees on each side. Use a pseudonym per participant. Record the preference, active comparison time and usability of both outputs. Leave the choice and associated fields blank for an unrated pair. Optional `follow_up` records the chosen `candidate_id`, `status` (`approved`, `abandoned`, `timeout` or `crash`), `elapsed_seconds` and `revisions` within the declared edit budget.

For a case with editable follow-up enabled, use the [assigned native starter](../docs/archive/match-look-stage-plans.md#prepare-an-editable-follow-up) only after the first-pass response. Its receipt binds the first-pass judgment, candidate, project checksum and edit budget. The starter remains outside the first-pass review folder.

For the [native Mac reviewer](../docs/match-look-review.md), pack with a roster and run `prepare-reviewer` to produce the individual assignment folder. Share only that participant's folder. The viewer requires playback of the source and both candidates for every rated video, or a recorded skip. Keep synthetic rehearsals separate. Use `preference_scope: per_route` in each applicable medium's conditions before packing to evaluate directions independently. Counts, coverage and uncertainty must pass within each declared direction. A pooled improvement cannot qualify a direction or a specific camera profile. Keep the private signing key and candidate mapping outside the assignment.

For a fixed roster, add `--roster roster.json` when packing, with a saved seed and unique pseudonyms. The packer creates an ordered trial list and a response template per reviewer. Each candidate appears on each side equally often per case with an even roster, and the two counts differ by one with an odd roster. Trial order varies reproducibly from the same seed, frozen case IDs and reviewer pseudonym. Use the `presentations` index in the private audit to locate a reviewer's folder. Provide only that folder and the shared `review/media` assets, with paths resolved relative to `review/`. The scorer checks the frozen presentation digest and assigned side IDs when the response is returned. Record any protocol deviations alongside the exclusion log.

```json
{"seed": "prospective-review-order", "participant_ids": ["reviewer-01", "reviewer-02"]}
```

The scorer verifies the hashes of the review manifest and every packaged asset before reading observations. A version 2 review manifest also commits to the private analysis settings and candidate mapping. It summarizes preference, usability, participation and edit follow-up separately for photos and clips, including `neither` and unusable counts per declared `scene_type`. Synthetic and human responses go into separate score files.

The optional `preference_analysis` plan freezes a two-way percentile bootstrap. Each draw resamples participants independently of the media clusters and weights an observation by both multiplicities. For a creator holdout, all recording sessions from that creator belong to the same cluster. For a source-group holdout, each recorded creator/session pair forms a cluster. Each draw computes the existing conditional preference share with ties worth half and `neither` counted separately. The scorer records contributing cases, people and clusters and retains the count of empty draws. It withholds the interval when either dimension has fewer than two clusters or the empty fraction exceeds the declared maximum. [Owen's two-way bootstrap](https://projecteuclid.org/journals/annals-of-applied-statistics/volume-1/issue-2/The-pigeonhole-bootstrap/10.1214/07-AOAS122.pdf#page=1)

A nondegenerate interval can satisfy the numeric preference criterion when its lower endpoint reaches the declared useful share and actual held-out human observations meet the predeclared case, participant and media-cluster targets. Synthetic and development scores leave the criterion unmeasured. Review the study design, missing and unusable results, and the media-reproduction evidence before making a customer acceptance claim. Keep the media plan, packed review and prospective thresholds with the eventual report.

## 6. Workflow and preference metrics

### 6.1 Acceptance and effort

Let `N_started` be all valid tasks a user started under a fixed budget; `N_approved` the tasks with an explicit `grade_approved` before that budget expired. **Task acceptance rate** is `N_approved / N_started`. Saving, exporting or leaving the session is not approval. Report crashes, abandonment and timeout rates separately.

**Revision count** counts applied grade changes after the initial complete proposal and before first explicit approval. Browsing candidates without applying is a separate count. Report median and interquartile range among completed tasks, alongside completion rates. A low revision count with many abandonments is not an improvement.

**Time to acceptable grade** uses monotonic elapsed time from a usable imported source to first approval. Report both wall time and active interaction time, with analysis/render wait time separated. Treat unfinished tasks as right-censored or report restricted time-to-completion at the predeclared budget; do not set them to zero or quietly discard them.

**Correction burden** is the count of user corrections, manual parameter edits and mask repairs per completed task, reported separately rather than summed with arbitrary weights. Record the number of user-visible clarification questions. A system that obtains quality by requiring much more interaction should not be described as equally automatic.

### 6.2 Pairwise preference

For a comparison of method A with B, let `W_A`, `W_B`, `T` and `N` be A wins, B wins, ties and neither responses. Report all four counts. The conditional preference share is:

`P_A = (W_A + 0.5*T) / (W_A + W_B + T)`.

Also report `neither_rate = N / (W_A + W_B + T + N)`. The preference share is undefined when its denominator is zero. Randomise left/right order, hide method names and use identical presentation conditions. On videos, play the complete evaluation segment rather than selecting the best frame.

For ranker prediction, use held-out pairwise log loss and Brier score only on outcomes supported by the ranker's probability model. If the model predicts only a binary winner, report binary metrics on decisive comparisons and separate tie/neither coverage. Do not encode “neither” as a random winner.

### 6.3 Observed regret and repeat violations

True aesthetic regret against an unknown globally optimal grade is not observable. Use **candidate-set regret** only when a blinded evaluation ranks a fixed finite candidate set: `regret = best observed utility in set − utility of selected candidate`. Define the utility scale in advance; report the candidate-set size and evaluation noise. This is not regret against all possible grades.

For a confirmed rule r, define eligible opportunities as subsequent held-out shots independently annotated as satisfying r's applicability conditions. **Repeat violation rate** is `number of eligible outputs violating r / number of eligible outputs`. Report per-rule values and a macro-average across rules, plus opportunity counts. Do not count irrelevant shots as successful adherence. Compare violations before and after confirmation on matched task types; do not train on the test assessments.

Theme isolation is exact: count foreign-theme active evidence members and foreign-theme model artifacts/weights used in retrieval, ranking and training. Required value is zero. Explicit rules-only duplication creates fresh target-theme rules and confirmation events; their audit-only `copied_from` references may name the source theme and are excluded from this active-membership count. Such provenance never grants eligibility to source-theme examples, comparisons or model weights. Theme-version pinning is exact: accepted project versions must not change after unrelated learning actions.

## 7. Pixel fidelity and local-edit metrics

### 7.1 Renderer correctness

Document 05 owns numerical tests. The current design gates are CPU analytic maximum absolute normalised-channel error at most `2e-6` and CPU/Metal error at most `2e-5` on the specified deterministic float fixtures. These are proposed implementation gates, not achieved measurements. Run them before encoding; lossy video needs separate tolerances and cannot be required to be bit-identical.

Report profile-tag validation, NaN/Inf counts, unsupported-range handling and monotonic neutral-ramp behaviour where the operation promises monotonicity. A clipped reference does not justify a renderer silently clipping additional source detail. Measure **newly clipped pixel fraction** as the fraction of pixels newly reaching the defined clipping boundary after the grade, with the boundary and source exclusion defined in document 05. This is a diagnostic, not a universal aesthetic error: some intended looks deliberately clip.

PSNR, SSIM and perceptual-distance metrics against a professional grade can measure agreement with that target, but do not establish that another valid grade is unattractive. Use them only for paired reconstruction tasks with a legitimate aligned target and report the target provenance.

### 7.2 Masks

For a predicted binary mask P and annotated mask G, IoU is `|P∩G|/|P∪G|`; report per-frame values averaged within each clip, then macro-average clips. Frames where both masks are empty are excluded from IoU and reported as correct-empty cases. Empty ground truth with nonempty prediction contributes a false-positive-area measure. Do not let long easy clips dominate by treating every frame as an independent sample.

Report boundary F-score with the boundary tolerance declared in source pixels or as a fixed fraction of image diagonal. Maintain the same tolerance across methods after resolution normalisation. Evaluate both clean motion and occlusion/re-entry. Track-loss events per minute count a target becoming untracked while visibly present, with manual review of ambiguous cases.

To measure local-edit leakage, render global-only output `Yg` and output with the local edit `Yl`. Let G be the annotated target and D(G) a fixed declared dilation accounting for edge feathering. **Outside-change mean** is the mean absolute normalised-channel difference `|Yl−Yg|` outside D(G). Report outside area and inside-change magnitude separately. A ratio may be reported only when inside change is nonzero; it must not hide large absolute leakage behind a stronger intended edit.

V1 appearance-lock tests compare all three protected RGB channels against the pinned baseline inside the fully covered mask, with the documented feather blending at boundaries. Mean chroma or exposure diagnostics may supplement that exact contract; they do not replace it. A future property-specific lock requires its own metric and contract. A generic full-image perceptual score cannot prove that a jacket retained its appearance.

## 8. Temporal quality without motion confounding

Flicker is unintended temporal change, not every difference between adjacent frames. Camera motion, object motion, auto-exposure, lighting changes, cuts, occlusion and rolling shutter can produce legitimate differences. Measure the source and output together.

For adjacent valid frames, estimate source-derived flow and a confidence/visibility mask V. Exclude cuts and unreliable/occluded pixels. Let `D_t = Y_t − X_t` in a declared common linear or perceptual representation. A diagnostic for changing edits is:

`edit_temporal_residual = mean over V of |D_(t+1) − warp(D_t)|`.

Report the corresponding source and output warped residuals separately. This diagnostic is not invariant to every legitimate content-dependent transform; a nonlinear fixed grade can change residual magnitudes. Compare against B1/B2 on the same scene, include known exposure-change sequences, and inspect videos. Do not subtract the source residual and call a negative result proof of perfect stability.

For static controlled patches, report temporal standard deviation of luminance/chroma after excluding intentional envelopes. For moving faces or objects, inspect tracked-region statistics while recording tracking confidence and visibility. Smoothness across a hard cut is not desired; cut boundaries are evaluated for correct reset and continuity of the intended scene style, not forced pixel similarity.

Human temporal assessment asks independently about flicker, mask-edge crawling, colour pumping, lost tracking and overall suitability. Present full short clips at their source cadence. Freeze-frame preference and temporal scores are reported separately. At least one evaluation set must include real moving footage; repeating still images does not meet that requirement.

## 9. Performance, resource use and interoperability

Measure decode, analysis, mask preparation, grading kernel, display upload and encode separately. Report end-to-end preview latency at p50/p95, export throughput, dropped preview frames, peak resident memory, GPU memory where measurable, disk cache size and optional model-request cost. Report both cold and warmed runs and the number of repeats. Never substitute a paper's GPU benchmark for measured M2 Pro performance.

No LLM call or tracker advancement may occur inside a renderer callback. Instrument that invariant. Random frame-order rendering and concurrent requests must produce results within the configured numerical tolerances. Cancellation must stop eventual application even when work cannot be interrupted instantly.

Standalone export checks exact intended timing, source-to-output frame mapping, synchronised audio impulses, orientation and colour tags. FCPXML tests cover only the supported subset from document 11. Include repeated source occurrences with different grades, trims, approved supported retimes, missing media and explicitly rejected unsupported elements. Compare the returned rendered media to standalone output before attributing host-display differences to the renderer.

## 10. Statistical design and reporting

Predeclare the primary endpoint, baseline comparison, minimum effect worth adopting, task budget and exclusion criteria. Use paired comparisons when the same participant/source can be evaluated fairly, but counterbalance method order to reduce learning and fatigue effects. Do not show the participant the same task repeatedly without accounting for carry-over.

Estimate uncertainty at the participant and recording-session level, using a hierarchical bootstrap or an appropriate mixed-effects model. Thousands of pixels or frames do not create thousands of independent users. For a small pilot, show individual trajectories and descriptive intervals rather than an overconfident significance claim. Treat secondary metrics and multiple ablations as exploratory unless multiplicity handling was predeclared.

Publish failures, coverage, missing cases and all baseline settings. Separate “preferred in this pilot”, “met the numerical gate” and “generalises to new users”. A null result for ranking may justify shipping memory/retrieval first. A local-edit benefit that disappears after controlling for manual mask repair is not an autonomous-tracking improvement.

## 11. Phase gates and report deliverables

| Phase | Required evidence |
|---|---|
| P0 | Schema/recipe replay, deterministic CPU fixtures, strict unknown-profile rejection and immutable-source checks. |
| P1 | Still grading/replay, reference-fit baseline, explicit approval versus learning, zero cross-theme evidence leakage. |
| P2 | Real video timing/audio preservation; source-aware temporal diagnostics; stale/cancelled job correctness; optional model failures do not break manual work. |
| P3 | Region/time constraint tests, tracking failure review, B3/B4 ablation and preference uncertainty; no unsupported claim of automatic improvement. |
| P4 | Tested FCP round trip subset, host/version matrix, export recovery and complete limitations report. |

Each report includes an executive result, tested versions/hardware, dataset/split manifest, methods, metrics with denominators, uncertainty, failures, visual examples selected by a declared rule and a reproducible run command. Include a machine-readable row per task and a short human-readable failure catalogue. Label every unmet gate and every unrun experiment. The first report is allowed to conclude that a proposed learned component is not yet useful.
