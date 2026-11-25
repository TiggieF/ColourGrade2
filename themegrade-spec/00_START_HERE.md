# ThemeGrade — Start Here

**A detailed product and engineering specification for a standalone, theme-specific AI colourist.**

Planning revision **1.1.0**, **25 November 2026**. ThemeGrade is a provisional working name. This pack defines the product, implementation stages, settings, engineering contracts and evidence required for release. The active implementation task is TG-000. Application builds and performance tests are pending.

## 1. The product in one paragraph

Import an original image or short video, describe the look or attach a reference, compare a small set of grades, refine a region/time range, and explicitly approve the result. Save the original/result pair, editable recipe and feedback in a named theme. On later footage, retrieve relevant approved examples and adapt that theme to the new source. Keep accepted projects pinned to their exact grades. Export ordinary graded files, representable LUTs and a tested Final Cut timeline handoff; add editable FCP/Resolve effects in a later phase.

The central distinction is **replay** versus **adaptation**. Replay executes the saved recipe and artifacts. Adaptation proposes a new recipe based on an existing theme and the new footage. Improvement is evaluated from explicit preference evidence; it is not assumed merely because a conversation became longer.

## 2. What has been decided

| Area | Baseline decision |
|---|---|
| Application | Native standalone Mac app, Apple Silicon, macOS 14+ |
| Stack | SwiftUI/Swift 6 mode, portable C++20 colour core, Metal acceleration, bundled Python 3.11 analysis worker |
| Data | Bundled SQLite 3.51.3 candidate baseline, immutable versions, SHA-256 artifact store |
| Initial colour pipeline | Precisely declared SDR sRGB/Rec.709 display interpretation; fixed documented operations |
| Model role | Optional vision-language planner that proposes validated edits; deterministic rendering executes the grade |
| First remote adapter | Native Anthropic Messages adapter with configurable/capability-tested model identity; provider-neutral interface |
| First runnable path | Generated fixtures, manual controls, deterministic reference fitter and visibly labelled recorded planner; no API key required |
| Personalization | Structured theme memory, original/result retrieval and an optional gated small contextual preference ranker |
| Learning boundary | Only explicit theme-scoped evidence updates that theme; selection, export and local correction do not imply durable approval |
| Video | Stable per-shot recipes, exact source time, precomputed masks, reviewed local corrections and baseline appearance locks |
| Integration | Graded media and LUT first; restricted FCPXML return; separate FxPlug/OFX wrappers later |
| Delivery | P0–P4 are v1.0; P5 host effects and broader colour/research capabilities are separate gates |

The language model does not generate a replacement scene or execute arbitrary code. The renderer has a fixed operation vocabulary and precise numerical semantics. A saved grade remains usable when the provider is offline or a model changes.

## 3. Files and their purpose

| File | What it contains |
|---|---|
| [01_PRD.md](01_PRD.md) | Product goal, users, workflows, 54 functional requirements, scope, nonfunctional needs and success criteria |
| [02_SCOPE_AND_DECISIONS.md](02_SCOPE_AND_DECISIONS.md) | Canonical decisions, version/scope/time rules, phase boundaries and conflict ownership |
| [03_UX_AND_WORKFLOWS.md](03_UX_AND_WORKFLOWS.md) | Screens, states, exact actions, reference facets, comparison/learning flows, keyboard/accessibility and scenarios |
| [04_SYSTEM_ARCHITECTURE.md](04_SYSTEM_ARCHITECTURE.md) | Module/repository layout, native/worker boundaries, renderer API, state ownership and end-to-end flows |
| [05_COLOR_ENGINE.md](05_COLOR_ENGINE.md) | Transfer functions, six operations, curve/LUT math, local compositing, reference fitting and numerical fixtures |
| [06_VIDEO_AND_MASKS.md](06_VIDEO_AND_MASKS.md) | Rational time, shot analysis, keyframes, masks, tracking, occlusion, review and appearance locks |
| [07_THEME_MEMORY_AND_LEARNING.md](07_THEME_MEMORY_AND_LEARNING.md) | Evidence eligibility, retrieval features, rule precedence, explicit learning, deterministic ranker solver and activation gates |
| [08_AGENT_AND_MODEL_CONTRACTS.md](08_AGENT_AND_MODEL_CONTRACTS.md) | Planner input/output, bounded edit algebra, manual references, provider adapter, candidate materialization and failures |
| [09_DATA_MODEL_AND_STORAGE.md](09_DATA_MODEL_AND_STORAGE.md) | Entities, executable SQL DDL, wire types, immutable records, hashing, transactions, migrations and bundles |
| [10_MEDIA_AND_EXPORT.md](10_MEDIA_AND_EXPORT.md) | Format matrix, decode/range/orientation, audio/PTS, export snapshots/presets, metadata and recovery |
| [11_EDITOR_INTEGRATIONS.md](11_EDITOR_INTEGRATIONS.md) | Exact FCPXML subset, rendered return, LUT assumptions, FxPlug/OFX boundaries and host tests |
| [12_PERFORMANCE_AND_RENDERING.md](12_PERFORMANCE_AND_RENDERING.md) | Bounded scheduling, caching, memory/resource budgets, preview/export targets and measurement protocol |
| [13_API_AND_JOB_PROTOCOL.md](13_API_AND_JOB_PROTOCOL.md) | Native commands, JSON-RPC framing/methods, artifacts, errors, jobs/attempts, cancellation and revision semantics |
| [14_QUALITY_AND_TEST_PLAN.md](14_QUALITY_AND_TEST_PLAN.md) | Named acceptance tests and meaningful engineering verification strategy |
| [15_EVALUATION_AND_BENCHMARKS.md](15_EVALUATION_AND_BENCHMARKS.md) | Baselines/ablations, held-out splits, creator workflow metrics, temporal/mask evaluation and statistical reporting |
| [16_IMPLEMENTATION_BACKLOG.md](16_IMPLEMENTATION_BACKLOG.md) | 81 dependency-ordered work packages, deliverables, acceptance evidence and parallel implementation lanes |
| [17_CODEX_HANDOFF.md](17_CODEX_HANDOFF.md) | Ready-to-use coding-agent prompt, reading order, first vertical slice, task-runner contract and reporting rules |
| [18_RISK_REGISTER.md](18_RISK_REGISTER.md) | Concrete engineering/product risks, mitigations, evidence and stop/go triggers |
| [19_REFERENCE_FIXTURES.md](19_REFERENCE_FIXTURES.md) | Executable synthetic fixture generator, valid payloads, state-machine cases and expected outcomes |
| [20_RESEARCH_AND_SOURCE_REGISTER.md](20_RESEARCH_AND_SOURCE_REGISTER.md) | Primary-source research, existing-product overlap, known/public versus proprietary details, papers and platform references |
| [21_DEPENDENCIES_AND_LICENSES.md](21_DEPENDENCIES_AND_LICENSES.md) | Candidate version pins, dependency/model availability, code/weight licensing distinctions and bootstrap gates |
| [22_SECURITY_PRIVACY_AND_PACKAGING.md](22_SECURITY_PRIVACY_AND_PACKAGING.md) | Local footage/credential handling, worker sandbox, bundles, distribution, updates and recovery |
| [23_RELEASE_GATES.md](23_RELEASE_GATES.md) | Concrete P0–P5 release evidence and accurate enabled/disabled capability rules |
| [24_TRACEABILITY_MATRIX.md](24_TRACEABILITY_MATRIX.md) | Every product requirement mapped to tasks, owner contracts and tests |
| [25_ADVANCED_EXTENSIONS.md](25_ADVANCED_EXTENSIONS.md) | Versioned paths for texture, Log/HDR, learned adapters, local models, Windows and later collaboration |
| [26_SPEC_VALIDATION.md](26_SPEC_VALIDATION.md) | Checks on the original pack and this planning revision, with limits |
| [27_STAGE_PLANS.md](27_STAGE_PLANS.md) | User stories, end-to-end slices, task dependencies, evidence and stage exits through P5 and research |
| [28_SETTINGS_CATALOGUE.md](28_SETTINGS_CATALOGUE.md) | Viewer, grading, theme, video, export, privacy and build settings with scope, defaults, bounds and capability rules |

The consolidated `THEMEGRADE_FULL_SPEC.md` contains the numbered documents in order for a single-file handoff. Open the individual documents for focused work on a subsystem.

## 4. How to begin coding

For a product review, start with the PRD and its links to stage plans and settings. For implementation, start with [17_CODEX_HANDOFF.md](17_CODEX_HANDOFF.md), then read the TG-000 row, P0 in the stage plans and the relevant dependency profiles. Preserve the spec under `docs/spec/` in the implementation repository. The first build should render a generated sRGB image, commit its grade, restart and reproduce it.

Three implementation lanes can work in parallel after the contracts are frozen: colour/rendering, persistence/coordinator, and worker/protocol. They integrate through shared fixtures, not assumptions about each other's JSON or timing. The backlog names the actual dependencies and verification evidence for each task.

No private footage or large training dataset is needed to build the first slice. Real footage is needed later to validate aesthetic usefulness, tracking and speed. API credentials are needed only to enable/test an actual remote planner. Actual FCP/Resolve installations are needed only for their host gates.

## 5. Important product semantics

**Choosing is not approving.** A user can browse a candidate without teaching anything. Pairwise feedback stores both actual immutable candidate versions, including the unselected one. A tie is equal preference, not proof that either is acceptable. Neither is not a random winner.

**Learning has a visible scope.** Region, shot, project and theme are separate. Add to theme records explicit evidence, constructs/validates a new version, activates it and updates the current project's pin for future proposals through a recoverable sequence. Existing accepted grades retain their exact recipes. Optional ranker training runs separately.

**A reference is not automatically a personal preference.** A new attached reference has its own asset, selected frames, profile, facets and strength. It is separate from approved theme examples. Changing it changes the planning context and invalidates older proposals.

**Video is not a pile of unrelated still edits.** Per-shot looks compile into saved keyframes at exact source times. Masks are computed and reviewed before final rendering. Frame callbacks can be requested out of order and must still produce the same result.

**Editor compatibility has explicit routes.** Rendered media preserves a full supported grade. A global LUT preserves only a structurally representable transform. FCPXML v1 returns rendered replacements for a certified cuts-only subset. Editable host effects use separate later wrappers around the shared renderer.

## 6. Initial scope and future capabilities

The first production colour contract is deliberately precise: tagged/declared supported SDR, bounded global operations, masks/time-local colour changes and full baseline-RGB locks. The media document states exact required codecs, resource ceilings and unsupported profiles. Unverified camera Log/HDR, arbitrary native editor-node conversion, generative relighting and random texture are separate extensions with new contracts.

This is an implementation choice that makes the first renderer testable and replayable. It is not a statement that cinematic reels only use SDR or that future camera support is unimportant. A supported SDR render from an existing editor can be used as a source while camera-specific transforms are developed and validated.

Performance numbers, minimum preference-data thresholds and benchmark outcomes are labelled correctly. The numbers in 12/15 are targets or proposed gates. They become product claims only after implementation and measurement on the declared hardware/corpus.

## 7. Authority and changes

The canonical ledger fixes cross-cutting choices. Domain owners in that ledger define the detailed contract. If a conflict affects colour math, hashes, timing, scope, schema or reproducibility, resolve it with an ADR and a fixture before coding both interpretations. Routine internal naming/layout choices do not require a user decision.

Primary sources are linked in 20 and relevant domain documents. Commercial internals are labelled unknown where undisclosed. Research papers motivate mechanisms; they do not prove ThemeGrade's quality or provide guaranteed production checkpoints. The implementation has a complete deterministic path without relying on those unverified assets.
