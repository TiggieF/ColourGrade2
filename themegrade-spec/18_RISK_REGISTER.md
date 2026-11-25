# ThemeGrade — Engineering Risks and Decision Triggers

Version: 1.0.0-spec. These are implementation risks to resolve with evidence, not claims that a prototype has already passed. Owners refer to repository responsibilities rather than people. Severity describes impact if the fault reaches a user; probability is deliberately not invented before implementation.

## 1. Release-blocking risks

| ID | Failure and user impact | Prevention and detection | Owner / release evidence |
|---|---|---|---|
| R01 | Unknown Log/HDR footage is treated as SDR, giving an apparently graded but fundamentally wrong image. | Reject unknown or unsupported input profiles; show the declaration and transform chain; use known-profile fixtures and metadata contradiction tests. | Colour + media; T-COLOR-01 and T-MEDIA-01. |
| R02 | Preview and export use different transfer functions or a transform is applied twice. | Separate working, preview-view and export profiles; render a shared chart through both routes and compare decoded output within codec tolerance. | Renderer + export; T-COLOR-07 and T-MEDIA-05. |
| R03 | “Use my last look” copies shot-specific exposure or white balance into incompatible footage. | Store source/result pairs and technical-correction fingerprints; adapt on the new source; exact replay and adaptation are different commands. | Learning; T-LEARN-04 and held-out adaptation evaluation. |
| R04 | A rejection or local correction poisons a whole theme or another theme. | Explicit scope, hard theme filter before retrieval, immutable evidence manifests, no training label from selection/export. | Learning + data; T-LEARN-01/02/03. Zero leakage required. |
| R05 | A changed theme silently changes an already approved film. | Projects pin theme versions; approved recipes are immutable; updates require an explicit new working grade. | Coordinator; T-DATA-03 and T-REPRO-01. |
| R06 | Model output applies to a different clip/version after a slow request. | Snapshot IDs, revisions, source/mapping hashes; compare again inside the commit transaction; stale result cannot apply. | Coordinator + IPC; T-IPC-04. |
| R07 | Independent per-frame decisions create brightness/hue flicker. | Shot-level recipes, bounded explicit keyframes, precomputed masks; no model call in render loop; motion-compensated temporal evaluation. | Video; T-VIDEO-03/04 and 15 temporal report. |
| R08 | A person mask drifts, jumps or fails through occlusion. | Confidence/review spans, manual corrections, immutable mask revisions; no unsupported extrapolation beyond an unreviewed tracking gap. | Tracking; T-VIDEO-05/06. |
| R09 | “Keep the face unchanged” is interpreted as a soft suggestion. | Appearance lock restores a pinned baseline within a specified mask/range; validator and pixel-level tests enforce it. | Colour + video; T-COLOR-08. |
| R10 | A LUT export silently drops masks, time changes, locks or texture. | Structural representability validator; export report states supported operations; disable inaccurate LUT-only export. | Export; T-INTEG-01. |
| R11 | FCPXML changes the edit, loses media links, or returns the wrong repeated source occurrence. | Explicit supported subset, clip-instance IDs, rational timeline mapping, duplicate timeline export, fixture and real-host round trip. | Integration; T-INTEG-02/03. |
| R12 | Frame timing, orientation, audio sync or channel layout changes during grading. | Source PTS map, audio strategy and transform metadata recorded; native decode/encode fixtures and post-export validation. | Media; T-MEDIA-02/03/04. |
| R13 | A crash leaves a project pointing at a partial blob or a partial movie marked complete. | Staged writes, hash verification, atomic publication, transaction receipts, job leases and interrupted-state recovery. | Data + jobs; T-DATA-05 and T-MEDIA-06. |
| R14 | Malformed files, model-generated paths or imported bundles escape their allowed locations. | Bounded parsers, path normalization/no-follow access, authorized job roots, restricted model edit algebra and bundle extraction limits. | Platform; T-SEC-02/03/04. |
| R15 | Provider keys or private footage appear in logs or exported project bundles. | Native Keychain service, derivative-only request manifest, redacted diagnostics, bundle exclusion rules and secret-canary tests. | Platform + planner; T-SEC-01. |
| R16 | Bundled native/Python dependencies cannot run on the deployment target or survive signing. | Build a minimal signed app/helper early; pin and hash dependencies; fresh-machine offline launch and code-sign verification. | Packaging; T-PACK-01/02. |

## 2. Product-quality and delivery risks

| ID | Risk | Response and decision trigger |
|---|---|---|
| R17 | An LLM sounds convincing but chooses poor grading values. | Measure rendered outcomes, not explanations. Keep manual controls, compare against reference-only and fixed-LUT baselines, and disable auto-selection if its held-out benefit is absent. A proposal remains reviewable. |
| R18 | A small user's dataset cannot train a useful ranker. | Ship structured memory/retrieval first. The ranker stays inactive until eligibility and validation gates in 07 pass. Do not describe stored history alone as learned improvement. |
| R19 | A “cinematic” reference differs in lighting, lens, set, subject or camera movement that colour cannot recreate. | Identify transferable facets and surface uncertainty. Preserve scene content; return the achievable colour adjustment and concise limitations. Evaluate with varied sources rather than only matching source/reference scenes. |
| R20 | The app becomes a second full NLE and misses its purpose. | v1 is a grading workspace for stills and short footage, with a limited clip/time view. Editing, audio mixing, titles and arbitrary compositing stay in the editor. New scope must show grading value and a phase owner. |
| R21 | CPU/Metal/plugin numerical differences undermine reproducibility. | Version mathematical semantics; preserve CPU reference; maintain tolerance-based parity fixtures, including out-of-order/tiled renders. Exact recipe replay is not a promise of byte-identical lossy encodes. |
| R22 | Reference fitting optimizes a global histogram by corrupting skin or sky. | Limit parameters; distinguish semantic regions when available; show candidates; evaluate skin/local preservation and reference mismatch instead of a single global-distance score. |
| R23 | User taste changes or contradictory preferences accumulate. | Versioned theme evidence, named variants, explicit rule conflicts, revocation and comparison history. Older projects retain their old theme pins. No opaque irreversible “training” switch. |
| R24 | A model ID changes behaviour or disappears. | Pin the resolved identity where available, store normalized proposals and recipes, run capability tests, and keep provider selection outside render recipes. Existing exports/replay never require re-inference. |
| R25 | Downloaded research weights are unavailable, restricted or too large. | No research weights in the critical path. Adapter-specific license/runtime gates and a working deterministic baseline precede any download. |
| R26 | Large videos exhaust unified memory, scratch disk or thermal headroom. | Proxy/chunk processing, bounded queues, disk preflight, memory-pressure handling and measured performance on the target Mac. Advertise only tested limits. |
| R27 | Users cannot understand why a theme changed. | Show exact evidence and version differences; distinguish confirmed rules from suggestions; “why this?” cites actual examples/feedback IDs and short actions. Never invent evidence. |
| R28 | Comparison tests appear successful because adjacent frames leak into train/test. | Split by source sequence and capture session before sampling frames. Evaluate held-out sources; report per-user/theme uncertainty. |
| R29 | A long specification is mistaken for an implemented product. | Label all benchmarks as targets, maintain a capability manifest, and mark each backlog item with test evidence. Mock planner UI is visibly labelled. |

## 3. Decisions requiring a new ADR

Create a new decision entry before changing the working colour space, profile semantics, operation order, recipe hash coverage, timebase representation, evidence eligibility, theme isolation, plugin portability format or source mutation policy. State the current problem, options, chosen behaviour, migration impact and fixture changes. A library version update that preserves semantics may be a lockfile change; an update that changes numerical results requires replay analysis.

An implementation may simplify UI arrangement, choose internal filenames or improve performance without an ADR when contracts and outcomes remain unchanged. Avoid asking the user to decide routine implementation details already covered by the specification.

## 4. Stop/go rules

Stop release when a source can be overwritten by a grading operation, a cancelled/stale result can apply, cross-theme evidence leaks, a protected region changes beyond its defined tolerance, a supported export loses timing/audio, or a schema migration can destroy the only valid project copy. These are correctness failures.

Keep an optional capability disabled when its benefit or runtime is unproven. Examples: learned ranker, cloud adapter, a particular tracking model, FCPXML feature outside the tested subset, or a new camera transform. A disabled optional capability must not block supported manual grading/replay.

Do not stop P0/P1 because the user has not supplied a camera profile, a large training corpus or provider credentials. Generated SDR fixtures and a labelled recorded planner are sufficient to implement and validate the initial foundation.

## 5. Risk review cadence

At each phase gate, update this register with status (`open`, `mitigated`, `accepted limitation`, `closed`), owner, evidence path and next action. A risk is mitigated by a test/report or a shipped constraint, not by a statement that a component “should handle it.” Preserve dated decisions so later coding agents can understand why a limitation exists.

The test IDs above are defined in [14_QUALITY_AND_TEST_PLAN.md](14_QUALITY_AND_TEST_PLAN.md). Research uncertainties are documented separately in [20_RESEARCH_AND_SOURCE_REGISTER.md](20_RESEARCH_AND_SOURCE_REGISTER.md); neither a vendor claim nor a paper benchmark proves this implementation works.
