# ThemeGrade — Coding-Agent Handoff

Planning revision 1.1.0. This is the canonical handoff for the specification and its native implementation.

## Current checkpoint

**15 December 2026 · UI review stages N10–N13.** Branch `next-stages`, not pushed: `main` is still at `e434f67`. The [UI review](../docs/ui-review-2026-12-15.md) became stages N10–N13 in the [next stage plans](../docs/next-stage-plans.md), each with its own evidence table. N10 quick fixes (`1a6ad55`) and N11 one decision per match (`5902b67`) are complete. N12 Mac habits (`3740b0e`) and N13 video parity, protection on the photo and export settings are implemented and tested, with two on-screen checks still open because the screen was locked: right-clicking in the running app (N12-T03) and dragging a box on a photo in Protect to see the area picker open with it filled in (N13-T04). The full native suite passed 168 Swift Testing tests in 47 suites and every XCTest case, the Python worker suite 58 tests, and `tools/check-spec.py` passed. Start with `LiveMatch.swift` and `VersionHistory.swift` for matching, `FileDrop.swift`, `AdjustControls.swift`, `ViewerZoom.swift` and `GradeClipboard.swift` for N12, and `VideoTimecode.swift`, `ProtectionOnPhoto.swift`, `ExportSettings.swift` and `MediaThumbnails.swift` for N13. The JPEG quality setting amends `image_quality` in [10_MEDIA_AND_EXPORT.md](10_MEDIA_AND_EXPORT.md). Next: do the two on-screen checks on an unlocked Mac, then decide whether to fast-forward and push `main`.

**13 December 2026 · current development build.** Work on branch `next-stages` in the `colourGrade` folder. `main` is the published branch. Fast-forward `main` from `next-stages` before pushing. The `.worktrees/colourGrade-p0-p4` worktree was removed on 13 December 2026. The packaged apps named below under `.build/` were deleted with it, so rebuild from the named commit when one is needed. Its text logs and reports are archived as described in [development evidence](../docs/development-evidence.md). The ad hoc tracking build in `dist/ThemeGrade.app` uses a modified `f66f16a` tree. Read the [latest verification results](../docs/development-evidence.md#iphone-photo-import), [stage plans](27_STAGE_PLANS.md#architecture-upgrades) and [release gates](../docs/tg-071-release-readiness.md#gate-status-and-remaining-acceptance).

**13 December · iPhone photo import.** Build `f7d23800031f` passed 322 native cases and the packaged HEIC workflows. The user copy is in `output/iPhone-Photo-Import/ThemeGrade.app`. Start with `StillMedia.phoneRendition`, `StillIntake.prepare` and the import manifest read by `MatchInput`. Supported tagged Display P3 and HEIC photos are decoded to a managed sRGB PNG16. Gain-map files can use an SDR rendition. Supported standalone PQ and HLG use tone mapping on macOS 15 or later. The original identity and conversion travel with the asset. [Stage plan](../docs/match-look-stage-plans.md#colour-managed-import-stages-23-to-26)

**Stages 16–22 · light and verification.** Build `1dc2cb5ebf37` passed 320 native cases, the C++ suite, 100 worker and tooling tests, eight packaged workflows and a separate same-Mac transfer. This local tracking build adds optional Vision suggestions in Protect, two lighting readings with adjustable smoothing, pre-grade subject keys, camera tone controls and a saved-grade scan. Inspect `VideoLighting`, `MultiFrameCalibration`, `ReferenceDrift`, `LocalLayerV1` and `tg_render_with_lighting_v1` together when changing render order. Check [the controlled runs and field procedure](../docs/development-evidence.md#lighting-and-camera-stages-16-to-22). Keep field validation open for unmodified lighting transitions and reviewer feedback.

**Stages 13–15 · calibration.** The local tracking build `34a67c286d0b` passed 303 native tests, 100 worker and tooling tests, the native C++ suite, eight app workflows and a separate transfer check. Read [the verification record](../docs/development-evidence.md#calibration-stages-13-to-15). LookCalibration and MultiFrameCalibration share the mix, protection controls and optional LocalContrast pass. ReferenceAlignment checks a projective fallback. CubeLUT retains 1.0.0 for standard tables and 1.1.0 for spatial processing in the native renderer. Preserve the guard on spatial LUT export and on selective worker jobs. Use a fresh local library for tests. The older outer checkout cannot render the new manifest. The latest evidence is in .build/evidence/calibration-13-15-20261212/.

**Stage 12 · earlier baseline.** The local tracking app `85963e5eec1d` adds **Match → Calibrate Look** on photos and videos. Read [the Stage 12 results](../docs/development-evidence.md#stage-12-advanced-reference-matching) and [stage contract](../docs/match-look-stage-plans.md#stage-12--advanced-reference-matching). Start in `LookCalibration.swift` and `LookCalibrationSheet.swift`, then `ReferenceAlignment`, `CalibratedLUT`, `TonalPaletteLUT` and `CalibrationMix` in ThemeGradeCore. The selected reference drives one sRGB table. A new table replaces any previous LUT. Grade history, lighting keys and region locks survive. The colour controls are baked into the table and its overall strength remains editable.

**Stage 12 evidence.** The mountain photo reached 2.77 median ΔE76 on the original 69,864 held-out pixels, equal to the earlier custom grade at two decimals. Native tests passed across 289 cases with optional resources, along with 100 worker and tooling tests, eight packaged workflows and local signature and audit checks. See `.build/evidence/stage12-20261212/`. The unrelated scene took the palette route. Next test multiple independent skin, sky and neutral pairs on different compositions with creator judgments. The development build is local and ad hoc signed.

**Prior Stages 6–11 checks.** The tracking build `56044363a532` passed 271 native tests including two optional runs, 100 worker and tooling tests, eight package workflows, integrity and static distribution checks and two archive upgrades and rollbacks. All 72 exports passed the independent replay. Run the [reviewer](../docs/match-look-review.md) on a prospective human assignment only after freezing the split and targets. Development responses are synthetic. Natural lighting, named camera colour accuracy and creator approval stay open. Earlier evidence is under `.build/evidence/stages-6-11-20261212/`. Earlier timing and editor results are in the [prior build record](../docs/development-evidence.md#local-release-verification-on-12-december-2026).

**Native workflow.** Use Import → Develop Camera Media to create an approved SDR source or reference from a compatible Log file plus technical cube, mosaiced DNG or silent numbered CinemaDNG sequence. Keep originals and technical cubes separately. Choose Match → Inspect Match Inputs to check development settings and exact reference time on reopening. In Match choose up to three references, then one active target. Check the four preview measurements, compare strengths and pin any saved appearance you want to keep. Memory uses explicitly approved examples in the pinned theme. For an existing shot match, Adaptive lighting can measure a stable patch or approved track and compile an approved exposure or white-balance curve to replayable keys. Fixed remains the default. Existing pins and subject-only stabilisation serve different purposes.

**Implementation.** For Stages 6–11 start with `tools/evaluation/review-match-look`, `VideoLightingControls.swift`, `CameraLogChecks.swift`, `CameraDNGMetadata.swift`, `MatchInputSheet.swift`, `ProjectCoordinator.bindDevelopment` and `tools/evaluation/native_camera_matrix.py`. The app owns `MediaImport.swift`, `VideoControlDraft.swift`, `ReferenceSet.swift`, `ReferenceSimilarity.swift`, `CameraDevelopment*.swift` and `VideoLighting*.swift`. A2 preserves a session draft per video occurrence. A3 prepares native media before revision-checked publication. A dedicated serial executor keeps synchronous video packet reads off the cooperative pool. A4 uses the `ThemeGradeWorkflows` target for tracking and ranker dispatch. Keep the ranker inactive. A1 recovery remains covered by [export regression checks](../docs/development-evidence.md#export-recovery-and-preview-checkpoint).

**Next evidence.** Run the same saved match on a rights-cleared continuous sun-to-interior shot with a face, a stable neutral patch and a logo. Review the entire clip at normal speed, including the transition, occlusions and intentional changes. Compare fixed, whole-frame and reviewed-subject results. Use independently developed camera charts and creator-approved Log or DNG pairs to qualify each profile. Complete [Stage 6](../docs/match-look-stage-plans.md#stage-6--verify-customer-acceptance-and-qualify-the-capability) with blinded judgments. Complete VoiceOver speech and focus checks, release signing and a clean macOS 14 install. Live host verification requires usable Final Cut access and a named Resolve installation. The standalone grading and file export workflow already runs offline. The development pack with four blinded archive pairs is in `.build/evidence/finish-20261212/development-review-pack/review/`.

The previous clean development packages from `d4a358f` are at `.build/evidence/split-preview-and-release-ticket/{clean-core,clean-tracking}/ThemeGrade.app`. The video workspace has synchronized comparison and draft-preserving transport. The exact core package verified editable projects for Match Look follow-up. The post-staple verifier preserves signed inventory and records the ticket in detached evidence. [Video workflow](../docs/development-evidence.md#synchronized-video-comparison-and-mask-drafts) · [Study and package evidence](../docs/development-evidence.md#editable-match-look-follow-up-and-stapled-package-checks)

The clean development packages from `e2131a0` are at `.build/evidence/replay-and-release-candidate/{clean-tracking,clean-core}/ThemeGrade.app`. Approved video replay reproduces the exact recorded frame and linked originals recover in the background. Match Look enrollment counts unavailable cases and keeps reasons private. The local Developer ID packager refused an unavailable identity before staging. [Replay, relink and candidate evidence](../docs/development-evidence.md#approved-video-replay-source-relink-and-release-candidate-preparation)

The clean development packages from `57ac992` are at `.build/evidence/reference-draft-and-release/{clean-tracking,clean-core}/ThemeGrade.app`. The individual native signatures and software inventories passed. The video reference workflow protects a manual draft and the portable video workspace retains the source name. The single-case study path recorded the chosen frames and preserved an unchanged case through blinded packing. [Video workflow evidence](../docs/development-evidence.md#video-reference-draft-protection-and-portable-source-names) · [Study and distribution evidence](../docs/development-evidence.md#single-case-match-look-and-native-package-signatures)

The tracking-enabled development package from clean `65050bb` is at `.build/evidence/anchor-coordinate-tracking/clean/ThemeGrade.app`. Automated checks covered interrupted tracking, worker upgrades, archived visibility, nine high-depth Match Look exports, portable Final Cut XML return and package inventory. Three corrected 60-second UHD masters passed exact timing and the original geometry. [Tracking and editor evidence](../docs/development-evidence.md#tracking-recovery-and-portable-editor-return) · [Corrected minute benchmark](../docs/development-evidence.md#contiguous-uhd-tracking-after-the-drift-correction)

The verified development package from clean `3affbd8` is at `.build/evidence/automated-acceptance/clean/ThemeGrade.app`. The native still regression preserves unsaved edits when cancelling a pending regional fit. The exact drop-frame Final Cut XML return preserves frozen grades, nonzero origin and the last trimmed PCM sample. The exact build repeated both high-depth Match Look fitters and passed SBOM verification. The review pack can freeze balanced presentations for a predeclared roster. Three minute-long UHD exports retained exact intervals and rendered the reviewed masks accurately. The independent geometry check found long-track drift. [Still and editor evidence](../docs/development-evidence.md#still-draft-preservation-and-drop-frame-editor-return) · [Review rehearsal](../docs/development-evidence.md#counterbalanced-match-look-review-rehearsal) · [Minute-long spatial results](../docs/development-evidence.md#minute-long-uhd-exports-and-tracked-mask-drift)

The `04d0504` package is at `.build/evidence/versioned-release-coverage/clean/ThemeGrade.app`. The native gallery verifies cross-project replay for approved global and locked stills. Packaged Match Look preserves RGBA16 transparency, upright geometry, exact VFR picture order and stereo PCM. The development CycloneDX inventory is tied to the ad hoc package catalogue. The standalone 15-minute spatial run published 95 masters using the same six-second reviewed grade. [Approved still replay and high-depth Match Look](../docs/development-evidence.md#approved-still-replay-and-high-depth-match-look) · [Thermal measurements](../docs/development-evidence.md#sustained-four-layer-uhd-export)

The `ca8e45c` package is at `.build/evidence/customer-release-checkpoint/accessibility/ThemeGrade.app`. Core workspace activity indicators use static status graphics under the Reduce Motion environment. Package integrity and protected still replay passed. [Reduced-motion workspace status](../docs/development-evidence.md#reduced-motion-workspace-status)

The `7199511` package is at `.build/evidence/customer-release-checkpoint/clean/ThemeGrade.app`. The native Remember regression records saved spatial video results, and the packaged Final Cut XML test returns upright stereo media from a trim that starts between samples. The blinded Match Look workflow commits to the private method mapping and study plan before scoring. Both fitters emit the clean package identity with each export. The six-second UHD fixture preserved four moving grades through two tracking handoffs. [Saved video examples and Match Look study analysis](../docs/development-evidence.md#saved-video-examples-and-match-look-study-analysis)

The `3e81454` package verified a same-host app copy that reproduced the reviewed tracked grade, VFR pictures and PCM in linked and included portable projects. The two-second UHD fixture exported four continuous moving grades, including during viewport playback. The native regression verifies that a cancelled frozen export can retry from the original embedded in a portable project. [Portable video, UHD masks and blinded review](../docs/development-evidence.md#portable-video-uhd-masks-and-blinded-review)

The prior `554c7e7` package verified before-and-after video reference review on the same indexed frame, sampled-picture identity in the 24 fps H.264 review export, and semantic agreement between the sealed capability report and bundled worker. Exact per-channel transfer reuse shortened the tested ProRes exports while retaining identical decoded frames and timing. [Verified video review and capabilities](../docs/development-evidence.md#verified-before-and-after-video-match-review) · [ProRes throughput](../docs/development-evidence.md#exact-prores-transfer-cache-and-exports)

The prior `7cb61f9` development package verified the saved still preview after reference options change, explicit invisible review after portable reopen, and schema 1 and 2 upgrade and rollback. [Photo, motion and migration evidence](../docs/development-evidence.md#exact-package-photo-motion-and-migration-checks)

The prior `946b38e` package verified paused preview recovery after a filesystem metadata change, rejection of changed linked bytes, and reduced previews under an injected memory-pressure transition with unchanged full-size ProRes frames. The package audit binds local native dependency targets and notice bytes to the detached inventory. [Linked-video recovery](../docs/development-evidence.md#verified-linked-video-recovery-after-metadata-changes) · [Pressure and matching evidence](../docs/development-evidence.md#automated-memory-pressure-and-animated-shot-protection)

The earlier package at `.build/evidence/release-automation/clean/ThemeGrade.app` from clean `6f9a2af` verifies an exact portable transfer on this Mac, native PNG16 regional replay after relocation, standalone video, Final Cut XML interchange, same-grade LUT evaluation and static package integrity. The regional and LUT fault checks remain part of the evidence. Manual testing was omitted at the owner's request. [Exact-package evidence](../docs/development-evidence.md#clean-package-automated-release-checkpoint) · [Regional and recovery evidence](../docs/development-evidence.md#static-still-protection-and-paired-regions)

Match Look Stages 1–5 are implemented. Stage 6 needs rights-cleared customer briefs, blinded judgments and complete representative moving clips. The automated archived comparison documents where the experimental fitter succeeds and fails. Developer ID signing, notarization, a clean supported Mac and actual editor acceptance remain release dependencies. No Developer ID Application identity was available on the development Mac for this checkpoint. [Stage 6](../docs/match-look-stage-plans.md#stage-6--verify-customer-acceptance-and-qualify-the-capability) · [Archived comparison](../docs/match-look-archived-engineering.md) · [Release audit](../docs/tg-071-release-readiness.md)

The native P2 build in `dist/ThemeGrade.app` came from the retired `p0-p2` branch, kept as tag `archive/p0-p2`. P3 and P4 development used `p0-p4` in the former `.worktrees/colourGrade-p0-p4` worktree. The earlier `4aed82a` package at `.build/p4-mac-development-verified/ThemeGrade.app` verified still safety, offline replay, XPC worker recovery and VFR export. The `cb496fc` app established capability and Diagnostics agreement. The `a912bef` package is the exact G-P0 checkpoint. The primary `colourGrade` checkout owns the Git repository and earlier P2 evidence. Paths starting with `.worktrees/` are relative to that primary checkout. `docs/spec` points to the numbered specification directory.

| Item | State |
|---|---|
| Objective | Deliver the Apple Silicon Mac app through P4. Complete the remaining desktop and release acceptance checks. The P3 regional mask and lock workflow is wired to native rendering and verified on synthetic footage. |
| Implemented | P0 contract/worker/SQLite foundations and offline native replay. P1 still import, grading, compare/approve/remember, reference fit, isolated theme retrieval and still/LUT export. P2 exact frame index, shot analysis/edits, SDR master and review exports, source audio, previews, committed references, portable bundles, recovery and optional provider configuration. |
| Verified | Native app ran on the target Mac, graded a generated still and a real NASA still, then reproduced each in a separate process. Native H.264/ProRes/VFR workflows, repeated occurrences, audio sample sync, handle boundaries, source hash checks, disk-full failure and recovery were exercised. The video viewer displayed a 1280 × 720 proxy and a 3840 × 2160 source-pixel view. Keyboard grading and clean playback pause were verified. See `docs/development-evidence.md` and `.build/evidence/` for exact runs. |
| Status of the gates | G-P0 phase-applicable acceptance passed on the target Mac. P1 and P2 development workflows passed the packaged smokes. Three UHD and three portrait 60-second masters each preserved all 1,440 frames and sample-accurate audio. The archived standalone UHD fixture took 1.20–1.45× clip duration in the current package. G-P1 still needs VoiceOver and Reduce Motion evidence. G-P2 still needs desktop presentation evidence. [Repeat export evidence](../docs/development-evidence.md#exact-prores-transfer-cache-and-exports) |
| Provider and release | Live provider capability is optional, disabled by default and unverified. This is an ad-hoc-signed development app. The static distribution preflight verified the exact nested signatures, sandbox entitlements and native deployment load commands. No Developer ID Application identity was available on this Mac. See [distribution preparation](../docs/tg-069-distribution-preparation.md). |
| Host access | The user deferred live Final Cut testing. Earlier host inventory found no available Final Cut editor session, Resolve installation or Developer ID Application identity. |
| P3 and P4 integration | The main workspace supports reviewed-region planning, assembling approved mask chunks for local grades and final export, pinned appearance locks, and bounded still comparisons on frozen inputs. Portable objects are read beneath the selected directory descriptor. Schema-1 and schema-2 libraries are backed up before migration to schema 3. An archived schema-2 app and the schema-3 build reproduced an identical grade through migration and rollback. The package passed native replay, sandboxed tracking through ProRes export, Final Cut XML return, both archived migration and rollback fixtures, and dependency checksums. |
| Evaluation checkpoint | TG-056 completed the B0–B5 held-out synthetic run. All nine methods and controls completed three held-out clips. Two clean runs matched 1,101 deterministic artifacts and the task metrics. The fixture ranker remains inactive. The archived real-motion [Ingenuity run](../docs/development-evidence.md#native-reviewed-tracking-on-the-archived-ingenuity-excerpt) exercised unknown-visibility rejection, explicit range review and localized ProRes export on one retagged excerpt. Representative held-out and human evaluation remain open. The integration rerun and byte-for-byte report regeneration are under `.worktrees/colourGrade-p0-p4/.build/evidence/p4-integrated-local/evaluation/`. |
| Spatial checkpoint | The application workflow measured warmed 1600 × 960 viewport assignment, short spatial ProRes export, overlapping playback and export, and cancellation. Four layers reached 36.9 ms p95 and four layers with one appearance lock reached 448.9 ms p95. A separate 60-second 1080 × 1920 run overlapped preview processing and ProRes export, preserved all 1,440 frame intervals, and recorded 284.2 ms p95 preview processing. Physical presentation, sustained regional analysis and memory-pressure workloads remain open. See `docs/tg-057-spatial-workflow.md`. |
| Latest integration | The evidence browser, exact-source locked-preview reuse and confirmed project removal are on `p0-p4`. On the Mac, the evidence sheet and filters worked in the existing workspace. The measured warmed locked p95 improved from 437.3 to 334.7 ms, with an increased maximum. Project removal preserves linked originals, managed copies and retained evidence, and active jobs block removal. |
| Still desktop checkpoint | The existing-window walkthrough fit Contrast only using archived NASA images, applied the reviewed match, saved a +0.50 EV revision, approved and remembered it, reopened and exported verified full-resolution PNG16. The CPU desktop fallback passed with a simulated Metal acquisition failure and the reopened PNG16 matched the diagnostic bytes exactly. VoiceOver and Reduce Motion are open. |
| Video reference checkpoint | The one-window workflow selected representative frame 8 at 13/30 s from a portrait VFR reference, reviewed the local match and applied the stored result to the target as a scoped keyframe. The attached segment picker also passed. In–Out 1–11 yielded frames 1, 6 and 11, with frame 11 as primary. Independent FFprobe and SQLite checks verified the stored samples and applied offline result. |
| Local capability checkpoint | The native manifest, Settings and export admission now share local media check results. All 13 statuses and digests agreed. A six-channel PCM source required explicit video-only export. The published master retained all 24 presentation intervals and contained no audio stream. |
| Portrait video checkpoint | The desktop viewer showed the 108 × 192 VFR source at frame 8 / 0.433 s across Fit, 100% and Original views, and playback finished at frame 16 / 0.967 s. Physical display timing remains open. |
| Regional desktop checkpoint | In a disposable library, the single window reopened a 16-frame portrait VFR fixture, pinned an approved assembly, corrected and retracked a review-needed region, then exported one locked ProRes master. Independent decoding verified all source intervals and the saved receipt. See `docs/development-evidence.md`. |
| P0 fixture checkpoint | The executable TG-F001–006 catalogue passed all six cases and 53 assertions in a clean arm64 release run. The build-bound report is in integration `.build/evidence/p0-fixtures-integrated/report.json`. A separate merged replay passed 15 Swift and 10 Python T-IPC-01/02/03/05 cases. The [colour and durability matrix](../docs/p0-colour-durability-acceptance.md) adds threshold, alpha, immutable source, candidate publication and canonical serialization checks. The package refused unsupported media tags and dimensions, cadence and duration limits. The [packaged IPC check](../docs/p0-ipc-acceptance.md#packaged-cancellation-and-worker-recovery) passed for acknowledgement timing, hung worker containment, crash and recovery. The packaged still matrix preserved originals across alias refusal, cancellation and exact relink. The coordinator passed 28 write fault injections across manual grades, approval and Remember. See the integrated G-P0 checkpoint. |
| Theme history checkpoint | The native still theme inspector verified reasoned revocation, historic example access, default rollback and a separate project pin change. The accepted grade and recipe survived. The [desktop record](../docs/development-evidence.md#native-theme-evidence-revocation-rollback-and-pinning) links the reopened SQLite result. |
| Linked video recovery | On the Mac, a mismatched file left the previous preview visible, prompt dismissal preserved a Locate Original action, and Play and Export stayed disabled. Relinking the matching original resumed the intended frame and the next seek. An independent check found one added external bookmark and no grade mutation. |
| Still and LUT publication recovery | PNG/JPEG uses an identity-bound journal. Six injected cases passed around rename and receipt, including cancellation and replacement-file refusal. LUT folder publication now journals both file digests and the directory identity and passed the automated recovery cases. Physical power-loss scenarios remain open. |
| Next work | Restore Xcode first, then follow the [next stage plans](../docs/next-stage-plans.md): N1 release cleanup and N2 crash-safe edits, then the N3–N5 usability stages, batch grading, theme sharing, suggested protection and the Photos extension. Plugins (P5) and Windows (TG-080) are deferred. Prioritise A1 publication and live jobs. In parallel, collect rights-cleared moving footage and briefs for Match Look and review retained skin, brand and background detail after decoding the exports. T-UI-03 VoiceOver and system Reduce Motion remain open. The remaining P2 media and TG-068 presentation/performance checks are recorded in the linked [release audit](../docs/tg-071-release-readiness.md). Native CPU fallback, keyboard split, linked-source validation and the separate managed-copy review passed locally. The app only admits physical retirement for eligible still copies in fresh schema-3 libraries. Confirmed retirement is verified in synthetic coordinator tests. G-P3 needs authorized moving footage and held-out human judgments. The 54-requirement audit in `docs/tg-071-release-readiness.md` tracks the remaining desktop, privacy, portability and distribution gates. Live Final Cut work remains deferred. |

For replay and grading checks, inspect `apps/macos/ThemeGrade/Sources/StillWorkflowVerification.swift` and `VideoWorkflowVerification.swift`, then `tools/themegrade`. Read sections P1/P2 in 27 and G-P1/G-P2 in 23 for required evidence. For video export use `VideoExport.swift`, `ExportSnapshot.swift`, `packages/ThemeGradeMedia/Sources/VideoEncoder.swift` and `packages/ThemeGradePersistence/Sources/ExportRecovery.swift`. The repeated export logs are `.build/evidence/p2-60s-uhd.log` and `.build/evidence/p2-60s-portrait.log`.

For appearance locks, start with 05 section 5, 06 sections 7 and 8, and TG-051 in 16. Read `LocalGrades.swift` and `AppearanceLocks.swift` in persistence, `ColorRenderer.swift` in core, and `AppearanceLockFrameRenderer.swift` and `VideoAppearanceLockControls.swift` in the app. The combined packaged proof is under `.build/evidence/p4-workflow/` in `p0-p4`. Renderer timings are under `.build/evidence/p4-spatial/`. Earlier focused lock, helper and diagnostics checks are under `.build/evidence/p4-lock-analysis/`. For database migration consult `docs/tg-067-migration-recovery.md`, `LibraryMigration.swift` and the packaged archived replay. For sandboxed bundled analysis, see `apps/macos/AnalysisHost` and `packages/ThemeGradePlanning/Sources/BundledAnalysisHost.swift`. For tracked review, see 06 sections 4 and 5 and `docs/tg-048-native-publication.md`. For the host check, see 11 sections 5 and 6, `apps/macos/ThemeGrade/Sources/FCPEditorExportVerification.swift`, `FCPReturnWorkspace.swift` and `packages/ThemeGradePersistence/Sources/FCPXMLExportJob.swift`. Keep desktop checks in the existing main app window and use headless smokes for other builds.

## 1. What to give a coding agent

Resume from the checkpoint above and verify Git, the packaged app and its evidence. The original specification files and source register are available through `docs/spec/`. The implementation prompt below records the original starting sequence for a fresh checkout.

The first implementation does not need the user's camera, private footage, API key, Final Cut installation or a downloaded research model. It does need an appropriate development environment to build the Mac UI; portable core/worker/contract work can proceed elsewhere. Actual Mac/Metal/FCP gates must run on a Mac before being marked complete.

## 2. Copy-and-paste implementation prompt

The text below is an ordinary project instruction for the coding agent. It does not override the developer environment's permissions or safety controls.

~~~text
Implement ThemeGrade from the Markdown specification pack in docs/spec/.

Goal: a standalone Mac-first AI colourist for stills and short cinematic
videos, with theme-specific feedback/memory, reproducible immutable grades,
bounded optional vision-language planning, and staged Final Cut/Resolve
interoperability.

Read the current checkpoint in 17_CODEX_HANDOFF.md, then recheck the
workspace and Git state. Read 01_PRD.md, 02_SCOPE_AND_DECISIONS.md,
04_SYSTEM_ARCHITECTURE.md, 16_IMPLEMENTATION_BACKLOG.md and P0 in
27_STAGE_PLANS.md. Use 28_SETTINGS_CATALOGUE.md for setting ownership.
Before implementing a subsystem, read its authoritative domain document,
the relevant 09 data contracts, 13 protocol, 14 tests and 19 fixtures.

Begin TG-000. Inspect the actual host and tools. Record installed versions,
baseline lock resolution and unavailable platform checks. After that gate,
create or reuse the implementation repository and build commands in TG-001.
Implement the P0 vertical slice with a generated sRGB fixture, CPU renderer, durable recipe,
native viewer where supported, and close/reopen replay.

Continue in dependency order through P1. Preserve the contracts and do not
replace the renderer with generative image editing. Source bytes are
immutable. Every candidate must become an immutable unapproved GradeVersion
before pairwise feedback. Choosing, approving and teaching are distinct.
Filter by theme before retrieval/training. Project semantic revision guards
must reject stale mutations while append-only candidate/evidence/job writes
do not invalidate sibling comparisons.

Use the recorded planner only for its explicitly labelled test/demo path.
Manual grading, reference fitting, memory and replay must work without a
provider. The optional real cloud adapter is a later P2 capability with
native credential handling; never put a key in the worker or repository.
Do not download unverified research weights or introduce a cloud backend.

Implement real source files and meaningful tests; do not stop at a mock UI,
empty function stubs or a plan. Keep each task reviewable. Record task ID,
changed modules, commands actually run, results and unrun platform gates.
Update the task log only after evidence exists.

When a routine detail is unspecified, choose a conservative implementation
consistent with the contracts and record it. If documents conflict on
mathematics, hashes, time mapping, scope or serialization, stop only that
dependent path, report the conflict and create an ADR/fixture resolution.
Continue independent work. Do not invent capabilities, measurements or
approval to publish externally.

At each phase gate, run the required checks and provide the executable
artifact, limitations and exact next tasks. Continue the authorized backlog
when the environment permits; keep unavailable optional capabilities visibly
disabled. Do not mark Mac/Metal/host tests passed on a non-Mac host.
~~~

## 3. Reading order by implementation task

| Work | Read first | Why |
|---|---|---|
| Bootstrap/vertical slice | 02,04,05,09,13,19,21,27 P0 | Fix runtime, recipe and storage semantics before UI grows |
| Still workflow | 01,03,05,07,10,14,27 P1,28 | User actions, reference fitting, approvals and export |
| Planner/agent | 07,08,09,13,22 | Bounded proposals, frozen context, credentials and scope |
| Video/masks | 05,06,10,12,19 | Exact time, pixels, mask revisions and resource limits |
| Learning | 07,09,15,19 | Eligibility, reproducible solver, validation and evidence |
| Editor exchange | 10,11,13,14 | Representability, exact supported subset and host gates |
| Release | 14,18,21,22,23,24 | Integrity, packaging, limitations and traceability |

Read 20 to understand precedent and dependency availability. Its research descriptions are not executable contracts and must not replace the explicit baseline algorithms. Read 25 only when starting an approved extension; it must not cause P0 scope expansion.

## 4. First vertical slice in exact order

Start after TG-000/TG-001. Use the TG-002 contracts and dependency graph in 16 to identify which work can proceed concurrently.

1. Create shared types for UUIDv7, RationalTime, profiles, OpsV1 and RecipeV1. Validate the identity fixture and reject unknown fields/operations.
2. Extract and run the fixture generator from 19. Record its actual generated hashes. The raw float fixture is a test input, not an advertised end-user format.
3. Implement CPU decode → fixed operations → encode. Verify +1 EV on linear 0.125 gives 0.25; verify the two output encodings in 05.
4. Expose the checked C ABI. Add a render command that reads a recipe and fixture and writes a lossless test output with diagnostics.
5. Implement ContentStore and SQLite tables/migrations. Install both the main DDL and the generated immutability triggers described in 09.
6. Implement commands/revisions/idempotency and persist a GradeVersion. Close/reopen, reconstruct dependencies and reproduce the render without inference.
7. Implement framed transport and durable job lifecycle. Add the labelled recorded planner and materialize two immutable siblings with unchanged active state. Verify P0 comparison prerequisites through the coordinator.
8. Build the smallest native viewer around the real renderer. Commit an exposure adjustment, close the app, reopen the grade offline and check the exact fixture result and original digest. Consolidate G-P0 at TG-013.

P1 adds full gesture drafts and history, comparison judgments, theme-scoped approval and reuse on a second still. P1 verifies that a separate theme cannot retrieve approved evidence from the first theme.

This sequence intentionally exposes storage, colour and state defects while the UI is still small. Do not begin with a many-screen design that cannot reproduce a grade.

## 5. Required repository commands

TG-001 must provide these command names through a documented root script or task runner:

| Command | Expected behaviour |
|---|---|
| bootstrap | Check toolchain, create isolated dependencies, produce exact version/lock report |
| contracts | Validate schemas, parse golden payloads, check cross-language hash/time/profile fixtures |
| fixtures | Generate deterministic synthetic media/manifests into a build directory |
| test-core | Run CPU maths/ABI tests; run Metal parity only on supported Mac configuration |
| test-worker | Run deterministic analysis, solver, transport and failure fixtures |
| test-native | Run persistence/coordinator/media/UI tests appropriate to the host |
| benchmark | Run selected named benchmark suite and write a reproducible report |
| package | Build a development or production app bundle with explicit build type |
| check-spec-links | Verify local Markdown references, contract IDs and documentation integrity |

Do not use a successful command exit to hide skipped mandatory tests. Machine-readable output must distinguish pass/fail/skipped_with_reason. No command should require a provider key merely to run the deterministic baseline.

## 6. Concrete defaults and what can be decided locally

The core stack, schemas, colour math, operation order, time representation, scope rules, feedback kinds, job lifecycle and export strategy are already decided. They are not questions to send back to the user at the start of coding. The user can later choose a provider/model and supply real footage for evaluation.

The coding agent may choose Swift type names, internal view decomposition, test-framework wrappers, UI spacing and efficient buffer allocation, provided the observable contracts stay intact. It may simplify a nonessential animation or postpone a cosmetic panel without changing phase acceptance.

The agent must not silently choose a different colour space, invert a different transfer function, replace full-RGB locks with a soft prompt, treat “selected” as “liked,” mix themes in an index, remove unsupported operations on import, or call a model during rendering. Those change product meaning and require a versioned decision.

## 7. Handling a non-Mac development host

A Linux/Windows coding environment can implement and run portable C++ CPU rendering, Python analysis, JSON contracts, SQL fixtures and bundle logic. It cannot validate SwiftUI/AVFoundation/Metal/FxPlug behaviour by inspection. Keep native interfaces real and buildable; report platform tests as pending and provide exact commands to run on the Mac.

Do not substitute a browser demo for the native application without an explicit scope change. A browser prototype could illustrate the workflow but would not satisfy the native media/export/plugin requirements. The user's M2 Pro is a target for later actual measurements; no benchmark should be inferred from its name. The RTX machine is optional research capacity, not a required service.

## 8. Handoff report after each coding session

Report the most important outcome first, followed by implemented task IDs, changes affecting behaviour, actual test evidence, known limitations and the next dependency-unblocked tasks. Link the real files/build artifacts. Include failures and unrun gates. A good checkpoint says “P1 still import/replay works; these numerical and persistence tests pass; video export has not been implemented,” rather than “the AI colourist is ready.”

If a future implementation needs a signing identity, provider credentials or actual editor access, finish all safe code/fixture work first and request only the specific missing input at that gate. Do not ask for those inputs before the deterministic first build is useful.

