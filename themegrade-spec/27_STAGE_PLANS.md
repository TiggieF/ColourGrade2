# ThemeGrade — Stage Plans and Acceptance Evidence

Planning baseline 1.1.0, 25 November 2026. Updated 12 December 2026. The [reference workspace](#reference-workspace) is available in the local `p0-p4` app. Continue with [real lighting and camera qualification](#lighting-and-camera-roadmap) and [presentation measurements](#a3-keep-media-work-off-the-main-thread). For a fresh implementation, start at [P0](#p0--prove-offline-replay).

[16_IMPLEMENTATION_BACKLOG.md](16_IMPLEMENTATION_BACKLOG.md) owns task dependencies and [23_RELEASE_GATES.md](23_RELEASE_GATES.md) owns phase exits. A task can start as soon as its own dependencies are verified, even while a sibling slice is open. The same test can provide evidence for multiple slices when the build, configuration and subcase match.

## Problem statement

A creator needs to grade a still or short video against a visual direction, refine the grade without losing prior work, reuse approved choices within a theme and return predictable media to the editor. The application has to preserve original media, exact settings and the distinction between an accepted grade and a preference for future work. The backlog already defines the technical pieces. Each stage below ties those pieces to an observable outcome, failure case and evidence record.

## Solution

Build one path from source to pinned recipe and offline replay first. Expand that path to stills, then exact-time video and optional language assistance, then reviewed local control and preference evaluation, then a distributable app and editor exchange. Give each path a normal entry point and a durable result that a reviewer can independently verify. Later host wrappers share the renderer, recipe and dependency contracts.

## User stories

1. As a new creator, I want to start with a generated still, so that I can see the grading workflow before providing footage or credentials. (`P0-C`)
2. As an editor, I want an adjustment to survive a restart, so that I can return to the same grade. (`P0-C`)
3. As a photographer, I want the app to honour a supported colour profile and orientation, so that my starting image looks as intended. (`P1-A`)
4. As a photographer, I want a clear profile issue and a way to choose a verified interpretation, so that I can repair an uncertain import. (`P1-A`)
5. As a creator, I want to compare original and result under the same view conditions, so that I can judge the edit. (`P1-A`)
6. As a colourist, I want to cancel a draft and reopen old versions, so that I can try changes without losing accepted work. (`P1-A`)
7. As a creator, I want to select only the facets I like in a reference, so that I can retain the other controls from my base. (`P1-C`)
8. As a creator, I want to choose, approve or remember a result explicitly, so that browsing and local decisions stay under my control. (`P1-B`, `P1-C`)
9. As a colourist with several looks, I want each theme to retrieve its own approved examples, so that one look does not drift into another. (`P1-B`)
10. As a creator, I want to replay a saved outcome or adapt its aesthetic to new material, so that I can choose between exact reproduction and a new grade. (`P1-C`)
11. As a reviewer, I want equal preference, neither and keep-current actions, so that the app records the judgment I intended. (`P1-C`)
12. As a keyboard or VoiceOver user, I want to grade and compare through named controls, so that the workflow is accessible without pointing. (`P1-E`)
13. As a creator, I want a graded still or compatible LUT, so that I can use the work outside the app. (`P1-D`)
14. As a video editor, I want to scrub exact source frames and correct cut suggestions, so that grades apply to the intended intervals. (`P2-A`)
15. As a reel editor, I want to match exposure across a reviewed scene group, so that footage stays coherent while each shot keeps its own mapping. (`P2-A`)
16. As a creator, I want an optional planner to show a real recipe diff and ask about ambiguous targets, so that I can validate its interpretation. (`P2-B`)
17. As a privacy-conscious creator, I want to see what a configured provider receives and switch to local work, so that I control the transfer of media derivatives. (`P2-B`)
18. As an editor, I want to export a frozen version with exact timing and compatible audio, so that I can keep editing while that version renders. (`P2-C`)
19. As a creator, I want to move a project or relink exact originals, so that I can recover it away from the original cache. (`P2-D`)
20. As a theme owner, I want to see and revoke evidence and pin a prior theme, so that I can correct a mistaken teaching action. (`P2-D`)
21. As a colourist, I want to correct a tracked region and review its uncertain frames, so that I can apply a local grade to moving footage. (`P3-A`)
22. As a colourist, I want to lock a region to a specific baseline grade, so that changes elsewhere preserve its appearance. (`P3-B`)
23. As a theme owner, I want preference ranking to activate only after validation, so that sparse or unsuitable comparisons leave a usable baseline. (`P3-C`)
24. As a Final Cut editor, I want a supported cuts-only timeline returned as a duplicate with graded replacements, so that I can continue finishing safely. (`P4-A`)
25. As a Resolve editor, I want to verify rendered media and compatible LUTs in my host, so that I can finish there using a known delivery path. (`P4-B`)
26. As a Mac user, I want to install and reopen a project on a clean system, so that local grading and replay work with the shipped runtime. (`P4-D`)
27. As a host editor, I want an editable effect to reopen and render consistently, so that host request order and proxy mode do not change the approved result. (`P5-A`, `P5-B`)

## Implementation and testing decisions

- The native coordinator command surface is the seam for stateful flows. Drive import, comparison, feedback, jobs and export through real entry points using a temporary content store and the bundled database. Inject faults at the job, I/O or provider boundary. Assert visible state and durable receipts, pointers, revisions and artifacts.
- The stable C ABI and render CLI are the seam for deterministic pixels. Use independent analytic expectations and fixtures from [19_REFERENCE_FIXTURES.md](19_REFERENCE_FIXTURES.md). Compare CPU and Metal at the same processing stage. Assess encoded output through decode/reopen checks with the codec's own tolerances.
- The native app is the seam for minimum-window behaviour, keyboard navigation, VoiceOver, chosen profiles, cancellation and real import/export. Use the actual host application for Final Cut, Resolve and plugin gates. Record automation and human inspection independently when both are used.
- Use recorded planner fixtures for deterministic orchestration and controlled HTTP replies for the native cloud adapter. Treat live vision/tool capability, aesthetics and personalization benefit as different results that require their own tests.
- [28_SETTINGS_CATALOGUE.md](28_SETTINGS_CATALOGUE.md) specifies setting ownership and visibility. Freeze values at their owning boundary. A future preference applies when the next eligible context or export snapshot is created.
- Every slice yields at least one observable proof. Save the exact command or manual sequence, build identifier, environment, fixture/dependency digests, case results and paths to safe evidence. Use the task record in 16 and the gate report in 23. Record `skipped_with_reason` for any check that could not run. Tests listed under a slice are focal cases. Run all applicable cases from [14_QUALITY_AND_TEST_PLAN.md](14_QUALITY_AND_TEST_PLAN.md) at its phase gate.

## Stage map

The [next stage plans](../docs/next-stage-plans.md) cover release cleanup, crash-safe edits, usability, batch grading, theme sharing, suggested protection and an Apple Photos extension. The [Match Look stage plans](../docs/archive/match-look-stage-plans.md) cover reference matching and customer validation. Stages 1–5 have development implementations. Stage 6 still needs rights-cleared briefs, full-clip review and blinded judgments. [Stages 7–11](#lighting-and-camera-roadmap) have local experiments under TG-077.

| Stage | Start and parallel opportunities | Demo and exit |
|---|---|---|
| P0 | TG-000, then TG-001/002. Start CPU, storage and transport branches at their verified task frontier. | Real generated still, immutable saved recipe and offline reopen on Mac. TG-013 / G-P0. |
| P1 | Enter after TG-013. Theme bootstrap can begin before full preview, then joins history/feedback. | Import, compare, approve, remember, reopen and export a still. TG-029 / G-P1. |
| P2 | Enter after TG-029. Once video import is verified, audio is its own branch. | Grade a short clip, compare a scoped revision and export an exact pinned version. TG-046 / G-P2. |
| P3 | Local work starts after TG-046. Ranker eligibility/solver may start earlier once TG-021 and TG-022 pass. | Reviewed moving mask, lock proof, sound preference eligibility and honest evaluation. TG-058 / G-P3. |
| P4 | XML parse/mapping can start after TG-046. Replacement rendering also needs TG-049. Full release needs TG-058 and the distribution evidence. | Certified Final Cut return, Resolve file/LUT check and clean Mac release install. TG-071 / G-P4. |
| P5 | **Deferred.** FxPlug and OFX independently become eligible after TG-071. | Per-wrapper native host proof. TG-076 / G-P5. |
| R | After TG-071 and any task-specific dependency. | An independently validated capability contract for the chosen extension. |

## Reference workspace

The reference guides the look. The creator decides where the image may change. Use a photo or one chosen video frame as the target. Keep the saved grade visible for review and let the creator reject a match. Keep explicit theme feedback separate from Apply and export.

| Stage | Product coverage and state | Demonstration and exit evidence |
|---|---|---|
| W1 · Find and compare | P1-A, P2-A · implemented locally | Open the native workspace with an empty library, a missing file, a wide still and vertical video. Find a clip, set a reference, switch Original, Split, Result and Pair, and toggle both panels. Check 1024 × 700 and 1440 × 900, keyboard focus, VoiceOver and Reduce Motion. Keep the source aspect and exact playback frame. |
| W2 · Choose what moves | P1-B, P2-B, Match Look 2–3 · implemented locally | Compare Full look, Colour and Tone, strength zero and a single facet. Verify the recorded selection after reopening. Review which parameters stayed fixed, including the current grade as the base. A weak fit must explain why the image stayed unchanged. |
| W3 · Preserve and inspect | P3-A/B, Match Look 4–5 · implemented locally | Mark skin, a logo and a background separately. Save and reopen locks, change exposure and compare fully covered pixels with the saved baseline. Inspect the result against the reference, including two separate rectangles. Repeat with a reviewed video mask. Test Unlock, overlaps, a stale review, a cut, an occlusion and a missing source. |
| W4 · Check the delivered colour | P1-D, P2-D, P3-D, Match Look 6 · open | Reopen the actual PNG16, JPEG, ProRes and H.264 files. Compare tagged colour, geometry, exact frames, neutral areas, target swatches and protected areas against a frozen recipe. Complete [the acceptance sequence](../docs/archive/match-look-stage-plans.md#reference-first-acceptance-sequence) using rights-cleared examples. |

W1–W3 describe the development UI. Each row lists the full acceptance work, including cases still open. The [checkpoint](../docs/archive/development-evidence.md#native-reference-workspace) separates executed checks from pending accessibility, presentation, moving-footage and customer evidence. A1 and A2 remain dependencies for release-quality export and editing. A3 and A4 can reuse the same source, project revision, grade, mask and frame records.

**Current review tools.** The [local viewer](../docs/match-look-review.md) presents one blinded assignment per participant and records complete playback, usability and preference. Choose the analysis scope before the study. The [mixed-input check](../docs/archive/development-evidence.md#match-look-stages-6-to-11) independently replays the saved grade on each development export. Human acceptance and named camera calibration remain open.

## Lighting and camera roadmap

The aim is to keep the chosen look as a person moves from sunlight into shade, with the creator deciding which lighting changes to preserve. A fixed shot match remains the default. The development app can now measure a stable patch or approved track, adapt exposure and white balance, and store the approved result as replayable keyframes. The [full plan and input matrix](../docs/archive/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs) distinguish four direct SDR routes from 32 combinations that involve camera development.

The [native integration](../docs/archive/development-evidence.md#native-lighting-and-camera-integration) covers an experimental subset of TG-077. Technical cubes, Core Image DNG and fixed-rate silent CinemaDNG produce SDR media for the same matching and export path. Independent validation and the TG-071 release dependency remain open. The [offline exposure experiment](../docs/archive/development-evidence.md#controlled-exposure-experiment) tests the Stage 7a hypothesis outside the app. Shipping requires independent approval of the extension. Keep the current SDR workflow and v1 replay stable. Start with the first lighting test on SDR, then qualify each camera route independently. Do not require a RAW decoder to improve ordinary footage.

| Match Look stage | First demonstration | Condition for advancing |
|---|---|---|
| 7 · Adaptive lighting | Compare the fixed grade with a precomputed exposure curve on a known ramp in one shot. Add white balance and reviewed subject tracks separately. | Reduce measured drift without visible pumping. Prove cuts, intentional fades, pins, unselected ranges and playback order are safe. Keep weak intervals unchanged and flag them. |
| 8 · Log photos and video | Show a documented profile and gamut with its technical conversion applied once. | Verify the still and clip independently against chart values, including wrong-profile and double-conversion failures. |
| 9 · RAW photos | Develop one camera family and approve its reference rendering. | Reproduce the development offline and verify skin, swatches, highlights, orientation and the full-resolution file. |
| 10 · RAW video | Decode one recording format using a pinned decoder and frame metadata. | Prove exact frame selection, audio sync, seek and export agreement, resource limits and cancellation. |
| 11 · Mixed inputs | Match a Log clip to a RAW photo, then a RAW photo to a selected Log frame. Repeat for each eligible direction. | Compare against independently normalised controls. Record the supported profiles, actual exports and Stage 6 customer results per route. |
| 12 · Advanced calibration | Fit one reviewed sRGB 3D LUT using aligned colour pairs or an explicitly labelled tonal palette estimate. Preserve manual controls, region locks and video lighting keys. | Check independent held-out colours, ambiguity, unseen hues, clipping and exact export after reopen. See the [Stage 12 checks](../docs/archive/match-look-stage-plans.md#stage-12--advanced-reference-matching). |
| 13 · Colour guides | Combine up to four paired swatches, with protection precedence. | Verify overlapping and incompatible shades, ordering, removal and a saved result. |
| 14 · Local contrast | Estimate residual texture or tune three tonal bands before local layers and locks. | Check spatial boundaries, CPU and Metal agreement, portability and explicit limits on LUT export. |
| 15 · Viewpoint and light | Align mild viewpoint changes and review two to five samples for one shared clip look. | Verify unrelated negatives, indexed timing, adaptation boundaries, saved keys and stale reviews. See [calibration checks](../docs/archive/match-look-stage-plans.md#stages-1315--calibration-across-subjects-and-lighting). |
| 16 · Before the look | Adjust light on a tracked subject before the creative grade. | Compare CPU and Metal with a nonlinear LUT and spatial contrast. Preserve old recipe bytes, lock order and replay. |
| 17 · Subject selection | Offer on-device face and person boxes and let the editor review the track. | Reject stale selections. Support manual correction, no detection and cancelled review. Never approve a suggestion automatically. |
| 18 · Mixed lighting | Measure one approved subject and a separate stationary background patch. | Avoid double correction and pause both readings on overlap, occlusion or weak evidence. Inspect both traces. |
| 19 · Temporal smoothing | Adjust steadiness and subject tolerance over presentation time. Stage N16 of the [next stage plans](../docs/next-stage-plans.md#n16--steady-light-as-one-problem) replaced the moving average with one solved curve. | Check irregular timing, flashes, cuts, excluded ranges and anchors. Replay saved keys in any seek order. |
| 20 · Camera latitude | Offer highlight roll-off and shadow lift during development. | Check DNG, CinemaDNG, Log and SDR inputs. Preserve originals and zero settings. Compare clipping and noise. |
| 21 · Colour drift | Check every frame of a chosen shot against a reference, paused frame or stable area on demand. | Report colour, stops, clipping and unverified frames. Support cancellation, navigation and invalidation. |
| 22 · Field checks | Measure a separate patch before and after adaptation using a fixed creative table. | Require declared thresholds and coverage. Record controlled runs separately from unmodified natural-light footage and reviewer decisions. |

For new camera approvals the project retains a separate technical record per asset. Inspect Match Inputs shows the active pair after reopening. Keep existing references adds a camera target without replacing the set. Adaptive lighting checks patch spread and track coverage, marks uncertain frames, offers a subject tolerance and requires previewing an actual change.

The creator can use a developed photo or a selected developed frame as the reference. Preview each technical transformation independently of the creative look. Explain missing profiles, lost highlight detail and conflicting light sources. Distinguish preserving a region as it looked in each original frame from actively stabilising it against a target. [Failure cases and checks](../docs/archive/match-look-stage-plans.md#failure-cases-to-prioritise) cover the limits of both approaches.

## Architecture upgrades

The [12 December review](../docs/archive/development-evidence.md#architecture-review-on-12-december-2026) reproduced five problems on `f66f16a`. [Local regression checks](../docs/archive/development-evidence.md#export-recovery-and-preview-checkpoint) now pass for A1. A2–A4 have local implementations and [integration checks](../docs/archive/development-evidence.md#native-lighting-and-camera-integration). A1–A4 give the recommended implementation order within the existing product phases. Keep the current task dependencies, release gates, recipe format, colour engine, exact frame index and sandboxed analysis process. The two A1 failures affect export and recovery acceptance under G-P2 and G-P4.

| Order | Existing work affected | Result to demonstrate |
|---|---|---|
| [A1](#a1-protect-exports-and-live-jobs) | P1-D, P2-C/D, P4-C · TG-006, TG-026, TG-040–TG-042, TG-067 | Every successful export matches its receipt. Recovery leaves live work alone. |
| [A2](#a2-separate-export-and-editing-lifetimes) | P1-A/D, P2-A/C · TG-010, TG-017, TG-025, TG-026, TG-033, TG-040 | Changing the selection preserves frozen exports and unsaved adjustments. |
| [A3](#a3-keep-media-work-off-the-main-thread) | P1-A, P2-A, P4-C · TG-014, TG-015, TG-030, TG-031, TG-068 | Large imports and rapid selection changes leave the workspace responsive and show the correct preview. |
| [A4](#a4-separate-workflows-from-storage) | P3-A/C, P4-C · TG-048, TG-049, TG-054, TG-065 | Tracking and evaluation run outside persistence while the coordinator retains sole authority to commit results. |

### A1 Protect exports and live jobs

**Implemented and tested locally.** Both codecs now reject changed bytes and refuse replacement of a verified stage. Attempt ownership prevents a second updated process from interrupting a live writer. Real process death, snapshot retry, still and LUT recovery passed. Retain the cases below as regressions. Recheck on release hardware and distribution builds. Avoid simultaneous access from older versions.

1. **Start with the failed MOV case.** In `VideoExportRecoveryTests.swift`, hash a staged ProRes fixture, truncate it, then call `completeVideoExport` with the original digest. Require rejection, no published file and no success receipt. Keep an unchanged MOV as the positive control. Run `xcrun swift test --filter VideoExportRecoveryTests` before and after the fix.
2. **Verify at publication.** Share the single-file checks in `ExportRecovery.swift` across stills and videos. Verify the actual staged bytes off the main thread, recheck file identity and changes before exclusive rename, and bind the receipt to the verified digest. Keep the LUT directory checks and recovery journal. Avoid holding the library write lock during a full video hash.
3. **Establish recovery ownership.** In `ProjectCoordinator`, `LibraryMaintenance` and `Jobs`, distinguish a live writer from an abandoned session before cleaning staging or interrupting jobs. Test with two real processes. A second opener must leave the first writer's jobs and files intact. After the writer exits unexpectedly, recover once and retry the original snapshot with a new attempt ID.

**Exit evidence** (T-MEDIA-05/06, T-DATA-01/05/07, T-IPC-05). Cover ProRes and H.264 truncation, same-length changes, file replacement, cancellation, disk full and crashes either side of rename. Independently hash successful outputs and compare receipts after reopen. Preserve originals and existing destinations. Repeat PNG/JPEG and LUT recovery.

### A2 Separate export and editing lifetimes

**Implemented subset.** Still and LUT exports have their own ticket and cancellation control. Analysis cancellation, clip changes and project changes leave publication intact. A cancelled video verification cannot clear the following retry. Video progress is scoped to the attempt. An in-memory exposure and saturation draft follows its clip occurrence, base grade, mapping and edit interval across seeking, playback, duplicate occurrences and project switches. Saving trims existing animation. Changing scope offers Save, Discard or Cancel. A stale draft cannot overwrite a newer grade. Changing clip or project during a video export opens the new selection beside the frozen export.

Keep A1's publication and recovery cases as regressions. Verify video export navigation across occurrences and projects while monitoring cancellation and delayed progress.

The app retains one interval per occurrence during this session. The [draft journal](../docs/next-stage-plans.md#n2--never-lose-unsaved-edits) keeps these drafts across a crash or forced quit and offers them again on launch. Keep mask drawing protection and block export of uncommitted adjustments.

**Exit evidence** (T-UI-01/04, T-IPC-04/05, T-VIDEO-02, T-REPRO-01). Switch clips and projects during export. Compare the result with a run that stays on the original selection. Explicit cancellation must still work. Set +1 EV on frame 0, step to frame 1 and back, then repeat with playback and a second occurrence. Verify no draft loss, cross-scope change or new grade until Save. Check stale analysis cannot apply.

### A3 Keep media work off the main thread

**Implemented subset.** Selecting an existing still reads, verifies, decodes and downsizes the original on a serial preview actor. Superseded work is cancelled and the result must match the active selection. Still export and video retry verify the source in background tasks. The [4K test](../docs/archive/development-evidence.md#export-recovery-and-preview-checkpoint) measures selection return, preview readiness and main actor responsiveness separately.

**New import path.** MediaIntake prepares still pixels, preview or reference PNG, hash and bookmark in the background. A profile declaration binds the exact JPEG bytes and original selection. Video import prepares the exact frame index, metadata and fingerprint off the main actor. Publication rechecks ownership and revision. The application benchmark reached 51.48 ms idle and 59.64 ms during UHD export at p95 on the M2 Pro, measured from a draft event to the matching WindowServer frame. This passes the 100 ms target for that workload. Physical scanout, memory pressure and slow storage remain separate checks. [Current measurement](../docs/archive/development-evidence.md#local-release-verification-on-12-december-2026)

**Exit evidence** (T-UI-04, T-PERF-01/02, T-MEDIA-07). Repeat the Release 3840 × 2160 PNG16 to 1280 × 720 measurement. The 556 ms baseline covers three synchronous calls only. Record main-thread stalls, elapsed processing and actual presentation separately. Trace rapid A → B → C selection, delayed reads, cancellation, source replacement and memory pressure during export. Only C may become current. Verify full-size output and timing remain unchanged. Use [12_PERFORMANCE_AND_RENDERING.md](12_PERFORMANCE_AND_RENDERING.md) sections 7 and 8.2 for the separate 100-change warm preview test and its 100 ms p95 target.

### A4 Separate workflows from storage

The new `ThemeGradeWorkflows` SwiftPM target owns worker dispatch for tracking chunks, their scheduling and ranker evaluation. A shared runner checks cancellation and closes failed attempts. Persistence freezes the inputs, checks source and revision ownership, verifies artifacts and publishes the result atomically. Ranker evaluation stays inactive.

**Exit evidence** (T-VIDEO-05/06, T-IPC-04/05/06, T-LEARN-06/07, T-REPRO-01). Compare the same rotated VFR fixture before and after extraction. Check reviewed mask digests, exact frame intervals, offline replay, PCM sync and protected pixels at the same colour stage. Inject stale context, cancellation and worker failure. No failed attempt may publish a proposal or activate a model. Run the development worker tests and the packaged XPC tracking and recovery checks separately.

Record each result against the tested commit and profile in [development evidence](../docs/archive/development-evidence.md), including failed and skipped subcases. Update the [handoff](17_CODEX_HANDOFF.md) with the next unverified case. Customer evaluation, accessibility, actual editor testing and signed distribution retain their own evidence requirements.

## P0 — prove offline replay

**Entry.** TG-000 is ready. Record the actual OS, architecture, SDK, compiler, build tools, selected dependency revisions and which target checks this environment can run. Treat candidate dependency resolution and API discovery as bootstrap evidence. Engine/ABI, Metal parity, production helper and clean-install verification are scheduled with their implementation and release tasks.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P0-A Bootstrap and contracts · TG-000–TG-003 | Establish the repository modules and task runner. Validate shared types and canonical encodings across consumers. Extract and regenerate the fixture set. | Record host report, provenance and reproducible locks or a specific pin/platform blocker. Preserve raw fixture hashes from generation. Reject invalid profiles, duplicate keys, malformed time/IDs and mismatched digests. T-DATA-04, T-IPC-02. |
| P0-B Real renderer and durable coordinator · TG-004–TG-008 | Render the same fixture directly and through the C ABI. Install actual SQLite DDL and immutability triggers and persist source/recipe dependencies through coordinator commands. | Recompute the exposure oracle `0.125 × 2 = 0.25` before encoding. Compare direct and ABI output, reject invalid frame descriptors and run analytic colour cases. Inject failed blob publication and lost acknowledgement. Check prior valid state and idempotent replay of the command. T-COLOR-01/02/03/05, T-DATA-01/02/06, T-IPC-03/04. |
| P0-C Worker, recorded proposals and native replay · TG-009–TG-013 | Negotiate the worker protocol, run a cancellable fixture job, materialize recorded siblings and open a generated sRGB still in the native viewer. Change exposure, commit, close and reopen. | Record transport/error/cancel/restart results and exact build and settings. Candidate IDs map to immutable versions with equal before/after project revisions. Offline replay reproduces the pinned profile, recipe, dependencies and CPU fixture output. Prove source bytes unchanged and retain the actual native demo. T-IPC-01/02/03/05/06/07 and T-MODEL-01. |

**Exit.** TG-013 consolidates G-P0. The portable path can produce real evidence independently. Native replay remains open until it runs on the target platform. Full comparison feedback, approved theme memory and reference fitting enter P1.

## P1 — finish a still and reuse a theme

**Entry.** G-P0 evidence, generated fixtures and a supported real SDR still for the final walkthrough. Core manual controls and still export work offline. T-COLOR-06 here covers global/LUT conformance. Bundle serialization becomes a P2 requirement.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P1-A Import, view and edit · TG-014–TG-018 | Import tagged PNG/JPEG/TIFF cases, confirm an allowed missing-profile case, compare matched views and edit the six bounded operations. Commit one version per gesture and walk history after reopen. | Asymmetric orientation, tagged profile, alpha and same-view screenshots plus state assertions. Check CPU/Metal parity and CPU fallback. Cancel a gesture, change profile and test cache invalidation, revisit an immutable version and reject unknown profile/media. T-MEDIA-01/04/07/08, T-COLOR-06/07, T-REPRO-01. |
| P1-B Theme control and memory · TG-019, TG-020, TG-022 | Create two themes, approve a grade locally, explicitly add an example to one theme and pin the successor. Retrieve eligible examples for that theme. Exercise rename/archive and rules-only duplication. | Show exact event scopes, IDs, receipts and both project pins across restart. Force a theme-head change during Add to theme and resume without duplicate evidence. A wrong-theme source scores zero eligible foreign examples. T-LEARN-01/02/03/05 and FR-013. |
| P1-C Comparable candidates and references · TG-021, TG-023, TG-024, TG-027 | Select a reference and facets, run the fitter against a nonidentity base, compare two saved candidates and replay or adapt an approved outcome. | Materialize siblings before comparison. Verify equal/neither actions, unknown dependencies, zero-strength base identity and unchanged values outside the selected parameter mapping. The gallery makes unavailable examples visible. T-LEARN-03/04 and FR-046. |
| P1-D Portable deliverables · TG-025, TG-026 | Export tagged PNG16/JPEG and a supported complete-grade .cube. Show the exact profile and output meaning before enqueue. | Decode PNG16 and check M01. Exercise transparent JPEG background, cancelled publication, smallest passing LUT grid and ineligible grade paths as applicable. Reparse the actual written LUT and validate its manifest. T-MEDIA-05/06 and T-INTEG-01. |
| P1-E Close the still workflow · TG-028, TG-029 | Complete import → grade → compare → approve → remember → reopen → export with a supported real still and no credentials. | Record keyboard and VoiceOver checks at the declared window baseline, saved example/replay proof and required P1 cases. Audit labels for recorded mode and disabled capabilities. TG-029 consolidates G-P1. |

## P2 — carry grades through exact-time video and audio

**Entry.** G-P1 evidence, native media fixtures and target Mac. Add optional provider configuration only where exercised. The deterministic workflow can run with the live capability disabled.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P2-A Source time through player and grade · TG-030–TG-034 | Index CFR/VFR H.264 and ProRes, scrub exact samples, review and correct a shot map, select representative frames and commit per-shot looks as complete hold anchors. | Keep decode/profile/range/precision evidence and assert identity of unaffected samples and cut boundaries. Exercise two occurrences of the same source, rotated media and wrong-PTS/proxy cases. T-VIDEO-01/02/03/04, T-UI-04 and applicable T-MEDIA cases. |
| P2-B Frozen intent and optional provider · TG-035–TG-038 | Build a context with selected source/reference frames, current scope, pinned theme and bounded candidate tools. Materialize a recorded revision and exercise the native adapter through HTTP fixtures. | Record context/diff and permitted disclosure categories. Change a reference or base while work is running and reject late apply. Exercise invalid tool output, credentials, rate limit, cancellation and offline flow. Enable a named live model only with T-MODEL-03 evidence. T-IPC-04/05, T-MODEL-01/02/04 and T-SEC-01. |
| P2-C Audio and frozen exports · TG-039–TG-041 | Export 24-bit PCM in ProRes master at the supported source rate/layout. Produce a review H.264 copy, including a portrait framing case and explicit CFR conversion. | Keep audio-impulse trim/sync results, PTS/interval comparison, reopened output metadata and encoding snapshot. Change the recipe and settings while queued and confirm the planned version still renders. Test source-limit handles, two occurrence bindings and unsupported audio. M12/M14 media checks precede the actual FCP return checks in P4. T-MEDIA-02/03/05/06. |
| P2-D Recovery and portable memory · TG-042–TG-045 | Reopen after interruption, resume supported work through the recorded job rules, export/import a bundle, inspect/revoke evidence and pin a prior theme version. Show source-aware diagnostics. | Inject worker restart, cancel and disk-full, verify no incomplete publication, then reopen the last valid grade. Validate linked and included media policies, exact-hash relink and missing artifacts. Prove historic replay survives evidence revocation and cache cleanup. T-DATA-05/07/08, T-IPC-05/06/07. |
| P2-E Close the video workflow · TG-046 | Produce a short supported clip export with preserved audio/time and an explicit review variant. | Cover M01–M15 by the media owner contract, run the target-hardware preview/export suite, and record actual enabled codecs, paths and provider status. TG-046 consolidates G-P2. |

## P3 — protect regions and evaluate personalization

**Entry.** G-P2 for local controls. Arrange authorized moving footage and a held-out evaluation corpus for the applicable evidence gates. Synthetic fixture results can establish engineering correctness before real-footage review.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P3-A Select, track and review · TG-047–TG-049 | Draw a source-normalized mask, track a moving subject, correct a bad span or mark it explicitly invisible, then approve the exact reviewed interval. | Keep review markers, mask digests and before/after deviations. Exercise exit, occlusion, re-entry, bad transform and old revision replay. Block final export of a proposed, unknown or unreviewed span. T-VIDEO-05/06. |
| P3-B Grade and lock a range · TG-050–TG-052 | Apply ordered local layers at exact times, pin a full-RGB lock and exercise a bounded region proposal against the lock. | Measure target/outside-mask and fully protected pixels against their own oracles, including signed intermediates and CPU/Metal. Exercise overlapping different baselines, ambiguous targets, shuffled sample order and explicit unlock. T-COLOR-04/06/08/09, T-VIDEO-02/06 and T-MODEL-04. |
| P3-C Eligibility, ranking and rollback · TG-053–TG-055 | Build a frozen same-theme evidence set, fit/validate the 32-feature ranker and exercise informative comparison gating. | Keep group split, exclusion reasons, reproducibility report and acceptance metrics. Cover ties, neither, insufficient evidence, stale training, revocation and ranking-only changes in an eligible successor version. T-LEARN-03/06/07/08. |
| P3-D Measure and close · TG-056–TG-058 | Run B0–B5 as applicable and measure concurrent playback, analysis and export on the target Mac. | Record corpus rights/identity, disjoint groups, ranker comparisons, review sample coverage, temporal errors and unmeasured claims. Preserve inactive ranker fallback and disabled or experimental tracking status when evidence requires it. TG-058 consolidates G-P3. |

## P4 — return a Final Cut project and ship the standalone app

**Entry.** XML acceptance work can start at its own frontier. Gate closure requires P3 evidence, named actual Final Cut and Resolve versions, authorized fixtures and the production signing environment. Run portable exchange and recovery checks while host or signing proof is pending.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P4-A Supported gap/cuts timeline to written duplicate · TG-059–TG-062 | Import `fcpxml_1_10_cuts_v1`, bind each repeated occurrence independently and emit graded ProRes replacements plus a duplicate timeline. | Keep original hashes, used edit ranges, source mapping, requested/achieved handles and audio/timecode metadata. Reparse the produced XML. Unsupported transitions, nesting, retimes and unknown resources have actionable preflight output. T-INTEG-02/03 with M12/M14. |
| P4-B Real editor round trips · TG-063 | In Final Cut, import the returned timeline and inspect shot order, replacements, gaps, audio and timecode. In Resolve, exercise rendered-media and LUT workflows. | Save host/build/OS, exact fixture/build, output properties and actual app outcomes. Record the Resolve file and LUT assumptions and the FCP subset by test. Missing host evidence leaves the corresponding gate open. |
| P4-C Integrity and sandbox · TG-064–TG-068 | Restore a portable retained project, isolate the production helper, exercise privacy/deletion and migration/recovery, then measure the shipped profile. | Demonstrate durable dependency closure, downgrade/newer-engine handling, safe recovery, effective entitlements and peer boundaries on the shipped helper. Keep codec and resource figures from the actual build and hardware. T-REPRO-02, required T-SEC cases, T-PERF-01/02 and migration subcases of T-PACK-03. |
| P4-D Release candidate and gate · TG-069–TG-071 | Create the signed/notarized bundle, install on a clean Mac, launch offline and deliver onboarding and supported limits tied to its capability manifest. | Keep build checksum, signing/notarization records, SBOM/notices, package suite, clean install/replay proof and 54-FR disposition. Keep any required missing host, integrity or packaging result open. TG-071 consolidates G-P4. |

## P5 — editable host effects

**Deferred.** Deferred to a future release by owner decision on 13 December 2026; see [next stage plans](../docs/next-stage-plans.md#deferred-to-a-future-release).

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P5-A Final Cut · TG-072, optional TG-074 | Load a saved grade in FxPlug with actual host profile/time/geometry mapping. If selected, validate a separate Workflow Extension handoff. | Exercise reopen, random-order requests, proxies, eligible recipe dependencies and installation on the named host. T-INTEG-04. |
| P5-B Resolve · TG-073 | Load a saved grade through OFX in supported Resolve contexts. | Exercise tiled, concurrent and out-of-order requests, saved parameters/dependencies, mapping and unsupported-context behaviour. T-INTEG-04. |
| P5-C Distribution and conformance · TG-075, TG-076 | Check renderer parity and packaging against the standalone grade. | G-P5 permits a wrapper release for one verified host. Scope that release report and manifest to its actual matrix. Keep the complete two-wrapper backlog tasks open until their listed dependencies pass. |

## Research and later capabilities

Use [25_ADVANCED_EXTENSIONS.md](25_ADVANCED_EXTENSIONS.md) for extension readiness. Keep each capability versioned with its own defaults, artifacts, replay compatibility and launch decision.

| Task | First proof and required decision |
|---|---|
| TG-077 Adaptive lighting, camera inputs, wide gamut and HDR | Follow the [lighting and camera roadmap](#lighting-and-camera-roadmap). Version the lighting model and each camera adapter independently. Validate scene and display order, metadata and reimport. Keep HDR delivery a separate capability with its own viewing tests. |
| TG-078 Texture | Freeze the seed/time/coordinate and tile/halo contract. Validate impulse/ramp, random-order and full-frame/tile parity. Record render/plugin and LUT representability separately. |
| TG-079 Learned reference or local planner | Select a licensed, pinned and runnable adapter. Test output through bounded recipes and compare with the relevant deterministic baseline on the predeclared held-out set. |
| TG-080 Windows feasibility | **Deferred** to a future release by owner decision on 13 December 2026. Prove portable recipe/bundle replay on the target OS and document the native shell, media, GPU, security and packaging capabilities that still need their own contracts. |

## Current implementation boundary

The workspace changes preserve the existing fitter versions and SDR media boundary. Optional lighting uses global keys and masked exposure and white balance before the creative grade. Face and person suggestions remain editable drafts. Log and RAW development create separate SDR renditions. Automatic skin detection, automatic logo recognition, HDR, new host wrappers and distribution certification remain separate work. Product scope continues to follow [02_SCOPE_AND_DECISIONS.md](02_SCOPE_AND_DECISIONS.md). [17_CODEX_HANDOFF.md](17_CODEX_HANDOFF.md) records the current build and next evidence.
