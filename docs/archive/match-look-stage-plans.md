# ThemeGrade Match Look stage plans

Planning revision 12 December 2026. See the [product stage plans](../../themegrade-spec/27_STAGE_PLANS.md) and [release gates](../../themegrade-spec/23_RELEASE_GATES.md) for release dependencies.

**13 December proposal.** [Stages 23–26](#colour-managed-import-stages-23-to-26) start with direct iPhone photo import and extend to additional SDR profiles, HDR photo handling and wide-gamut export.

**[Stages 16–22](#lighting-and-camera-stages-16-to-22)** add reviewed subject selection, independent lighting corrections, camera tone controls and a frame-by-frame check. [Local measurements and reproduction](development-evidence.md#lighting-and-camera-stages-16-to-22) separate controlled tests from field acceptance.

**[Stages 13–15](#stages-1315--calibration-across-subjects-and-lighting)** extend the reviewed photo and clip workflow with four paired swatches, optional local contrast, alignment under a small change in viewpoint and a multi-frame shot review. [Verification and remaining limits](development-evidence.md#calibration-stages-13-to-15) distinguish the measured photograph and controlled video from general acceptance.

**[Stage 12](#stage-12--advanced-reference-matching)** adds an optional full-look calibration alongside selective matching. The [engineering results](development-evidence.md#stage-12-advanced-reference-matching) include the same-scene photograph, an unrelated scene check and a clip with existing lighting keys.

Stages 1–5 are implemented. Automated checks have covered all four source/reference pairings, both fitters, still and video region protection, and selected-shot exports on CFR and VFR fixtures. Video comparison now shows the saved grade and candidate on the same indexed frame before applying the match. Stage 6 remains open for customer briefs and full-clip quality evaluation. The broader release checklist also requires distribution and host compatibility evidence. [Verified video review](development-evidence.md#verified-before-and-after-video-match-review) · [Regional checkpoint](development-evidence.md#static-still-protection-and-paired-regions) · [Release audit](../tg-071-release-readiness.md)

**12 December development build.** [Stage 6](#stage-6--verify-customer-acceptance-and-qualify-the-capability) has an offline reviewer and per-direction scoring. [Stages 7–11](#adaptive-lighting-and-camera-inputs) have an opt-in native lighting workflow, separate Log and DNG development, and a repeatable source/reference matrix. The [latest engineering results](development-evidence.md#match-look-stages-6-to-11) cover independent replay of 36 photos and 612 exported video frames. One Ricoh GR III DNG and a motion clip with a controlled lighting change passed additional engineering checks. Camera profile qualification and customer approval remain open. [Local release verification](development-evidence.md#local-release-verification-on-12-december-2026)

## Customer outcome

Import a supported photo or short SDR video, choose a photo or a frame from a reference clip, save an editable grade and export the full-resolution image or video. The creator can specify which parts of the reference look to carry over and which parts of the source to protect. For example, “Use the reference’s cool shadows and soft highlights. Keep the face as it is.” A multi-shot clip should retain a coherent look across cuts and avoid visible colour pumping within shots.

The first delivery uses the bundled offline worker and native renderer. It transfers colour and tone while preserving the original scene and source file. Scene generation, relighting, grain and HDR delivery remain separate work. The optional language planner can later map requests onto the same controls. The first delivery uses explicit controls for intent and protection.

## Reference-first acceptance sequence

The current [Mac workspace](../../themegrade-spec/27_STAGE_PLANS.md#reference-workspace) makes the following sequence available for a local rehearsal. The later checks for delivery and customer preference are still open.

1. **Choose an anchor.** Import the source, then add a photo or select the exact frame in a reference video. For a segment, confirm the primary frame. Pair shows target and result together. Split compares the same source before and after the grade.
2. **Freeze what must stay.** Start from the desired saved appearance. On a still, open Protect and mark skin, a brand colour or a custom rectangle. On a video, draw, save, review and pin the mask for the intended range. Up to four appearance locks preserve the full saved colour under coverage. Include a second person, an adjacent background and a moving logo in tests. Verify the correct person's coverage by inspection.
3. **Define the look.** Start with Full look. Choose Colour for palette and saturation only, or Tone for exposure, contrast, shadow depth and highlight softness. Refine the facets and strength before fitting. Shadow colour is an explicit experiment. Check the exact base at zero and preserve every excluded control at all strengths.
4. **Compare like with like.** If a bright sky, dark border or unrelated object dominates, mark comparable source and reference areas. On a photo the regional proposal changes the source rectangle only. On a clip, choose a reviewed mask, return to Match and mark the reference area. Keep separate controls for the whole frame and the selected region. An [archived test](match-look-archived-engineering.md) found both global fits missed both photos with an unrelated bright band. All nine paired tests were within 0.15 EV. This is an exposure fixture result, independent of customer preference.
5. **Inspect, apply or reject.** Check hue, neutral casts, clipped highlights, visible mask edges and background spill. The histogram and six brightness bands use sampled preview pixels. The optional hex target compares the current mean to a specified sRGB triplet. Neither a matching mean nor the selected preset certifies a match. Compare the proposal with the saved version, apply the preferred result, then decide separately whether to approve or remember it.
6. **Verify the file.** Preserve the primary frame ID, source and reference digests, recipe, facets, strength, region geometry, baseline grade, locks, output profile and codec. Decode the delivered file independently. Compare fully covered pixels at the renderer lock stage, then assess codec error separately. Inspect the first, middle and last frames in each shot plus frames around cuts, occlusions and tracking corrections. Watch the whole clip at source cadence.

### Improvements to the reference controls

The workspace saves up to three photos or frames with their own options. The active item drives the fit. Other references can be selected for another pass. The artist can use 40%, 70% and 100% strength, preview all three proposals for stills, and request the closest eligible approved example in the pinned theme. Only an explicit Remember action contributes a result to theme memory.

The preview diagnostics compare brightness, contrast, saturation and two chroma distributions in sampled sRGB. They flag near-clipping, unusually high saturation, possible casts and weak samples. The skin protection picker compares the chosen area with the same original area. A change of at least six percentage points in any channel’s share of mean RGB prompts review, except for very dark samples. These are visual checks. They do not classify people or certify colour accuracy.


| Priority | Work to add | Evidence needed before enabling by default |
|---|---|---|
| 1 · Colour targets | Save a named brand swatch and its profile, tolerance and sample box with the brief. Provide median and spread, flag out-of-gamut targets and show an overlay for every lock. | Repeat measurements after reload and export on a solid logo, textured print, transparent edge and mixed light. Show uncovered and partially covered pixels separately. Never silently substitute a target for the pinned baseline. |
| 2 · Local control | Add feathered freehand still masks, a coverage preview and a way to narrow the fit to matching material while deciding separately where to apply it. | Test an adjacent face, similar-coloured background and overlapping locks. Require explicit mask confirmation. Keep weak or insufficient samples on the existing grade. |
| 3 · Fine tuning | Extend the still comparison to simultaneous video alternatives. Show changed settings and clipping differences. Calibrate Look already separates colour and tone in the LUT. Keep per-facet strength proposals separate until the proposal contract is versioned. | Fix the candidate budget in advance. Reproduce each proposal after reopen and verify zero strength, excluded controls and protected areas. Compare time to an acceptable edit against the current single-strength flow. |
| 4 · Shot consistency | Extend the reference set with a representative frame per shot and a warning when their colour or exposure disagrees. Keep one explicit target unless the creator approves changes. | Preserve VFR timing, excluded shots and reviewed track boundaries. Use [Stage 7](#stage-7--keep-a-look-through-lighting-changes) for variation inside a shot. |

## Starting point

The current still workflow applied a selected reference facet to a real photo and exported a PNG16. The current video workflow used one frame from a separate reference clip to fit the selected target shot in a native walkthrough. Segment mode can store several reference frames and uses one chosen primary frame for the offline fit. The current global fitter adjusts bounded controls for exposure, warmth/tint, contrast, shadow depth, highlight softness and saturation. It already penalizes clipping and can return the base unchanged. We have evidence of functioning fits on both media types. Visual quality on representative customer briefs remains open. [Still walkthrough](development-evidence.md#native-real-still-walkthrough) · [Video walkthrough](development-evidence.md#native-video-reference-selection-and-application) · [Fitter contract](../../themegrade-spec/05_COLOR_ENGINE.md#7-deterministic-reference-fit-baseline)

## Stage 1 — Reproduce and freeze the baseline

**Build.** Start from the latest `p0-p4` development package. Replay the existing native still-to-still and video-to-video routes in disposable libraries. Apply the candidate and export it through the normal PNG16 or ProRes path. Keep each source, reference and export identifiable by digest. Save the actual fitted export separately from any manually adjusted export. Freeze the current deterministic fitter as the B2 comparator for later evaluation.

**Evidence to exit.** Retain a source, reference and exported result for each route, the current fitter version and options, the decoded output dimensions/profile and the original hashes. For video, record the selected reference frame, target shot range, source PTS and audio disposition. Reopen each project offline and reproduce the saved grade. Establish synthetic transforms with known expected behaviour for regression checks. Gather rights-cleared development examples and define how to collect separate customer examples for the final stage. The replay can start with archived fixtures and does not depend on customer media. [Quality test plan](../../themegrade-spec/14_QUALITY_AND_TEST_PLAN.md) · [Evaluation design](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md)

## Stage 2 — Match any supported source and reference pairing

**Build.** Give still and video projects one reference-selection flow. A reference photo is used directly. A reference video opens a frame picker and records the chosen presentation sample. Use the shared reference selection and fit machinery. Keep the still source scoped to the image and the video source scoped to the selected shot. The first usable feature is **video source + photo reference**, followed by the other three pairings through the same entry point. Show the selected reference, target scope and strength before applying a match.

**Evidence to exit.** From the packaged app, import, fit, apply, reopen and export all four source/reference combinations (photo/photo, photo/video, video/photo, video/video). Verify reference identity, time and orientation using an asymmetric still and indexed variable-frame-rate media. Check unsupported-profile handling, missing originals, cancellation and switching the source or reference mid-fit. Candidate calculation and preview leave the working grade in place until Apply. Application creates a saved version and theme evidence still requires the explicit Remember action. Compare full-resolution output with independent profile, dimensions and time checks. [Data model](../../themegrade-spec/09_DATA_MODEL_AND_STORAGE.md) · [Media and export](../../themegrade-spec/10_MEDIA_AND_EXPORT.md)

## Stage 3 — Improve first-pass colour matching on photos

**Build.** Use the frozen fitter for comparison. Test an intent-aware objective that separates exposure and white-balance differences from the creative colour treatment, so a bright reference sky does not drive every interior toward the same average. Use robust tone and chroma measurements and bounded renderer controls. Add a shadow-colour choice only with an explicit parameter mapping and numerical tests. If the new fitter changes the existing objective or permitted controls, version its contract and record the version and changed parameters with the candidate. Provide a conservative result or keep the current grade when the available evidence is weak. Keep the returned grade editable.

**Evidence to exit.** On declared analytical fixtures, recover a known supported treatment within a tolerance fixed before tuning. Cover neutral patches, mixed scene contents, clipped references, transparency, zero strength and a nonidentity base. Verify that unselected parameter values remain exact and record the impact on clipping. Compare baseline and new full-resolution still exports on development portraits, interiors and outdoor scenes. Record cases where the proposed fit gets closer to the brief and where it fails. Use those results to select the matcher and freeze the settings for held-out evaluation. [Colour engine](../../themegrade-spec/05_COLOR_ENGINE.md) · [Quality test plan](../../themegrade-spec/14_QUALITY_AND_TEST_PLAN.md)

## Stage 4 — Transfer a look selectively and protect the subject

**Build.** Let the creator mark a source subject or background and choose whether to match or preserve that region. Use a user-selected reference region where comparable content matters. Start with manually defined regions on stills. Route protection through the renderer’s pinned appearance-lock contract where supported, and verify still preview, persistence and export end to end before enabling it. On video, accept a manually corrected, reviewed track for the selected range. Where a mask is missing, occluded or unreviewed, surface the affected range and keep the base for that range until the user supplies valid coverage.

**Evidence to exit.** Demonstrate the cool-shadows request on a portrait still and a moving portrait clip. At full mask coverage, confirm that protected pixels match the pinned RGB baseline at the renderer’s lock stage. Verify that a local-only adjustment leaves pixels outside its mask and time range unchanged, and test feathered edges, overlapping masks, moving boundaries and occlusion. Reopen the saved result and render it with its exact reviewed mask. Test that stale or unreviewed revisions cannot enter final export. Use decoded outputs for codec-specific checks. [Masks, cuts and locks](../../themegrade-spec/06_VIDEO_AND_MASKS.md) · [Media and export](../../themegrade-spec/10_MEDIA_AND_EXPORT.md)

## Stage 5 — Adapt one look across a short video

**Build.** Use the chosen reference as an anchor for the selected shots. Fit a small set of valid target frames per shot, using the existing exact frame index and reviewed cut map. Aggregate the samples into one stable set of creative controls per shot, with shot-specific exposure or balance as needed. Reuse the coordinator’s scoped apply and range machinery for the selected shot group. Keep weak or incompatible shots available for individual adjustment. Preserve existing unselected ranges, original time mapping and reviewed protection from Stage 4.

**Evidence to exit.** Apply the same look to a three-shot sequence with different lighting. Test a deliberately excluded shot, a hard cut, a weak sample, and an existing scoped edit. Verify that the fitted controls hold within their shot and sample frames receive the exact intended recipe when rendered in and out of order. Export constant- and variable-frame-rate fixtures with the supported audio path. Check decoded frame intervals, output tags, audio sync, and protected regions against independent expectations. Watch complete representative moving clips at source cadence for flicker, mask-edge movement and colour jumps. Measure fit time and memory on the target Mac against the existing resource budgets. [Video contract](../../themegrade-spec/06_VIDEO_AND_MASKS.md) · [Resource budgets](../../themegrade-spec/12_PERFORMANCE_AND_RENDERING.md)

## Stage 6 — Verify customer acceptance and qualify the capability

**Build.** Use rights-cleared customer source/reference pairs and a brief for each pair that names what to match and what to preserve. Keep source groups, including near-duplicates from the same capture session, together in either development or held-out evaluation. For claims about new customers, hold out entire creators. Freeze the split, sample size, minimum useful improvement and uncertainty rule before the held-out run. Record any limits on coverage. Keep video and photo results separate. Use identical source interpretation, reference, presentation, candidate allowance and edit budget for the baseline and proposed matcher.

**Evidence to exit.** Run blinded, randomized comparisons against the frozen B2 baseline and ask which export is closer to the brief. Record wins, losses, ties, neither, and whether the result is usable. Judge the first result before allowing edits, then measure time and revisions to an acceptable export. Review video at source cadence over the full segment. Report participant and session counts and uncertainty, plus failures by scene type. A media route earns an improved-quality claim only when its held-out results meet the predeclared improvement and uncertainty criteria and its protection, timing, replay and export gates pass. If results are inconclusive, retain the verified baseline for ordinary use and keep the new quality claim open. Publish the supported pairing and format matrix from the exact build, with measured limits. [Evaluation protocol](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md) · [Release evidence](../../themegrade-spec/23_RELEASE_GATES.md)

**Automated preparation.** The blinded pack collects the original, exact sampled reference and both full exports under opaque candidate IDs. It binds the private candidate mapping and prespecified scoring settings before the review. A reviewer roster can freeze balanced left/right assignments and seeded trial order separately for each pseudonym. The scorer records preference, usability and edit follow-up and can estimate uncertainty while grouping repeated ratings and media from one source session or creator. A development rehearsal passed with eight export pairs and 32 synthetic observations. Customer briefs, playback judgments and held-out acceptance remain open. [Preparation and scoring](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)

Use the [offline Mac reviewer](../match-look-review.md) to give each participant only their assigned order. The viewer checks file hashes, requires full playback of the source and both candidates before a video rating, and saves completed trials. The scorer reports the four photo/video directions separately. Set `preference_scope` to `per_route` before packing to evaluate a direction against its own targets. An incomplete direction retains the baseline. The viewer cannot verify attention, calibrated viewing or every displayed frame.

A four-pair archived review set is ready for rehearsal. All pairs are marked development. Keep the private candidate mapping outside the reviewer folder. The next acceptance run needs rights-cleared customer source/reference pairs and independent participants. [Review preparation evidence](development-evidence.md#local-release-verification-on-12-december-2026)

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

Start with an empty output directory. In the study manifest, point the baseline and enhanced fields to the corresponding subdirectories. Keep the shared `case-request.json` in their parent directory. The app writes it after both exports finish and their media identities agree. Each receipt binds the settings, chosen samples and saved worker result. A completed fit that kept its starting grade still supplies an export for review. Add the brief, rights clearance and session grouping through the study protocol. [Study preparation and scoring](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)

### Prepare an editable follow-up

Set `editable_follow_up` to `true` in the single-case request to keep a native project for each method. The app reopens each project with included media and checks the exact working grade and selected reference. It verifies the reopened PNG16 or the video timing and selected decoded frame. The blind review folder still contains the first-pass media and response files. The editable projects and method mapping stay private during that review.

After receiving the first-pass response, prepare only the participant's chosen starter. Open the supplied `starter.themegrade` for the measured edit and include the contents of `starter-receipt.json` as `follow_up.starter_receipt` when reporting the outcome. The scorer checks the receipt against the original judgment, candidate, starting project and edit budget.

```sh
.build/venv/bin/python tools/evaluation/match_look_review.py prepare-follow-up \
  "$STUDY_PACK" "$FIRST_PASS_JSON" --pair-id "$PAIR_ID" --candidate-id "$CANDIDATE_ID" \
  --out "$FOLLOW_UP_FOLDER"
```

## Adaptive lighting and camera inputs

These experimental workflows belong to [TG-077](../../themegrade-spec/27_STAGE_PLANS.md#lighting-and-camera-roadmap). The release dependency on TG-071 remains open. The numbers below belong to Match Look. Each route needs a [versioned capability](../../themegrade-spec/25_ADVANCED_EXTENSIONS.md), fixtures and its own acceptance decision. Stage 7 can use existing SDR footage. Stages 8–10 share input processing and can progress independently of automatic lighting correction.

**Intended workflow.** Open the source and the reference independently. Review the conversion on each side. Choose a photo or one exact video frame as the target, then approve a representative source frame with the desired creative look. For video sources, optionally stabilise exposure and white balance around that approved result. For still sources, use one fit even when the reference is a clip. Preserve the originals and save an editable recipe. Export a rendered SDR photo or movie. RAW output and HDR delivery are outside this plan.

### Stage 7 — Keep a look through lighting changes

**Available locally.** Start with a saved steady match. Choose Match → Adaptive lighting and analyse one uninterrupted shot of 2–10,000 indexed frames. Use an approved track or a stable rectangle. A preview shows the measured proposal against the saved version. The timeline flags a possible flash or flicker when measured brightness reverses by at least 0.10 EV on each side within 125 ms. Inspect the source to distinguish motion and deliberate changes. A lost track, excluded region or unreliable reading needs a new anchor before correction resumes.

**Review safeguards.** A tracked sample needs at least 16 usable pixels and at least 80% of the sampled interior at confidence 0.8 or higher. A patch with a luminance spread above 0.25 stops between quartiles or above 0.50 stops between the 10th and 90th percentiles is unreliable. The same limits apply to channel ratios when balancing white. Unanchored rapid reversals are left out of the correction. For a local subject correction, set a tolerance from 0 to 0.25 stops to leave small changes alone. Compare clipping in the saved and proposed previews. Inspect a changed frame before applying.

The correction for each uninterrupted stretch is solved as one curve, kept as level and straight as the readings allow. **Responsive ↔ Steady** sets how short a change it follows. Applying saves ordinary keyframes where that curve bends, with holds or straight ramps between. Reopen and export replay the saved correction independently of seek order. Analysis choices such as anchors and exclusions are editable during review. Reanalyse to change them after applying. Whole-frame adaptation retains the creative grade and pins. Subject correction uses an approved mask and a lighting layer before the creative operations and LUT. The editor refuses conflicting masks or keys. A separate background patch can drive the global correction while a compensated layer adjusts the subject.

**7a · Exposure first.** Start with one uninterrupted SDR shot, a known neutral patch and an approved anchor frame. Freeze the reference-derived creative grade. Estimate only the change in illumination relative to the anchor and compensate before that grade. Compare **Fixed per shot** with **Adapt exposure** on the same frames. Default to fixed. Offer strength, a maximum correction in stops, additional anchors and ranges marked **Keep lighting**. Show where correction hit a limit or was skipped. Allow rejection and undo.

**7b · White balance.** Make this a separate opt-in control. Use a reviewed neutral or stable material to estimate changes in channel balance. Retain the approved warm or cool cast. Flag competing light sources and weak samples. Test a daylight-to-interior move, a deliberate warm sunset, a flash, a fade and a pan past a bright window under constant light. A change in framing alone should produce no correction.

**7c · Subject priority.** Let the creator select a reviewed track for a face, product or neutral area. Show separately where lighting is measured and where it is corrected. Compare a subject and background under different lights. Offer a local correction when a global one would spoil the background. Keep a pinned region at its saved appearance for each frame, including any original brightness changes. To stabilise that subject instead, require an explicit switch to a reviewed target and tolerance, then allow the creator to pin the approved result. Never weaken an existing pin automatically.

**Playback and editing.** Analyse offline in source presentation time, smooth within reviewed shots and limit the rate of correction per second. Reset at cuts. Split at excluded ranges, occlusions and unreliable tracks. Keep the base grade there and flag the interval for review. Avoid interpolating across gaps. Preview an editable curve and the affected frames. Preserve existing animation by skipping conflicting ranges. Invalidate the proposal if its source, reference, base grade, cut map, anchors or mask review changes.

**Render order.** For the SDR experiment, decode or develop each input through its approved technical conversion and any required scene-to-display tone mapping. In display-linear Rec.709, apply the source lighting correction before the fixed creative controls, optional global LUT and local edits. Restore appearance locks, then clamp and encode. A future scene-linear correction needs its own contract.

Compile the approved result to complete hold or linear keys at indexed times only when the [video contract](../../themegrade-spec/06_VIDEO_AND_MASKS.md) can represent it exactly. Compare against the explicit pipeline with a non-zero creative exposure, a nonlinear tone curve and LUT. Preserve all unrelated operations and samples outside the range. Use a versioned correction layer if the operations cannot be combined exactly. Rendering a frame must never depend on which frame played last.

**First experiment and exit tests.** Compare Stage 5 and Stage 7a at full strength on a neutral patch at linear luminance 0.18. Use the first frame as the anchor. Hold at zero, ramp down to −1 EV, hold, ramp up to +1 EV, hold, ramp back to zero and hold again. Use two seconds for each hold and four for each linear ramp in EV. Keep the scene unclipped and allow at least one stop of correction in each direction. At every indexed frame calculate `errorEV = log2(median corrected patch luminance / 0.18)` before the creative grade. A fixed match anchored at zero will retain the input's ±1 EV plateau errors.

| Proposed gate | Passing result |
|---|---|
| Coverage and accuracy | Include every frame, even skipped ones. Require full coverage on this clean fixture. The 95th percentile absolute error on each ramp must be ≤ 0.15 EV. |
| Bias and flicker | Require absolute mean error ≤ 0.05 EV and standard deviation ≤ 0.03 EV on each plateau separately. |
| False correction | An unchanged control and a constant-light pan with the same reviewed patch receive zero correction. |

The [offline Stage 7a experiment](development-evidence.md#controlled-exposure-experiment) passed these engineering targets on the controlled fixtures. It uses a supplied patch and a known anchor. The [native tests](development-evidence.md#native-lighting-and-camera-integration) now exercise two 480-frame ProRes charts and a tracked patch. Freeze separate tolerances for real skin and product colour, recovery time, overshoot and clipping before tuning on camera footage.

Verify zero strength, excluded intervals and pins against the saved version. Compare real sun-to-shade footage and deliberate changes against the fixed grade over full playback. Assess motion-aligned colour drift, visible flicker, edge spill and recovery time. Repeat with cuts, irregular frame spacing, different analysis chunk sizes, shuffled seeks, cold caches, reopen and decoded export. Keep picture intervals and audio sync. Use the [evaluation protocol](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md) and report failures by lighting condition.

### Stage 8 — Interpret Log photos and video

**Available locally.** Choose Import → Develop Camera Media for either role. Supply a matching full-range technical cube and explicitly confirm the curve and gamut. The choices are S-Log3 with S-Gamut3.Cine, V-Log with V-Gamut, F-Log with F-Gamut and Log C3 with ALEXA Wide Gamut 3. The app can check file structure and hashes. It cannot establish that a cube matches a camera. Still codes must be carried by supported sRGB-tagged media and movie codes by a supported Rec.709 wrapper. Use a technical transformation designed for the stated input range and target display. Confirm the movie’s container range. A conflicting selection stops development. A known developed file is rejected if its bytes match an existing local or adjacent record. A cube already associated with another profile in the same library triggers a conflict. Unknown standalone files and unlabeled cubes still need independent verification. Use standard import for a previously normalised file.

**To qualify.** Test one documented camera curve and gamut at a time. For a Log-encoded still and a Log clip, verify file encoding, range, bit depth, metadata and any baked-in conversion independently. Show the detected profile and the normalised preview. Require confirmation of a supported interpretation when metadata conflicts. Reject an unknown profile. Flat appearance alone cannot identify Log.

Apply the pinned technical transform exactly once before matching. Prove chart, exposure sweep, skin, saturated patch and highlight agreement with an independent rendering. Test wrong gamut, wrong range, double conversion and a missing transform. A validated video path gives no evidence for the still path.

### Stage 9 — Develop RAW photos

**Available locally.** Core Image develops a compatible mosaiced DNG with as-shot balance and an exposure adjustment up to ±3 EV to an sRGB PNG16. The app checks calibration data, decoder support and oriented resolution. A technical record binds original, sensor layout, calibration, processing settings and rendition digests. Its decoder fingerprint covers the reported OS and framework versions, algorithm and decoder identifier. It cannot attest to the framework binaries. Check the preview before approval. The project replays from the verified rendition. Retain the camera original and development record for future redevelopment.

**To qualify.** Start with one named camera and file family. Record the decoder build and settings, black and white levels, demosaic where needed, white balance, exposure, colour matrices, highlight handling and orientation. Distinguish mosaiced data from already developed or linear inputs. Let the creator approve the developed view of a RAW reference or supply a finished rendition of the look they want.

Verify a chart, a real portrait, high contrast and a saturated logo against an independently approved development. Check orientation, clipped channels, missing metadata, proxy versus full resolution, offline replay and decoder changes. Reopen with the original development settings or explain which dependency is missing.

### Stage 10 — Develop RAW video

**Available locally.** A silent CinemaDNG folder needs a continuous, consistently padded numeric sequence with matching sensor settings. Confirm 24, 25, 30, 48, 50 or 60 fps. The result is a Rec.709 ProRes 422 HQ movie. Missing frames, changed camera calibration, inconsistent metadata and extra files prevent admission. A recorded cadence must match the selected rate. Progress counts full frames. Cancellation removes the partial rendition. This path does not decode proprietary RAW movies, infer cadence or synchronise separate audio.

**To qualify.** Test one camera, recording format and licensed decoder combination at a time. Verify sensor interpretation and per-frame metadata before enabling this route. Ordinary ProRes support and RAW photo support cannot establish RAW video capability. Check that camera white balance or exposure changes are accounted for only once when Stage 7 is enabled.

Prove the chosen reference frame, random seeks and sequential renders agree. Test metadata transitions, missing samples, audio, variable timing where supported, cancelled jobs, cache eviction and full-resolution export. Measure decode time, memory, storage and UI responsiveness against the [Mac budgets](../../themegrade-spec/12_PERFORMANCE_AND_RENDERING.md). Bound background work and label proxy previews. A proxy must never silently replace the master.

### Stage 11 — Qualify mixed sources and references

**12 December result.** All 36 cells completed a fit, saved-grade check and export with both local matchers. The camera routes used generated fixtures and explicit development. All 72 files passed technical checks. The next decision for each camera route is whether a named camera profile agrees with an independent rendering and a creator’s approved reference.

**Inspect a pair.** In Develop Camera Media choose Reference and leave Keep existing references on to add the new look. The limit is three. In Match use Inspect Match Inputs to check the source and active target, viewing profiles, chosen reference sample and technical identities. Approved camera records travel with the individual asset in a project bundle. A normal SDR import with identical pixels has its own interpretation. Older imports have no retroactive record. Keep the original and cube for redevelopment.

**Check a build.** The [decoded replay test](development-evidence.md#match-look-stages-6-to-11) checks each saved grade against the decoded output. It measures the controlled Log transform separately on both inputs and checks exact sample times and saved video reference pixels. A correct replay says nothing about whether a viewer prefers the grade. Treat each photo/video direction in Stage 6 as an aggregate unless the study is restricted to a specific camera combination.

Rows are sources and columns are references. **SDR** means a standard developed input. **D** marks development evidence for the existing examples below. Numbers identify the development stages each camera route depends on. [Matrix evidence](development-evidence.md#native-lighting-and-camera-integration) reports fixture outcomes separately from camera qualification. A video reference always uses the chosen frame. Stage 7 adds an independent test only when adaptive correction is requested on a video source.

| Source ↓ / Reference → | SDR photo | SDR video | Log photo | Log video | RAW photo | RAW video |
|---|---|---|---|---|---|---|
| SDR photo | D | D | 8 | 8 | 9 | 10 |
| SDR video | D | D | 8 | 8 | 9 | 10 |
| Log photo | 8 | 8 | 8 | 8 | 8 + 9 | 8 + 10 |
| Log video | 8 | 8 | 8 | 8 | 8 + 9 | 8 + 10 |
| RAW photo | 9 | 9 | 8 + 9 | 8 + 9 | 9 | 9 + 10 |
| RAW video | 10 | 10 | 8 + 10 | 8 + 10 | 9 + 10 | 10 |

Qualify each direction separately as its dependencies pass. Preserve both source identities, the selected presentation sample, per-input transform and decoder hashes, and the approved viewing conditions. Bring both sides into the same declared comparison space. Reuse only the creative look in themes. Keep camera conversion, timing and masks attached to their own media. A static LUT cannot carry changing corrections or region protection.

Before tuning each route, freeze an independent chart rendering, measurement space, exposure and colour error limits, permitted clipping and proxy-to-master tolerances. Test the source with a trusted SDR reference and the reference with a trusted SDR source before combining the two. A shared conversion error could otherwise cancel out.

Check the approved look against skin, brand swatches and selected regions through preview, reopen and decoded export. Report clipping, gamut loss and protection errors separately from codec error. Repeat the [Stage 6 evaluation](#stage-6--verify-customer-acceptance-and-qualify-the-capability) on rights-cleared examples before a quality claim. Show supported combinations individually. If an input cannot be interpreted, stop and offer a supported, correctly tagged SDR rendition.

### Failure cases to prioritise

| What can go wrong | Improvement and deciding check |
|---|---|
| A bright sky dominates a small subject. | Suggest matching corresponding material and preview the sampled area. Repeat the [bright-band test](match-look-archived-engineering.md#when-the-source-and-reference-share-a-region) and include deliberately mismatched selections that must trigger review. |
| A moving camera, flash or sunset looks like unwanted drift. | Compare fixed and adapted playback. Keep intentional lighting and flag uncertain intervals. Reject pumping or a visible correction across a cut. |
| A skin lock follows the original light. A logo’s mean colour hides discoloured edges. | Distinguish preserving each frame from stabilising a target. Inspect coverage, colour spread and edges on a moving face and a textured logo. |
| The source has clipped highlights, crushed shadows or mixed light. | Show lost detail and residual colour differences. Bound the adjustment and retain the base where evidence is inadequate. Never promise identical appearance under every light. |
| An incorrect camera profile or a changed RAW decoder alters the look. | Verify the conversion preview and pinned dependencies on reopen. Block ambiguous or unreproducible renders. |
| Expensive decoding stalls editing or a stale proxy misleads the creator. | Cancel obsolete work, key caches by development settings and compare proxy and master on the same frame. Measure peak resource use during scrubbing and export. |

## Verified development formats

The `7199511` package ran both fitters on all four combinations below. Each receipt recorded the same clean package build and worker. The still fixtures were tagged sRGB JPEGs. The clips were progressive SDR Rec.709 video. The detailed media contract describes the validated input constraints. [Development evidence](development-evidence.md#saved-video-examples-and-match-look-study-analysis) · [Media formats and limits](../../themegrade-spec/10_MEDIA_AND_EXPORT.md)

| Source | Reference | Before applying | Verified full output |
|---|---|---|---|
| Photo | Photo | Reference-driven grade on the source image | Full-resolution sRGB PNG16 |
| Photo | Selected video frame | Grade tied to the chosen presentation time | Full-resolution sRGB PNG16 |
| Video | Photo | Saved and proposed grades on the same indexed source frame | Rec.709 ProRes HQ with exact source intervals |
| Video | Selected video frame | Same indexed source frame and a saved reference timestamp | Rec.709 ProRes HQ with exact source intervals |

The package capability audit enabled PNG8, PNG16, JPEG and TIFF still input, and SDR H.264, ProRes 422 and ProRes 422 HQ video input. The locally enabled outputs include sRGB PNG16 or JPEG and Rec.709 ProRes HQ or H.264 review. The HEVC probe was unavailable on this build. Product coverage still depends on the release host and customer evaluation. [Capability release checks](../tg-071-release-readiness.md#gate-status-and-remaining-acceptance)

The high-depth check repeated on clean `65050bb` uses a 16-bit LZW TIFF with EXIF rotation and four distinct alpha values, a 16-bit PNG, and oppositely rotated 10-bit Rec.709 ProRes 422 and 422 HQ clips. Both fitters retain the TIFF's oriented geometry and alpha in every still output. Video outputs reproduce the 24 source pictures in order with exact intervals and source stereo PCM. The saved video reference is independently identified by its time and the picture code on the selected frame. The app refuses an otherwise supported ProRes reference with an unknown colour profile. [High-depth media verification](development-evidence.md#approved-still-replay-and-high-depth-match-look)

## First implementation slice

Use the packaged `tools/themegrade smoke-reference SOURCE_PHOTO REFERENCE_PHOTO SOURCE_VIDEO REFERENCE_VIDEO` command for the baseline. Add `--enhanced` to export the improved candidates and an additional selected-shot ProRes master. The command applies the candidate through the native grade path, exports through the normal publication path and verifies the saved recipe after reopening the library. Run `tools/themegrade smoke-still-regions` for a protected and paired still fit with byte-identical PNG16 replay.

## Stage 12 — Advanced reference matching

**Decision, 12 December.** The original enhanced fit darkened the supplied photograph but missed the teal mountain. The independent, manually aligned 33³ colour table reached a median ΔE76 of 2.77 on withheld areas of this same scene. Provide a separate full-look action in Match. Keep the existing selective controls, saved grades, manual protection and the two study fitters available. The new action must earn its own evidence before any default changes.

| Gate | Behaviour to prove | Acceptance check |
| --- | --- | --- |
| 12A | Infer overlapping content, ignore unreliable colour pairs and fit a regularised 3D LUT on-device. | On the private mountain pair, recover the horizontal displacement without hints. At full strength, target median ΔE76 at most 3.5 against 11.02 for the enhanced fit. Use the original overlap and exclusion rectangles and withhold 32 px tiles where (column + 2 × row) mod 5 equals zero. The tolerance allows less than one additional unit over the custom fit. Check independent translated fixtures too. |
| 12B | Distinguish differences in scene content from a change in grade. | Reject ambiguous alignment and flat evidence. Offer a clearly labelled tonal palette estimate for unrelated scenes. Exercise different layouts, neutrality and extreme tones without inferring visual preference. |
| 12C | Keep control of the look. | Preview saved grade, result and active target. Allow independent tone and colour amounts, skin-colour retention and a user-selected colour. Existing region locks remain authoritative. A cancelled or stale preview must leave the working grade untouched. |
| 12D | Reuse the result across frames and sessions. | Save the reviewed table as a normal grade with its digest and vertices. Reopen it and reproduce the export. Fit an exact indexed video frame to one clip-wide table, leaving lighting keyframes and masks in place. Verify video persistence and rendering. |
| 12E | Check the native interface and package. | Open Match with the example pair, inspect the review sheet at its normal size, vary protection, apply and reopen. Capture the labelled review and actual exported pixels in local evidence. Run native regressions and verify the local tracking package. |

The Stage 12 implementation handled integer translation and a single area reduction of the larger preview when aspect ratios agree. It declines ambiguous geometry and allows an explicit tonal palette estimate. A global LUT cannot recreate local sharpening, replace text or recover clipped colours. Keep full-clip natural-lighting review, skin judgments across diverse people, unrelated creator-approved pairs and camera qualification in the Stage 6–11 gates. No personal media belongs in the repository.

## Stages 13–15 — Calibration across subjects and lighting

**Implementation contract, 12 December 2026.** Keep Stage 12's global-only, one-frame action as the control. Do not use a customer's image in fixtures. The following checks determine what is safe to enable in the development app.

| Gate | User outcome | Acceptance |
| --- | --- | --- |
| 13 | Guide up to four source colours independently in Calibrate Look. | Verify disjoint and overlapping shades, order independence, conflicting pairs, protection priority, removal and a valid saved table. Keep the photo experiment within its prior 3.5 ΔE76 bound with guides disabled. |
| 14 | Transfer fine contrast after colour matching. | Estimate from matching texture, make strength reviewable, bound noise and edges, preserve alpha and locks, replay on full frames and after project transfer. Prevent a standalone cube claiming to contain spatial detail. Old LUTs and grades must retain their original bytes and rendering. |
| 15A | Recognise an additional viewpoint of the same scene. | Detect controlled fractional movement, rotation and perspective using verified overlap. Reject unrelated pictures and ambiguous geometry. Preserve the integer and downsample routes. |
| 15B | Review more than one frame before calibrating a clip. | Use indexed samples and a stable measurement area to judge light. Preserve cuts and existing edits or explicitly refuse unsafe combinations. Check saved grades, cancellation, stale reviews, timestamp preservation and a controlled change in illumination. |

Test the Mac interface with an imported still and with indexed video. Inspect controls and comparisons at normal desktop size. Repeat the native and worker suites, package verification and application smoke workflows. Treat controlled engineering results, natural-light footage, human colour preference and external distribution as separate evidence.

### Decisions and limits

* **13 · Colour guides.** Sample the input before the fitted table, then the active target. Confirm each new pair to preview up to four source and target colours. A protection or region lock takes precedence. Near-identical source shades with incompatible targets need separate local treatment. Saved grades contain the resulting table and strength. The individual guides are editing-session controls.
* **14 · Local contrast.** Keep the colour-only result as the default. Compare the optional texture estimate on corresponding training blocks. Manual band gains overlap smoothly. A versioned manifest stores the parameters with the colour table for whole-frame rendering. A rendered export keeps texture. Removing detail enables selective fitting and colour-only LUT delivery without losing the colour fit.
* **15A · Alignment.** Accept a projective alignment only with enough distributed, corresponding detail. Keep the source framing. Fall back to the tonal palette on ambiguity. Large parallax, subject movement, graphics, retouching and recovered highlights are outside a global grade.
* **15B · Video.** Review two to five exact samples from one shot. Use a shared table and one optional contrast pass. Measure a stable patch or an approved track for exposure or balance. Analyse every intervening sample and bound corrections to the chosen interval. Detect or mark cuts first. A correction that would override saved timing requires a different selection. Recheck every frame after changing the mix.

Remaining acceptance covers unrelated photos with creator-provided targets, motion and natural lighting, different cameras and noise levels, a VoiceOver pass and public distribution. The development results do not establish an exact match under arbitrary lighting.

## Lighting and camera stages 16 to 22

| Stage | User action | Acceptance check |
| --- | --- | --- |
| 16 · Before the look | Adjust light on a tracked subject before the creative grade. | Compare CPU and Metal with a nonlinear LUT and spatial contrast. Preserve old recipe bytes, lock order and replay. |
| 17 · Subject selection | Offer on-device face and person boxes and let the editor review the track. | Reject stale selections. Support manual correction, no detection and cancelled review. Never approve a suggestion automatically. |
| 18 · Mixed lighting | Measure one approved subject and a separate stationary background patch. | Avoid double correction and pause both readings on overlap, occlusion or weak evidence. Inspect both traces. |
| 19 · Temporal smoothing | Adjust steadiness and subject tolerance over presentation time. Stage N16 of the [next stage plans](../next-stage-plans.md#n16--steady-light-as-one-problem) replaced the moving average with one solved curve. | Check irregular timing, flashes, cuts, excluded ranges and anchors. Replay saved keys in any seek order. |
| 20 · Camera latitude | Offer highlight roll-off and shadow lift during development. | Check DNG, CinemaDNG, Log and SDR inputs. Preserve originals and zero settings. Compare clipping and noise. |
| 21 · Colour drift | Check every frame of a chosen shot against a reference, paused frame or stable area on demand. | Report colour, stops, clipping and unverified frames. Support cancellation, navigation and invalidation. |
| 22 · Field checks | Measure a separate patch before and after adaptation using a fixed creative table. | Require declared thresholds and coverage. Record controlled runs separately from unmodified natural-light footage and reviewer decisions. |

The local build covers the first six stages and the repeatable measurement tool for Stage 22. The [evidence record](development-evidence.md#lighting-and-camera-stages-16-to-22) includes an inconclusive full-strength run. For field acceptance use unmodified footage of a person moving between shade and sunlight, mixed indoor light, a deliberate fade and an occlusion. Identify the reference, protected colour, meter, independent test area and thresholds before viewing results. Check skin, logo edges, moving shadows and noise at normal playback speed. Record a reviewer decision per shot and retain failed or unverified runs.

A detected rectangle can include background. Correct the shape and inspect it through motion before approving. A single reference does not establish how much exposure change is intentional. An aligned comparison needs visible common detail. For unrelated scenes use a representative graded frame or an independent patch to check consistency. Neither check establishes artistic similarity.

## Colour-managed import stages 23 to 26

Proposed 13 December 2026. The immediate goal is to select a supported iPhone original in **Import Still** or **Match → Photo** and use it without a separate conversion. Apply the same input interpretation to both roles. The existing still importer checks the container and admits a narrow set of sRGB stills. HEIC is a file format. Display P3 is a colour space. HDR describes the range of brightness. A file can involve all three, so inspect them independently and explain which one limits import.

| Stage | Initial scope | Acceptance |
| --- | --- | --- |
| 23 · iPhone SDR photos | Open correctly tagged Display P3 JPEG, PNG and supported TIFF. Add single-photo HEIC with verified SDR sRGB or Display P3 metadata. Convert automatically on import and show the source profile and SDR conversion in **Inspect Match Inputs**. | Try an untouched iPhone HEIC and a P3 JPEG as both the source and the reference. Test tagged sRGB HEIC, rotated portrait orientation, the supported sample depths and transparent PNG. Save, reopen, transfer and export a tagged sRGB PNG16. |
| 24 · Additional SDR profiles | Support Adobe RGB (1998), then qualify ProPhoto RGB under the same policy. Detect from the embedded ICC profile and decoded colour space. Extend to other RGB ICC profiles once their interpretation and conversion can be verified. | Cross-check an independent ICC reference. Verify white-point adaptation for ProPhoto, neutral greys, familiar skin and a brand swatch. Exercise invalid or conflicting tags, unsupported channel models and profile identity. |
| 25 · iPhone HDR photos | For an auxiliary gain map, use a verified SDR base where provided and identify it in the inspector. For alternate HDR layouts, qualify an explicit HDR-to-SDR rendition with preview and highlight handling. Keep the original HDR file available. | Cover real gain-map examples and a tagged HDR-only photo on the supported macOS versions. Test highlight detail, bright saturated colours, missing metadata and compatible reopens. Offer the SDR route only when the base or conversion is verified. iPhone HDR video and Apple ProRAW need separate format qualification. |
| 26 · Wide-gamut editing and export | Evaluate an opt-in working space that retains P3 colours through grading, reference fitting, preview, protection and export. Keep sRGB output available. Qualify ICC-tagged P3 still export from that pipeline. | Demonstrate a P3-only colour that survives import, fitting, save, reopen and export within a declared tolerance. Verify display-managed preview on a wide-gamut Mac. Test masks, LUT interpretation and the legacy sRGB path. |

**Implementation order, 13 December.** Stages 23 and 25 have a shared photo import route. A supported gain-map file can use its SDR rendition. Tagged PQ and HLG stills without an SDR base use automatic tone mapping on macOS 15 or later and can be reviewed in the normal viewer. The app saves a tagged sRGB PNG16 in managed storage and records the original digest and conversion in **Inspect Match Inputs**. Keep the original for later HDR or wide-gamut editing. [Local development evidence](development-evidence.md#iphone-photo-import) covers the packaged import and export checks. Stage 24 and Stage 26 remain planned. Testing on a physical Mac running macOS 14 and acceptance with untouched iPhone captures remain open.

### Input conversion and project data

* Start at the still import boundary. Identify the colour space using trusted ICC data or supported container colour metadata. Use the decoded source colour space and a colour-managed transform, with conversion policy and rendering intent pinned for repeatable results. Profile names alone are insufficient. Keep the current sRGB reference fitter, grade engine and exports for Stages 23–25. This keeps the first fix focused. Some saturated P3 colours will need mapping into sRGB along that route.
* Preserve the original bytes and retain a digest-bound record of the detected profile, transform version and SDR/HDR treatment. Reuse the developed-media workflow for an sRGB rendition where needed. Keep that rendition or its verified replay inputs with portable projects so preview, reopen and export use identical colour interpretation. Keep old sRGB projects compatible.
* Use an explicit confirmation for the existing untagged JPEG route. For missing, conflicting or unreadable metadata on new routes, show a format-, profile- or HDR-specific message with the next supported action. Avoid treating unknown input as sRGB. Keep original media untouched and process on the Mac.
* Extend file-picker admission, media capability checks and source/reference inspection as part of the same vertical slice. Qualify conversion against independently generated reference swatches, including skin, neutrals and brand colours inside the destination gamut. Record the agreed colour tolerance before evaluation and assess out-of-gamut patches separately. Check dimensions, orientation, transparency and exported profile tags. An existing sRGB fixture should retain its verified pixels and archived projects should replay as before.

Apple documents [Display P3](https://developer.apple.com/documentation/coregraphics/cgcolorspace/displayp3) separately from transfer variants. Its [ColorSync overview](https://developer.apple.com/documentation/colorsync) describes ICC-based conversion. Its [HDR image session](https://developer.apple.com/videos/play/wwdc2024/10177/) distinguishes gain-map images and HDR representations, including an SDR base where available. Check actual ImageIO metadata and availability on the oldest supported macOS release before enabling each route.

**First implementation.** Ship Stage 23 as a local build after the source and reference workflows pass on the supported macOS baseline and a current Mac. If no real iPhone sample is available, proceed with the generated fixtures and keep real-device acceptance open. All four stages are proposed. The current packaged app precedes them.
