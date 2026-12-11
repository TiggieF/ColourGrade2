# ThemeGrade — Stage Plans and Acceptance Evidence

Planning revision 1.1.0, 25 November 2026. Start at [P0](#p0--prove-offline-replay). [16_IMPLEMENTATION_BACKLOG.md](16_IMPLEMENTATION_BACKLOG.md) owns task dependencies and [23_RELEASE_GATES.md](23_RELEASE_GATES.md) owns phase exits. Every slice below is planned. Slices group existing tasks for integration and demonstration. A task can start as soon as its own dependencies are verified, even while a sibling slice is open. The same test can provide evidence for multiple slices when the build, configuration and subcase match.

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

The [Match Look stage plans](../docs/match-look-stage-plans.md) cover the proposed photo/video reference workflow, selective colour transfer and customer validation using exported results.

| Stage | Start and parallel opportunities | Demo and exit |
|---|---|---|
| P0 | TG-000, then TG-001/002. Start CPU, storage and transport branches at their verified task frontier. | Real generated still, immutable saved recipe and offline reopen on Mac. TG-013 / G-P0. |
| P1 | Enter after TG-013. Theme bootstrap can begin before full preview, then joins history/feedback. | Import, compare, approve, remember, reopen and export a still. TG-029 / G-P1. |
| P2 | Enter after TG-029. Once video import is verified, audio is its own branch. | Grade a short clip, compare a scoped revision and export an exact pinned version. TG-046 / G-P2. |
| P3 | Local work starts after TG-046. Ranker eligibility/solver may start earlier once TG-021 and TG-022 pass. | Reviewed moving mask, lock proof, sound preference eligibility and honest evaluation. TG-058 / G-P3. |
| P4 | XML parse/mapping can start after TG-046. Replacement rendering also needs TG-049. Full release needs TG-058 and the distribution evidence. | Certified Final Cut return, Resolve file/LUT check and clean Mac release install. TG-071 / G-P4. |
| P5 | FxPlug and OFX independently become eligible after TG-071. | Per-wrapper native host proof. TG-076 / G-P5. |
| R | After TG-071 and any task-specific dependency. | An independently validated capability contract for the chosen extension. |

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

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P5-A Final Cut · TG-072, optional TG-074 | Load a saved grade in FxPlug with actual host profile/time/geometry mapping. If selected, validate a separate Workflow Extension handoff. | Exercise reopen, random-order requests, proxies, eligible recipe dependencies and installation on the named host. T-INTEG-04. |
| P5-B Resolve · TG-073 | Load a saved grade through OFX in supported Resolve contexts. | Exercise tiled, concurrent and out-of-order requests, saved parameters/dependencies, mapping and unsupported-context behaviour. T-INTEG-04. |
| P5-C Distribution and conformance · TG-075, TG-076 | Check renderer parity and packaging against the standalone grade. | G-P5 permits a wrapper release for one verified host. Scope that release report and manifest to its actual matrix. Keep the complete two-wrapper backlog tasks open until their listed dependencies pass. |

## Research and later capabilities

Use [25_ADVANCED_EXTENSIONS.md](25_ADVANCED_EXTENSIONS.md) for extension readiness. Keep each capability versioned with its own defaults, artifacts, replay compatibility and launch decision.

| Task | First proof and required decision |
|---|---|
| TG-077 Camera Log, wide gamut and HDR | Choose one documented camera/profile and representative chart before generalizing. Validate transform order, viewing/output assumptions, metadata and reimport. Record supported profile pairs individually. |
| TG-078 Texture | Freeze the seed/time/coordinate and tile/halo contract. Validate impulse/ramp, random-order and full-frame/tile parity. Record render/plugin and LUT representability separately. |
| TG-079 Learned reference or local planner | Select a licensed, pinned and runnable adapter. Test output through bounded recipes and compare with the relevant deterministic baseline on the predeclared held-out set. |
| TG-080 Windows feasibility | Prove portable recipe/bundle replay on the target OS and document the native shell, media, GPU, security and packaging capabilities that still need their own contracts. |

## Out of scope for this planning revision

Implementation and application acceptance remain future work. Product scope continues to follow [02_SCOPE_AND_DECISIONS.md](02_SCOPE_AND_DECISIONS.md). [17_CODEX_HANDOFF.md](17_CODEX_HANDOFF.md) records the active stage and exact next evidence.
