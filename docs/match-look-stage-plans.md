# ThemeGrade Match Look stage plans

Planning revision 11 December 2026. See the [product stage plans](spec/27_STAGE_PLANS.md) and [release gates](spec/23_RELEASE_GATES.md) for release dependencies.

Stages 1–5 are implemented. Automated checks have covered all four source/reference pairings, both fitters, still and video region protection, and selected-shot exports on CFR and VFR fixtures. Video comparison now shows the saved grade and candidate on the same indexed frame before applying the match. Stage 6 remains open for customer briefs and full-clip quality evaluation. The broader release checklist also requires distribution and host compatibility evidence. [Verified video review](development-evidence.md#verified-before-and-after-video-match-review) · [Regional checkpoint](development-evidence.md#static-still-protection-and-paired-regions) · [Release audit](tg-071-release-readiness.md)

## Customer outcome

Import a supported photo or short SDR video, choose a photo or a frame from a reference clip, save an editable grade and export the full-resolution image or video. The creator can specify which parts of the reference look to carry over and which parts of the source to protect. For example, “Use the reference’s cool shadows and soft highlights. Keep the face as it is.” A multi-shot clip should retain a coherent look across cuts and avoid visible colour pumping within shots.

The first delivery uses the bundled offline worker and native renderer. It reproduces colour and tone while preserving the original scene and source file. Scene generation, relighting, grain, Log and HDR belong to separately scoped work. The optional language planner can later map requests onto the same controls. The first delivery uses explicit controls for intent and protection.

## Starting point

The current still workflow applied a selected reference facet to a real photo and exported a PNG16. The current video workflow used one frame from a separate reference clip to fit the selected target shot in a native walkthrough. Segment mode can store several reference frames and uses one chosen primary frame for the offline fit. The current global fitter adjusts bounded controls for exposure, warmth/tint, contrast, shadow depth, highlight softness and saturation. It already penalizes clipping and can return the base unchanged. We have evidence of functioning fits on both media types. Visual quality on representative customer briefs remains open. [Still walkthrough](development-evidence.md#native-real-still-walkthrough) · [Video walkthrough](development-evidence.md#native-video-reference-selection-and-application) · [Fitter contract](spec/05_COLOR_ENGINE.md#7-deterministic-reference-fit-baseline)

## Stage 1 — Reproduce and freeze the baseline

**Build.** Start from the latest `p0-p4` development package. Replay the existing native still-to-still and video-to-video routes in disposable libraries. Apply the candidate and export it through the normal PNG16 or ProRes path. Keep each source, reference and export identifiable by digest. Save the actual fitted export separately from any manually adjusted export. Freeze the current deterministic fitter as the B2 comparator for later evaluation.

**Evidence to exit.** Retain a source, reference and exported result for each route, the current fitter version and options, the decoded output dimensions/profile and the original hashes. For video, record the selected reference frame, target shot range, source PTS and audio disposition. Reopen each project offline and reproduce the saved grade. Establish synthetic transforms with known expected behaviour for regression checks. Gather rights-cleared development examples and define how to collect separate customer examples for the final stage. The replay can start with archived fixtures and does not depend on customer media. [Quality test plan](spec/14_QUALITY_AND_TEST_PLAN.md) · [Evaluation design](spec/15_EVALUATION_AND_BENCHMARKS.md)

## Stage 2 — Match any supported source and reference pairing

**Build.** Give still and video projects one reference-selection flow. A reference photo is used directly. A reference video opens a frame picker and records the chosen presentation sample. Use the shared reference selection and fit machinery. Keep the still source scoped to the image and the video source scoped to the selected shot. The first usable feature is **video source + photo reference**, followed by the other three pairings through the same entry point. Show the selected reference, target scope and strength before applying a match.

**Evidence to exit.** From the packaged app, import, fit, apply, reopen and export all four source/reference combinations (photo/photo, photo/video, video/photo, video/video). Verify reference identity, time and orientation using an asymmetric still and indexed variable-frame-rate media. Check unsupported-profile handling, missing originals, cancellation and switching the source or reference mid-fit. Candidate calculation and preview leave the working grade in place until Apply. Application creates a saved version and theme evidence still requires the explicit Remember action. Compare full-resolution output with independent profile, dimensions and time checks. [Data model](spec/09_DATA_MODEL_AND_STORAGE.md) · [Media and export](spec/10_MEDIA_AND_EXPORT.md)

## Stage 3 — Improve first-pass colour matching on photos

**Build.** Use the frozen fitter for comparison. Test an intent-aware objective that separates exposure and white-balance differences from the creative colour treatment, so a bright reference sky does not drive every interior toward the same average. Use robust tone and chroma measurements and bounded renderer controls. Add a shadow-colour choice only with an explicit parameter mapping and numerical tests. If the new fitter changes the existing objective or permitted controls, version its contract and record the version and changed parameters with the candidate. Provide a conservative result or keep the current grade when the available evidence is weak. Keep the returned grade editable.

**Evidence to exit.** On declared analytical fixtures, recover a known supported treatment within a tolerance fixed before tuning. Cover neutral patches, mixed scene contents, clipped references, transparency, zero strength and a nonidentity base. Verify that unselected parameter values remain exact and record the impact on clipping. Compare baseline and new full-resolution still exports on development portraits, interiors and outdoor scenes. Record cases where the proposed fit gets closer to the brief and where it fails. Use those results to select the matcher and freeze the settings for held-out evaluation. [Colour engine](spec/05_COLOR_ENGINE.md) · [Quality test plan](spec/14_QUALITY_AND_TEST_PLAN.md)

## Stage 4 — Transfer a look selectively and protect the subject

**Build.** Let the creator mark a source subject or background and choose whether to match or preserve that region. Use a user-selected reference region where comparable content matters. Start with manually defined regions on stills. Route protection through the renderer’s pinned appearance-lock contract where supported, and verify still preview, persistence and export end to end before enabling it. On video, accept a manually corrected, reviewed track for the selected range. Where a mask is missing, occluded or unreviewed, surface the affected range and keep the base for that range until the user supplies valid coverage.

**Evidence to exit.** Demonstrate the cool-shadows request on a portrait still and a moving portrait clip. At full mask coverage, confirm that protected pixels match the pinned RGB baseline at the renderer’s lock stage. Verify that a local-only adjustment leaves pixels outside its mask and time range unchanged, and test feathered edges, overlapping masks, moving boundaries and occlusion. Reopen the saved result and render it with its exact reviewed mask. Test that stale or unreviewed revisions cannot enter final export. Use decoded outputs for codec-specific checks. [Masks, cuts and locks](spec/06_VIDEO_AND_MASKS.md) · [Media and export](spec/10_MEDIA_AND_EXPORT.md)

## Stage 5 — Adapt one look across a short video

**Build.** Use the chosen reference as an anchor for the selected shots. Fit a small set of valid target frames per shot, using the existing exact frame index and reviewed cut map. Aggregate the samples into one stable set of creative controls per shot, with shot-specific exposure or balance as needed. Reuse the coordinator’s scoped apply and range machinery for the selected shot group. Keep weak or incompatible shots available for individual adjustment. Preserve existing unselected ranges, original time mapping and reviewed protection from Stage 4.

**Evidence to exit.** Apply the same look to a three-shot sequence with different lighting. Test a deliberately excluded shot, a hard cut, a weak sample, and an existing scoped edit. Verify that the fitted controls hold within their shot and sample frames receive the exact intended recipe when rendered in and out of order. Export constant- and variable-frame-rate fixtures with the supported audio path. Check decoded frame intervals, output tags, audio sync, and protected regions against independent expectations. Watch complete representative moving clips at source cadence for flicker, mask-edge movement and colour jumps. Measure fit time and memory on the target Mac against the existing resource budgets. [Video contract](spec/06_VIDEO_AND_MASKS.md) · [Resource budgets](spec/12_PERFORMANCE_AND_RENDERING.md)

## Stage 6 — Verify customer acceptance and qualify the capability

**Build.** Use rights-cleared customer source/reference pairs and a brief for each pair that names what to match and what to preserve. Keep source groups, including near-duplicates from the same capture session, together in either development or held-out evaluation. For claims about new customers, hold out entire creators. Freeze the split, sample size, minimum useful improvement and uncertainty rule before the held-out run. Record any limits on coverage. Keep video and photo results separate. Use identical source interpretation, reference, presentation, candidate allowance and edit budget for the baseline and proposed matcher.

**Evidence to exit.** Run blinded, randomized comparisons against the frozen B2 baseline and ask which export is closer to the brief. Record wins, losses, ties, neither, and whether the result is usable. Judge the first result before allowing edits, then measure time and revisions to an acceptable export. Review video at source cadence over the full segment. Report participant and session counts and uncertainty, plus failures by scene type. A media route earns an improved-quality claim only when its held-out results meet the predeclared improvement and uncertainty criteria and its protection, timing, replay and export gates pass. If results are inconclusive, retain the verified baseline for ordinary use and keep the new quality claim open. Publish the supported pairing and format matrix from the exact build, with measured limits. [Evaluation protocol](spec/15_EVALUATION_AND_BENCHMARKS.md) · [Release evidence](spec/23_RELEASE_GATES.md)

**Automated preparation.** The blinded pack collects the original, exact sampled reference and both full exports under opaque candidate IDs. It binds the private candidate mapping and prespecified scoring settings before the review. A reviewer roster can freeze balanced left/right assignments and seeded trial order separately for each pseudonym. The scorer records preference, usability and edit follow-up and can estimate uncertainty while grouping repeated ratings and media from one source session or creator. A development rehearsal passed with eight export pairs and 32 synthetic observations. Customer briefs, playback judgments and held-out acceptance remain open. [Preparation and scoring](spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)

### Prepare a single customer case

Use the saved study brief to choose the common fitter controls and the exact reference frame. Media paths in the case request can be relative to that file. Supply a zero-based `sample_index` for both video sources and video references. For a photo, omit `sample_index`.

```json
{
  "version": 1,
  "source": {"kind": "video", "path": "source.mov", "sample_index": 11},
  "reference": {"kind": "photo", "path": "reference.png"},
  "allowed_facets": ["exposure", "contrast"],
  "strength": 1
}
```

```sh
mkdir -p "$CASE_OUTPUT"
"$THEMEGRADE_APP_BUNDLE/Contents/MacOS/ThemeGrade" \
  --verify-reference-match "$CASE_OUTPUT" --study-case "$CASE_JSON"
```

Start with an empty output directory. In the study manifest, point the baseline and enhanced fields to the corresponding subdirectories. Keep the shared `case-request.json` in their parent directory. The app writes it after both exports finish and their media identities agree. Each receipt binds the settings, chosen samples and saved worker result. A completed fit that kept its starting grade still supplies an export for review. Add the brief, rights clearance and session grouping through the study protocol. [Study preparation and scoring](spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)

### Prepare an editable follow-up

Set `editable_follow_up` to `true` in the single-case request to keep a native project for each method. The app reopens each project with included media and checks the exact working grade and selected reference. It verifies the reopened PNG16 or the video timing and selected decoded frame. The blind review folder still contains the first-pass media and response files. The editable projects and method mapping stay private during that review.

After receiving the first-pass response, prepare only the participant's chosen starter. Open the supplied `starter.themegrade` for the measured edit and include the contents of `starter-receipt.json` as `follow_up.starter_receipt` when reporting the outcome. The scorer checks the receipt against the original judgment, candidate, starting project and edit budget.

```sh
.build/venv/bin/python tools/evaluation/match_look_review.py prepare-follow-up \
  "$STUDY_PACK" "$FIRST_PASS_JSON" --pair-id "$PAIR_ID" --candidate-id "$CANDIDATE_ID" \
  --out "$FOLLOW_UP_FOLDER"
```

## Verified development formats

The `7199511` package ran both fitters on all four combinations below. Each receipt recorded the same clean package build and worker. The still fixtures were tagged sRGB JPEGs. The clips were progressive SDR Rec.709 video. The detailed media contract describes the validated input constraints. [Development evidence](development-evidence.md#saved-video-examples-and-match-look-study-analysis) · [Media formats and limits](spec/10_MEDIA_AND_EXPORT.md)

| Source | Reference | Before applying | Verified full output |
|---|---|---|---|
| Photo | Photo | Reference-driven grade on the source image | Full-resolution sRGB PNG16 |
| Photo | Selected video frame | Grade tied to the chosen presentation time | Full-resolution sRGB PNG16 |
| Video | Photo | Saved and proposed grades on the same indexed source frame | Rec.709 ProRes HQ with exact source intervals |
| Video | Selected video frame | Same indexed source frame and a saved reference timestamp | Rec.709 ProRes HQ with exact source intervals |

The package capability audit enabled PNG8, PNG16, JPEG and TIFF still input, and SDR H.264, ProRes 422 and ProRes 422 HQ video input. The locally enabled outputs include sRGB PNG16 or JPEG and Rec.709 ProRes HQ or H.264 review. The HEVC probe was unavailable on this build. Product coverage still depends on the release host and customer evaluation. [Capability release checks](tg-071-release-readiness.md#gate-status-and-remaining-acceptance)

The high-depth check repeated on clean `65050bb` uses a 16-bit LZW TIFF with EXIF rotation and four distinct alpha values, a 16-bit PNG, and oppositely rotated 10-bit Rec.709 ProRes 422 and 422 HQ clips. Both fitters retain the TIFF's oriented geometry and alpha in every still output. Video outputs reproduce the 24 source pictures in order with exact intervals and source stereo PCM. The saved video reference is independently identified by its time and the picture code on the selected frame. The app refuses an otherwise supported ProRes reference with an unknown colour profile. [High-depth media verification](development-evidence.md#approved-still-replay-and-high-depth-match-look)

## First implementation slice

Use the packaged `tools/themegrade smoke-reference SOURCE_PHOTO REFERENCE_PHOTO SOURCE_VIDEO REFERENCE_VIDEO` command for the baseline. Add `--enhanced` to export the improved candidates and an additional selected-shot ProRes master. The command applies the candidate through the native grade path, exports through the normal publication path and verifies the saved recipe after reopening the library. Run `tools/themegrade smoke-still-regions` for a protected and paired still fit with byte-identical PNG16 replay.
