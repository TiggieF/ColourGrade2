# ThemeGrade — Phase and Release Gates

Version: 1.0.0-spec. Every gate below is a requirement to verify, not an achieved status. Required test IDs come from [14_QUALITY_AND_TEST_PLAN.md](14_QUALITY_AND_TEST_PLAN.md). Optional capabilities may remain disabled with an accurate manifest; they may not be simulated and described as supported.

## 1. Gate vocabulary

**Implemented** means real code exists. **Verified** means the named checks actually ran and passed in the required environment. **Supported** means the shipped capability has passed its release gate and its limits are stated. A paper, vendor capability, parser fixture or successful compilation is not a substitute for a ThemeGrade end-to-end result.

Gate reports contain build/commit, OS/device/toolchains, dependency lock, schema/engine versions, fixture/corpus hashes, commands, pass/fail/skipped cases, observed limits and unresolved defects. Required skips prevent the affected gate from passing. A missing optional cloud key affects that adapter's live capability, not manual grading/replay.

Shared test IDs run their phase-applicable subcases. For example, T-COLOR-06 covers global/LUT Metal parity in P1 and mask parity in P3; T-DATA-07 covers artifact/cache retention in P1 and actual bundle round trips in P2/P4. A later-phase subcase is not pulled into an earlier gate by sharing a test ID. Every required subcase must pass by its final assigned phase.

## 2. G-P0 — deterministic foundation

Required deliverable: executable CPU renderer, shared contracts, database/content store, coordinator, jobs/IPC, labelled recorded planner and minimal native viewer where the app gate is run.

Required evidence:

- T-COLOR-01/02/05 and applicable LUT sampling fixtures meet numeric bounds.
- T-DATA-01/02/04/06 and T-IPC-01/02/03/05 pass.
- Candidate materialization creates all immutable comparison targets without changing active pointers or semantic revision.
- A generated still is adjusted, saved, closed/reopened and reproduced offline.
- No source write, arbitrary tool execution, unknown-profile guess or fake live-inference claim occurs.

Portable foundations may be verified separately on a non-Mac host; G-P0's native vertical slice remains pending until built/run on the target platform.

## 3. G-P1 — usable still product

Required deliverable: supported still import/export, manual controls, comparisons, versions, themes, approved source/result memory, deterministic retrieval/reference fitting, LUT export and accessible workspace.

Required evidence:

- All P1 cases in 14 pass, including T-REPRO-01 and T-INTEG-01.
- CPU/Metal parity passes on the tested Mac backend; a supported CPU fallback is recorded.
- Import → reference/manual grade → compare → revise → approve → remember → reopen → export completes with real media.
- Add to theme produces the intended version/pin or an explicit recoverable pending state. Existing approved grades do not change.
- Selection/export are not learned approval. Foreign active evidence count is zero. Rules-only duplication has fresh target-theme evidence IDs.
- Unsupported reference facets and input profiles are accurately disabled/rejected.

Live vision-language inference and video are not required to call this a P1 still product. They must not appear as supported until P2.

## 4. G-P2 — short video and language integration

Required deliverable: exact frame/time mapping, stable per-shot grade, preview/playback, supported audio/video export, scoped conversation orchestration, native optional cloud adapter, bundles and recoverable jobs.

Required evidence:

- T-VIDEO-01/02/03/04, T-MEDIA-01–08 and T-IPC-04–07 pass for the required format matrix.
- All media owner fixtures M01–M15 are covered, including repeated occurrences, handle boundaries, unsupported audio and disk exhaustion.
- Supported exports preserve source timing or explicitly perform the selected CFR conversion; PCM-master sync meets the one-sample gate.
- Output profile/tags match the actual transform; a ProRes/PNG quality report is separate from pre-encode colour conformance.
- T-MODEL-01/02/04 and credential/disclosure tests pass. T-MODEL-03 is required before the configured live adapter is enabled/advertised as tested.
- A stale or cancelled proposal cannot apply. A running export reproduces its frozen snapshot despite subsequent edits.
- Preview/export performance is measured on the target hardware, and actual supported limits are recorded.

A build without a configured live provider can pass the deterministic video subsystem gate while listing live-provider capability as disabled/unverified. It cannot claim demonstrated real-AI grading quality from recorded responses.

## 5. G-P3 — local control and personalization

Required deliverable: reviewed masks, tracking/correction, local layers/time ranges, full-RGB appearance locks, theme preference pipeline and evaluation harness.

Required evidence:

- T-COLOR-04/06/08/09 and T-VIDEO-05/06 pass on synthetic and authorized moving-footage cases.
- Final export cannot use an unreviewed mask revision. A changed mask creates a new dependency/version.
- Protected full-coverage pixels match the pinned baseline; conflicts/occlusions are surfaced instead of quietly weakened.
- All T-LEARN cases pass; insufficient evidence, neither/tie, revocation and stale training are exercised.
- The deterministic solver converges/repeats on its fixtures. Production activation obeys the held-out gates in 07.
- B3/B4 comparison and local/temporal evaluation are run on a real held-out corpus before claiming improved personal ranking or robust tracking. Report uncertainty and failures.

If a ranker does not meet its activation gate, ship structured memory/retrieval and keep that ranker inactive. This is a supported fallback, not evidence that ranking improved. If moving-footage mask validation is absent, automatic tracking remains experimental/disabled for final export.

## 6. G-P4 — v1.0 standalone release with FCP exchange

Required deliverable: all P0–P3 required capabilities, the tested FCPXML cuts-only profile, portable bundles, production helper isolation, packaging and complete limitations/traceability report.

Required evidence:

- T-INTEG-02/03 pass in an actual named Final Cut version using the `fcpxml_1_10_cuts_v1` profile. Unsupported transitions/retimes/nesting are rejected or handled only by the explicit fallback in 11.
- Rendered-media/LUT handoff is checked in a named Resolve version; editable OFX is not claimed at this gate.
- T-REPRO-02, all required T-SEC cases and T-PACK-01/02/03 pass on the signed distribution.
- The production helper's absent network/DB access is tested under shipped entitlements, not inferred from architecture prose.
- Crash/migration/disk-full recovery retains usable project state; required dependencies survive cache cleanup.
- Resource/performance report from 12 states actual hardware, settings and achieved/unachieved targets. Disabled capabilities match the UI.
- Every FR in 01 has an implementation/evidence entry or a scope-approved deferral in 24; P5/extension requirements are clearly separate.

No unresolved source-corruption, wrong-profile, cross-theme-leakage, stale-apply, protected-region, timing/audio-loss or unsafe-migration defect is acceptable. Cosmetic defects may be documented if they do not block core accessibility or the intended workflow.

## 7. G-P5 — editable host effects

Required deliverable: separately packaged FxPlug and/or OFX wrappers sharing the renderer and recipe contract, with actual host/version support declared per wrapper.

Required evidence: T-INTEG-04 random-order/tile/concurrency/proxy tests; saved host project reopen; recipe/dependency persistence; CPU/Metal/host parity; no network/model/tracker state advancement in render callbacks; correct host colour/time mapping; clean installation/uninstallation without losing standalone projects. A wrapper can release for one tested host while another stays disabled. A Workflow Extension alone does not satisfy the pixel-effect requirement.

## 8. Capability manifest

Each build emits a machine-readable manifest. Required fields are app/build/commit; deployment target; schema/engine versions; enabled codecs/profiles; supported export presets; worker/adapter versions; optional model identities; host profiles; resource limits; test-report digests and capability status. Status values are defined in 25.

The About/Diagnostics view presents a concise human-readable version. Import/export preflight consults the manifest rather than an optimistic hardcoded feature list. A failed capability self-test disables only that capability and gives the user a useful explanation.

## 9. Evidence to retain

Retain the release source commit, dependency locks, generated-fixture manifest, app checksum/signing record, test summaries, representative failure cases, host matrix and user-facing limitations. Preserve evaluation splits and experiment metadata for any quality claim. Do not include private footage or credentials in public release artifacts by default.

After release, a regression in colour/time/recipe semantics requires a versioned fix and replay analysis. A cosmetic change requires only relevant UI checks. Keep gates tied to concrete risks rather than expanding them into unbounded testing.
