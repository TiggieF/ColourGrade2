# ThemeGrade — Dependency-Ordered Implementation Backlog

Version: 1.0.0-spec. This is a coding backlog, not a delivery-date estimate. Each row is an independently reviewable work package; split it further if the implementation cannot be completed and verified in one focused change. P0–P4 define v1.0. P5 and R are separately gated. All tasks start as **not implemented**.

[27_STAGE_PLANS.md](27_STAGE_PLANS.md) groups these tasks into demonstrable slices. Its slice names label evidence checkpoints. The dependency column below determines whether a task can start. [28_SETTINGS_CATALOGUE.md](28_SETTINGS_CATALOGUE.md) identifies setting owners and their first stage.

## 1. Working rules and definition of done

Use [02_SCOPE_AND_DECISIONS.md](02_SCOPE_AND_DECISIONS.md) as the contract ledger. Every task must produce actual source/configuration/fixtures in the repository, run the relevant tests, and record limitations. Documentation alone does not complete an implementation task. A mock is permitted only where explicitly named and visibly labelled.

A task is done when its deliverable compiles/runs in the applicable environment, its acceptance evidence passes, new contracts are represented in schemas/fixtures, failure paths leave the prior valid state intact, and the task log records the code commit and test result. Do not mark an unavailable Mac/host test passed because portable unit tests passed. Do not begin by writing an entire UI around simulated behaviour.

Dependencies in the tables are task IDs. If multiple IDs are listed, all are required unless an optional dependency is stated. Source numbers refer to the corresponding Markdown document. Test IDs are defined in 14. A phase-gate task consolidates evidence; it does not authorize skipping unfinished required tasks.

## 2. P0 — executable foundations

| Task | Deliverable and exact work boundary | Depends on | Spec | Acceptance evidence |
|---|---|---|---|---|
| TG-000 | Inventory host OS/architecture/toolchains; validate candidate dependency pins; write reproducible bootstrap/lock manifest and clearly identify Mac-only gates. No cloud key required. | None | 02,21 | Lockfiles resolve; version report distinguishes installed/validated/unavailable. |
| TG-001 | Create monorepo module boundaries, CMake/Swift/Python build entry points and documented task runner. Add minimal native app target and portable core target. | TG-000 | 04 | Clean bootstrap builds available targets; no runtime download in baseline. |
| TG-002 | Implement shared UUID/time/hash/profile types, JSON Schema files, strict decoders and semantic validators. Define RFC8785 canonicalization and test vectors. | TG-001 | 05,08,09,13 | T-DATA-04, T-IPC-02, valid/invalid fixture parity across languages. |
| TG-003 | Extract and run fixture generator from 19; commit generator/manifests and independent numeric expectations. Never commit fictional media hashes. | TG-002 | 19 | Generated files decode; computed hashes match manifest; deterministic rerun. |
| TG-004 | Implement CPU `tg-color-1` reference engine: profiles, six operations, diagnostic counts, curve extrapolation, canonical LUT-manifest validation/trilinear sampling and final encoding. File-format .cube import/export follows in TG-025. | TG-002,TG-003 | 05 | T-COLOR-01/02/03/05; all C-series applicable analytic fixtures. |
| TG-005 | Expose versioned C ABI with checked frame descriptors, ownership/error handling and Swift wrapper; add deterministic render CLI for fixtures. | TG-004 | 04,05 | Invalid stride/size rejected; fixture render through ABI equals direct core. |
| TG-006 | Implement SHA-256 content store, atomic staging/publication, dependency references and job leases. Keep external sources immutable. | TG-002 | 09,13 | T-DATA-01/02, T-SEC-02; injected publication failure leaves valid state. |
| TG-007 | Bundle SQLite baseline; execute DDL/migrations; repository snapshot/transaction APIs and backup/rollback support. | TG-002,TG-006 | 09,21 | DDL and FKs pass; T-DATA-02/06. |
| TG-008 | Implement ProjectCoordinator command envelopes, semantic revision rules, theme guards, idempotency receipts and immutable grade materialization. | TG-007 | 08,09,13 | T-IPC-03/04; materialize A/B without staling either; pointer changes increment once. |
| TG-009 | Implement framed JSON-RPC server/client, hello/version negotiation, authorized ArtifactRefs and bounded logging. | TG-002,TG-006 | 13,22 | T-IPC-01/02 and path/no-follow tests. |
| TG-010 | Implement durable jobs/attempts, bounded scheduler, cancellation race semantics and worker restart state. | TG-007,TG-009 | 12,13 | T-IPC-05/06/07 on recorded long-running computation. |
| TG-011 | Implement RecordedPlanner and proposal validator using fixed contexts/reserved IDs; materialize returned candidates. | TG-008,TG-009 | 08,19 | T-MODEL-01; invalid paths/IDs rejected; visible mock provenance. |
| TG-012 | Build native shell: project list, one viewer, inspector placeholder, status/error routing, settings and command dispatch. Use actual CPU image output. | TG-005,TG-008 | 03,04 | Shell opens generated fixture, applies +1 EV, saves/reopens same grade. |
| TG-013 | P0 gate report and minimal end-to-end replay demonstration; resolve all P0 contract failures before adding broad UI. | TG-003–TG-012 | 14,23 | G-P0 evidence; no claim of live AI or video support. |

**First demonstrable result:** one generated sRGB still, a numeric exposure adjustment, an immutable saved recipe, restart and identical replay. The test suite already prevents source writes, scope leakage and malformed model edits. This is the foundation for every later feature.

## 3. P1 — usable standalone still grading

| Task | Deliverable and exact work boundary | Depends on | Spec | Acceptance evidence |
|---|---|---|---|---|
| TG-014 | Native PNG/JPEG/TIFF import, profile declaration, orientation normalization, source hashing/bookmarks and identity recipe creation. | TG-013 | 05,10 | T-MEDIA-01/04/07/08 and source immutability. |
| TG-015 | Working preview path, original/graded split, fit/pixel/mobile view, view-profile conversion and cache identity. | TG-014,TG-005 | 03,04,05,12 | T-COLOR-07, T-UI-01; preview geometry/profile correct. |
| TG-016 | Metal backend for global operations and validated LUTs with CPU fallback and numerical conformance. | TG-004,TG-015 | 05,12 | T-COLOR-06; record device, latency and parity. |
| TG-017 | Manual bounded controls, gesture drafts, reset/bypass, reference strength semantics and one commit per gesture. | TG-015,TG-008 | 03,05 | Valid parameter boundaries; cancel draft restores baseline; no uncontrolled history flood. |
| TG-018 | Persistent version history, working/approved pointers, undo/redo branches, compare/restore and recipe diffs. | TG-017 | 03,09 | T-REPRO-01, T-DATA-02/03 and cross-session undo. |
| TG-019 | Theme create/select/rename/archive and rules-only duplication with metadata guards and origin provenance. | TG-008 | 03,07,09,13 | FR-013 flow; new theme has independent evidence; archived projects still open. |
| TG-020 | Explicit approval, all FeedbackEvent kinds/scopes, Add-to-theme command sequence, theme version activation and project pin UI. | TG-018,TG-019 | 03,07,09,13 | T-LEARN-01/02/03; partial macro failure shows pending update without lost evidence. |
| TG-021 | Same-source candidate tray, materialized A/B comparisons, equal/neither/retain-current states and reason capture. | TG-011,TG-020 | 03,07,08 | T-LEARN-03; unselected candidate is a valid immutable comparison target. |
| TG-022 | Deterministic source descriptors, same-theme eligibility filtering, distance/tie rules and empty-theme behaviour. | TG-014,TG-020 | 07 | T-LEARN-01/05; exact fixture ordering and zero foreign evidence. |
| TG-023 | Deterministic bounded reference fitter, ImportReferenceAsset/SetReferenceSelection with durable selection history, fit objective/report and candidate generation. | TG-004,TG-014,TG-009 | 05,09,13 | Base/no-improvement and mismatch fixtures; return validated operations, no worker DB writes. |
| TG-024 | Reference facet selection, saved outcome adaptation/replay distinction, parameter-purpose tags and technical fingerprints. | TG-021,TG-022,TG-023 | 03,05,07,08 | T-LEARN-04; unselected parameters remain unchanged under exact facet rules; no claim of independent visual-property preservation. |
| TG-025 | .cube parser/exporter, representability gate, adaptive 17/33/65 grid, manifest and written-file revalidation. | TG-004,TG-014 | 05,10 | T-INTEG-01; approximation thresholds and rejection of local/time/lock recipes. |
| TG-026 | PNG16/JPEG still exporters, alpha/background handling, metadata and atomic output publication. | TG-014,TG-017,TG-006 | 10 | T-MEDIA-05/06; decoded PNG16 identity within one code value. |
| TG-027 | Approved-outcome gallery with source/result pairs, theme/context filters, selected facets and missing-dependency states. | TG-020,TG-022,TG-024 | 03,07,09 | FR-046; replay works without provider; unavailable examples cannot be silently used. |
| TG-028 | Native keyboard/VoiceOver/focus behaviour, comparison labels, useful errors and scope visibility for complete still flow. | TG-015–TG-027 | 03 | T-UI-01/02/03 and all P1 UX scenarios. |
| TG-029 | P1 gate: actual still workflow, offline replay and source/approved pair persistence. Portable bundle implementation follows in TG-043. | TG-028,TG-025,TG-026 | 14,23 | G-P1; real usable still app, no live-provider requirement. |

P1 is a useful product checkpoint. It can preserve and reuse a user's approved visual intent through deterministic fitting and memory before a learned personal model exists. The UI must describe the baseline honestly.

## 4. P2 — video, language and reliable exports

| Task | Deliverable and exact work boundary | Depends on | Spec | Acceptance evidence |
|---|---|---|---|---|
| TG-030 | Native video import/frame index, rational PTS/duration, CFR/VFR detection, codec/range/matrix capability records. | TG-029 | 06,10 | T-MEDIA-01/02; required H.264/ProRes fixtures and unsupported HDR rejection. |
| TG-031 | Bounded decode/proxy service, source-time manifests, working-linear provenance and original-source final render route. | TG-030,TG-016 | 04,10,12 | Proxy/source sample mapping exact; memory bounded; no 8-bit reduction of 10-bit source. |
| TG-032 | Shot-boundary baseline, manual correction, representative frame selection and immutable analysis artifacts. | TG-031,TG-009 | 06 | T-VIDEO-01; flashes/fades/cuts have defined outcomes/review states. |
| TG-033 | Video scrub/play/frame step, timeline range UI, source-to-occurrence mapping and stale-preview labels. | TG-031,TG-015 | 03,06,12 | T-VIDEO-02/03, T-UI-04. |
| TG-034 | Shot-level look adaptation, technical compensation and exact compilation into complete Ops hold keyframes at cuts. | TG-032,TG-023,TG-024 | 05,06 | T-VIDEO-02/03/04; multishot source replay requires no hidden per-shot state. |
| TG-035 | Frozen context builder with current instruction, selected manual reference media/facets/strength, confirmed rules, same-theme source/result pairs, region capabilities and shared image-budget policy. | TG-020,TG-022,TG-023,TG-032 | 07,08 | Context includes mandatory reference/lock/pin data and no foreign active evidence or unrelated transcript; changed reference/options stale older proposal. |
| TG-036 | Conversational revise pipeline, normalized proposals, materialization/application guards and needs_input/no_change handling. | TG-035,TG-011,TG-033 | 03,08,13 | T-IPC-02/04/05, T-UI-04; late result never overwrites active edit. |
| TG-037 | Native Anthropic Messages adapter with configurable model/API registry, bounded tool schema, HTTP fixtures, retries and cancellation. | TG-035,TG-036 | 08,22 | T-MODEL-02/04; no Python credential or arbitrary endpoint; live probe optional until key configured. |
| TG-038 | Provider setup/disclosure, Keychain storage, per-project cloud policy, budget, offline switch and live capability probe. | TG-037 | 03,08,22 | T-SEC-01; T-MODEL-03 when configured; offline manual flow unaffected. |
| TG-039 | Audio decode/trim/priming handling, PCM master route, supported layouts and exact sample-boundary arithmetic. | TG-030 | 10 | T-MEDIA-03; no silent downmix/resample; one-sample impulse sync gate. |
| TG-040 | Frozen ExportSnapshot, ProRes 422 HQ master, original-source render, PTS/audio mux, post-export validation and receipt. Cover repeated-occurrence output identity and exact handle bounds through the native export seam. | TG-031,TG-034,TG-039,TG-010 | 10,13 | T-MEDIA-02/03/05/06; export unaffected by later edits. P2 M12/M14 media proof feeds TG-061's FCP replacement proof. |
| TG-041 | H.264 review export, explicit CFR conversion/resize policies, audio preset and colour tags. | TG-040 | 10 | Codec capability self-test and review-export quality/timing report. |
| TG-042 | Crash/retry/cancel/disk-full recovery across analysis and exports; interrupted-attempt history and staging cleanup. | TG-036,TG-040 | 09,10,13 | T-DATA-05, T-IPC-05/06/07, T-MEDIA-06. |
| TG-043 | Project/theme bundle export/import with manifests, optional managed media, source relinking and required artifact closure. | TG-020,TG-040,TG-006 | 09,22 | T-DATA-07; round-trip supported project without hidden cache dependency. |
| TG-044 | Inspect learned rules/examples, revoke evidence, pending theme update and rollback/pin controls. | TG-020,TG-027 | 03,07,09 | T-DATA-08, T-UI-02; old approved grades remain reproducible. |
| TG-045 | Clipping/profile/temporal diagnostic panel and source-aware controlled-clip metrics; no “cinematic score.” | TG-033,TG-034,TG-040 | 05,06,15 | T-VIDEO-03/04; meaningful diagnostics with assumptions shown. |
| TG-046 | P2 gate: short-video workflow, language adapter contract, audio/timing export, failure recovery and measured preview baseline. | TG-030–TG-045 | 14,23 | G-P2; live AI advertised only for configured tested model. |

## 5. P3 — local control and evidence-based personalization

| Task | Deliverable and exact work boundary | Depends on | Spec | Acceptance evidence |
|---|---|---|---|---|
| TG-047 | Manual region/brush/box masks, normalized source coordinates, raster encoding and correction anchors. | TG-046 | 03,06,09 | T-VIDEO-05; coordinate transforms and alpha/feather fixtures. |
| TG-048 | Baseline optical-flow tracking adapter with bounded chunks, source PTS, forward/backward checks and occlusion/re-entry states. | TG-047,TG-031 | 06,21 | T-VIDEO-05; failure spans explicit; real moving clip review required. |
| TG-049 | Mask review timeline, correction/retrack, immutable revisions and final-export approval gate. | TG-048 | 03,06,10 | T-VIDEO-06; changed mask revision cannot silently alter saved grade. |
| TG-050 | Ordered local colour layers, range/keyframe interpolation and CPU/Metal parity with masks. | TG-049,TG-016 | 05,06 | T-COLOR-04/06/09, T-VIDEO-02; negative-intermediate identity preserved. |
| TG-051 | Appearance locks with pinned baseline DAG, full RGB restoration, overlap conflict and explicit unlock command. | TG-050,TG-018 | 05,06,13 | T-COLOR-08; no silent weakening or recursive dependency cycle. |
| TG-052 | Region-aware planner tools and target ambiguity flow, allowed mask IDs and protected-region enforcement. | TG-051,TG-036 | 03,08 | T-MODEL-04, T-VIDEO-06; unauthorized/unknown target rejected. |
| TG-053 | Pairwise training eligibility, 32-feature extractor and deterministic regularized logistic solver with frozen source-group split. | TG-021,TG-022 | 07,19 | T-LEARN-03/06; finite reproducible solver and exact exclusion reasons. |
| TG-054 | Validation report, ranker artifact registry, inactive/active gates and versioned activation/pinning. | TG-053,TG-044 | 07,09 | T-LEARN-06/07; insufficient/failed model leaves retrieval baseline active. |
| TG-055 | Candidate ranking and bounded informative-comparison selection with skip/tie/neither handling. | TG-054,TG-021 | 07 | T-LEARN-08; same candidate pool controls and no repeated nuisance prompts. |
| TG-056 | Evaluation harness B0–B5, session/source split manifests, task-level metrics and reproducible report generator. | TG-045,TG-052,TG-055 | 15 | Held-out engineering run; real-media/user study unrun clearly marked until supplied. |
| TG-057 | Local-mask rendering/performance tuning guided by measured bottlenecks; memory-pressure and concurrent export/playback checks. | TG-050,TG-056 | 12 | T-PERF-01/02 with actual target hardware configuration. |
| TG-058 | P3 gate: local correction survives motion, locks hold, ranker eligibility/benefit evaluated and limitations documented. | TG-047–TG-057 | 14,23 | G-P3; optional failed ranker disabled rather than presented as improvement. |

## 6. P4 — Final Cut exchange and v1 release

| Task | Deliverable and exact work boundary | Depends on | Spec | Acceptance evidence |
|---|---|---|---|---|
| TG-059 | FCPXML parser for `fcpxml_1_10_cuts_v1`, strict supported grammar, resource references and unsupported-feature report. | TG-046 | 11,22 | T-INTEG-03; no external-entity/network retrieval or guessed flattening. |
| TG-060 | Clip-instance/time/source mapping for supported cuts/gaps/audio; repeated sources remain distinct; preserve original XML. | TG-059,TG-030 | 06,11 | Supported fixture timeline duration/source bindings exact. |
| TG-061 | Per-occurrence replacement render/handles, original-source limits, dependency/export manifests and native audio strategy. | TG-060,TG-040,TG-049 | 10,11 | M12/M14 owner fixtures through T-MEDIA-05 and T-INTEG-02; handles and audio not duplicated. |
| TG-062 | Duplicate-timeline FCPXML writer linking graded replacements; preserve supported audio/edit semantics and create return manifest. | TG-061 | 11 | T-INTEG-02; written XML reparses and source original remains unchanged. |
| TG-063 | Actual FCP host round trip on named version/OS, plus rendered-media/LUT workflow checks in Resolve. | TG-062,TG-025 | 11,15 | Host matrix with screenshots/metadata and exact supported limitations. |
| TG-064 | Harden portable bundle import/export, required dependency closure, extraction limits and missing-engine handling. | TG-043,TG-058 | 09,22 | T-REPRO-02, T-SEC-03; no hidden model/cache requirement. |
| TG-065 | Production AnalysisHost.xpc sandbox/pipe bridge, bundled Python environment and authorized file transfer. | TG-009,TG-058 | 04,13,21,22 | T-SEC-05, T-PACK-01; no worker DB/key/network access. |
| TG-066 | Privacy/secret audit on actual release configuration; endpoint allowlist, diagnostics export and deletion boundaries. | TG-038,TG-064,TG-065 | 22 | T-SEC-01–T-SEC-06 required cases pass. |
| TG-067 | Final migration/backup/recovery suite on previous schema fixtures and interrupted exports; eliminate unsupported destructive paths. | TG-042,TG-064 | 09,13,22 | T-DATA-05/06/07, T-PACK-03. |
| TG-068 | Final target-hardware performance report and capability/resource ceilings; disable any feature whose gate remains unmet. | TG-057,TG-065 | 12,15 | T-PERF-01/02; measured report includes cold/warm runs and failure counts. |
| TG-069 | Signed/notarized distribution, nested-helper verification, dependency notices/SBOM and clean Mac installation. | TG-065,TG-066,TG-067 | 21,22 | T-PACK-01/02/03; no developer tools required to run. |
| TG-070 | User onboarding/help, supported-format/host matrix, export recipes, capability manifest and release limitations. | TG-063,TG-068,TG-069 | 03,10,11,23 | UI matches actual enabled capabilities; no mock/live or HDR/SDR confusion. |
| TG-071 | v1.0 release evidence and traceability audit; mark every FR supported, disabled optional, or explicitly deferred by scope. | TG-058,TG-063–TG-070 | 14,23,24 | G-P4; zero unresolved release-blocking integrity defects. |

TG-061's acceptance includes media fixture **M12** in document 10. The canonical test catalogue groups it under T-MEDIA-05 and T-INTEG-02.

## 7. P5 and research work packages

| Task | Deliverable | Depends on | Gate |
|---|---|---|---|
| TG-072 | FxPlug wrapper, shared recipe parameters, host time/profile/mask artifact bridge and plugin persistence. | TG-071 | T-INTEG-04 on named FCP/FxPlug versions. |
| TG-073 | OFX wrapper with supported Resolve host contexts, threading/tile/random-order handling and recipe persistence. | TG-071 | T-INTEG-04 on named Resolve/OFX versions. |
| TG-074 | Optional FCP Workflow Extension for selection/handoff convenience; no duplicate colour engine or render-time agent. | TG-072 | Actual workflow capability test; extension cannot be claimed as an effect renderer. |
| TG-075 | Cross-host conformance/packaging matrix and disabled-unsupported-host behaviour. | TG-072,TG-073 | CPU/Metal/host tolerance and project-save/reopen evidence. |
| TG-076 | P5 release and editable-host limitations report. | TG-075 | G-P5; standalone remains usable without host plugins. |
| TG-077 | Research separately versioned within-shot lighting correction, Log and RAW photo/video inputs, wide gamut and HDR. | TG-071 | [Match Look 7–11](27_STAGE_PLANS.md#lighting-and-camera-roadmap) and 25 capability checklist. Require lighting, profile, decoder, metadata, replay and export fixtures for each applicable route. Gate HDR delivery separately. |
| TG-078 | Grain/halation effect mathematics, deterministic seed/time mapping and spatial render implementation. | TG-071 | New engine version; tile/random-order/temporal/representability tests. |
| TG-079 | Learned reference or local VLM adapter with verified checkpoint/license/runtime and baseline comparison. | TG-056,TG-071 | Registry, held-out quality, hardware and no-content-change requirements. |
| TG-080 | Windows shell/media/GPU/packaging feasibility with portable bundle exchange. | TG-071 | Independent platform spec and actual runtime test; no Mac-parity claim by assumption. |

## 8. Parallel implementation lanes

After TG-002 freezes contracts, the CPU/render work (TG-003–005) can proceed alongside the content store (TG-006). TG-006 unblocks both SQLite (TG-007) and worker transport (TG-009). Durable jobs and recorded candidate handling then join the applicable coordinator and transport work. The native replay path joins renderer and coordinator proof. In P1, theme bootstrap can run alongside preview work and joins history at approval/feedback. In P2, audio can progress after import while context and playback work rely on the source index. In P3, early ranker work and mask/render work can progress independently until the combined evaluation. Use each task's explicit dependencies at every join.

Do not parallelize incompatible edits to the same schema or operation semantics. The contract owner proposes a change once, updates fixtures, then consumers adapt. Keep a short integration log of changed schema/engine versions and dependent tasks.

## 9. Implementation task record

Use this compact record in the repository issue or task log for every task:

~~~yaml
task_id: TG-000
status: not_started
spec_version: 1.0.0-spec
implementation_commit: null
dependency_lock_digest: null
tests_run: []
tests_unrun_with_reason: []
evidence_paths: []
remaining_limitations: []
next_task: TG-001
~~~

Allowed status values are not_started, in_progress, blocked, implemented_unverified and verified. A blocked task states the specific unavailable dependency/environment and the work that can still proceed. Avoid speculative dates until the first vertical slice has established actual development and runtime constraints.
