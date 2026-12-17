# ThemeGrade — Complete Product and Engineering Specification

Planning revision **1.1.0**. Prepared **25 November 2026**. Refreshed **12 December 2026**.

This consolidated edition brings together the PRD, staged implementation plan, settings catalogue, engineering contracts and validation record. Start with Document 01 for product review or Document 17 for implementation. See Document 17 for the current development build and open gates, and Document 27 for the reference workspace and architecture upgrades.

## Contents

- [00_START_HERE.md — ThemeGrade — Start Here](#document-00)
- [01_PRD.md — ThemeGrade — Product Requirements Document](#document-01)
- [02_SCOPE_AND_DECISIONS.md — ThemeGrade — Canonical Decisions and Contract Ledger](#document-02)
- [03_UX_AND_WORKFLOWS.md — ThemeGrade — UX, Interaction Contracts and End-to-End Workflows](#document-03)
- [04_SYSTEM_ARCHITECTURE.md — ThemeGrade — System Architecture](#document-04)
- [05_COLOR_ENGINE.md — ThemeGrade — Colour Engine and Grading Mathematics](#document-05)
- [06_VIDEO_AND_MASKS.md — ThemeGrade — Video Timing, Shot Consistency, Masks and Appearance Locks](#document-06)
- [07_THEME_MEMORY_AND_LEARNING.md — ThemeGrade — Theme Memory, Retrieval and Preference Learning](#document-07)
- [08_AGENT_AND_MODEL_CONTRACTS.md — ThemeGrade — Agent, Planner and Model Contracts](#document-08)
- [09_DATA_MODEL_AND_STORAGE.md — ThemeGrade — Data Model, Storage and Reproducibility](#document-09)
- [10_MEDIA_AND_EXPORT.md — ThemeGrade — Media Ingest, Decode, Export and Handoff](#document-10)
- [11_EDITOR_INTEGRATIONS.md — ThemeGrade — Final Cut Pro and DaVinci Resolve Integration](#document-11)
- [12_PERFORMANCE_AND_RENDERING.md — ThemeGrade — Rendering, Resource Budgets and Performance Validation](#document-12)
- [13_API_AND_JOB_PROTOCOL.md — ThemeGrade — Commands, IPC and Job Protocol](#document-13)
- [14_QUALITY_AND_TEST_PLAN.md — ThemeGrade — Quality Plan and Acceptance Test Catalogue](#document-14)
- [15_EVALUATION_AND_BENCHMARKS.md — ThemeGrade — Evaluation, Benchmarks and Evidence Gates](#document-15)
- [16_IMPLEMENTATION_BACKLOG.md — ThemeGrade — Dependency-Ordered Implementation Backlog](#document-16)
- [17_CODEX_HANDOFF.md — ThemeGrade — Coding-Agent Handoff](#document-17)
- [18_RISK_REGISTER.md — ThemeGrade — Engineering Risks and Decision Triggers](#document-18)
- [19_REFERENCE_FIXTURES.md — ThemeGrade — Reference Fixtures and Executable Acceptance Cases](#document-19)
- [20_RESEARCH_AND_SOURCE_REGISTER.md — ThemeGrade — Research Review and Canonical Source Register](#document-20)
- [21_DEPENDENCIES_AND_LICENSES.md — ThemeGrade — Dependencies, Artifact Provenance and Reproducible Builds](#document-21)
- [22_SECURITY_PRIVACY_AND_PACKAGING.md — ThemeGrade — Privacy, Local Boundaries and Packaging](#document-22)
- [23_RELEASE_GATES.md — ThemeGrade — Phase and Release Gates](#document-23)
- [24_TRACEABILITY_MATRIX.md — ThemeGrade — Requirements Traceability](#document-24)
- [25_ADVANCED_EXTENSIONS.md — ThemeGrade — Versioned Extensions Beyond v1](#document-25)
- [26_SPEC_VALIDATION.md — ThemeGrade — Specification Validation Report](#document-26)
- [27_STAGE_PLANS.md — ThemeGrade — Stage Plans and Acceptance Evidence](#document-27)
- [28_SETTINGS_CATALOGUE.md — ThemeGrade — Settings and Capability Catalogue](#document-28)

---

# Document 00

## ThemeGrade — Start Here

**A detailed product and engineering specification for a standalone, theme-specific AI colourist.**

Planning revision **1.1.0**, **25 November 2026**. ThemeGrade is a provisional working name. This pack defines the product, implementation stages, settings, engineering contracts and evidence required for release. The current build and evidence are recorded in the coding handoff.

### 1. The product in one paragraph

Import an original image or short video, describe the look or attach a reference, compare a small set of grades, refine a region/time range, and explicitly approve the result. Save the original/result pair, editable recipe and feedback in a named theme. On later footage, retrieve relevant approved examples and adapt that theme to the new source. Keep accepted projects pinned to their exact grades. Export ordinary graded files, representable LUTs and a tested Final Cut timeline handoff; add editable FCP/Resolve effects in a later phase.

The central distinction is **replay** versus **adaptation**. Replay executes the saved recipe and artifacts. Adaptation proposes a new recipe based on an existing theme and the new footage. Improvement is evaluated from explicit preference evidence; it is not assumed merely because a conversation became longer.

### 2. What has been decided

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

### 3. Files and their purpose

| File | What it contains |
|---|---|
| [01_PRD.md](#document-01) | Product goal, users, workflows, 54 functional requirements, scope, nonfunctional needs and success criteria |
| [02_SCOPE_AND_DECISIONS.md](#document-02) | Canonical decisions, version/scope/time rules, phase boundaries and conflict ownership |
| [03_UX_AND_WORKFLOWS.md](#document-03) | Screens, states, exact actions, reference facets, comparison/learning flows, keyboard/accessibility and scenarios |
| [04_SYSTEM_ARCHITECTURE.md](#document-04) | Module/repository layout, native/worker boundaries, renderer API, state ownership and end-to-end flows |
| [05_COLOR_ENGINE.md](#document-05) | Transfer functions, six operations, curve/LUT math, local compositing, reference fitting and numerical fixtures |
| [06_VIDEO_AND_MASKS.md](#document-06) | Rational time, shot analysis, keyframes, masks, tracking, occlusion, review and appearance locks |
| [07_THEME_MEMORY_AND_LEARNING.md](#document-07) | Evidence eligibility, retrieval features, rule precedence, explicit learning, deterministic ranker solver and activation gates |
| [08_AGENT_AND_MODEL_CONTRACTS.md](#document-08) | Planner input/output, bounded edit algebra, manual references, provider adapter, candidate materialization and failures |
| [09_DATA_MODEL_AND_STORAGE.md](#document-09) | Entities, executable SQL DDL, wire types, immutable records, hashing, transactions, migrations and bundles |
| [10_MEDIA_AND_EXPORT.md](#document-10) | Format matrix, decode/range/orientation, audio/PTS, export snapshots/presets, metadata and recovery |
| [11_EDITOR_INTEGRATIONS.md](#document-11) | Exact FCPXML subset, rendered return, LUT assumptions, FxPlug/OFX boundaries and host tests |
| [12_PERFORMANCE_AND_RENDERING.md](#document-12) | Bounded scheduling, caching, memory/resource budgets, preview/export targets and measurement protocol |
| [13_API_AND_JOB_PROTOCOL.md](#document-13) | Native commands, JSON-RPC framing/methods, artifacts, errors, jobs/attempts, cancellation and revision semantics |
| [14_QUALITY_AND_TEST_PLAN.md](#document-14) | Named acceptance tests and meaningful engineering verification strategy |
| [15_EVALUATION_AND_BENCHMARKS.md](#document-15) | Baselines/ablations, held-out splits, creator workflow metrics, temporal/mask evaluation and statistical reporting |
| [16_IMPLEMENTATION_BACKLOG.md](#document-16) | 81 dependency-ordered work packages, deliverables, acceptance evidence and parallel implementation lanes |
| [17_CODEX_HANDOFF.md](#document-17) | Ready-to-use coding-agent prompt, reading order, first vertical slice, task-runner contract and reporting rules |
| [18_RISK_REGISTER.md](#document-18) | Concrete engineering/product risks, mitigations, evidence and stop/go triggers |
| [19_REFERENCE_FIXTURES.md](#document-19) | Executable synthetic fixture generator, valid payloads, state-machine cases and expected outcomes |
| [20_RESEARCH_AND_SOURCE_REGISTER.md](#document-20) | Primary-source research, existing-product overlap, known/public versus proprietary details, papers and platform references |
| [21_DEPENDENCIES_AND_LICENSES.md](#document-21) | Candidate version pins, dependency/model availability, code/weight licensing distinctions and bootstrap gates |
| [22_SECURITY_PRIVACY_AND_PACKAGING.md](#document-22) | Local footage/credential handling, worker sandbox, bundles, distribution, updates and recovery |
| [23_RELEASE_GATES.md](#document-23) | Concrete P0–P5 release evidence and accurate enabled/disabled capability rules |
| [24_TRACEABILITY_MATRIX.md](#document-24) | Every product requirement mapped to tasks, owner contracts and tests |
| [25_ADVANCED_EXTENSIONS.md](#document-25) | Versioned paths for texture, Log/HDR, learned adapters, local models, Windows and later collaboration |
| [26_SPEC_VALIDATION.md](#document-26) | Checks on the original pack and this planning revision, with limits |
| [27_STAGE_PLANS.md](#document-27) | User stories, end-to-end slices, task dependencies, evidence and stage exits through P5 and research |
| [28_SETTINGS_CATALOGUE.md](#document-28) | Viewer, grading, theme, video, export, privacy and build settings with scope, defaults, bounds and capability rules |

The consolidated `THEMEGRADE_FULL_SPEC.md` contains the numbered documents in order for a single-file handoff. Open the individual documents for focused work on a subsystem.

### 4. How to begin coding

For a product review, start with the PRD and its links to stage plans and settings. For implementation, start with [17_CODEX_HANDOFF.md](#document-17) and its current checkpoint. On a fresh checkout, TG-000 and the dependency profiles define bootstrap. G-P0 uses a generated sRGB image, a committed grade and verified replay after restart.

Three implementation lanes can work in parallel after the contracts are frozen: colour/rendering, persistence/coordinator, and worker/protocol. They integrate through shared fixtures, not assumptions about each other's JSON or timing. The backlog names the actual dependencies and verification evidence for each task.

No private footage or large training dataset is needed to build the first slice. Real footage is needed later to validate aesthetic usefulness, tracking and speed. API credentials are needed only to enable/test an actual remote planner. Actual FCP/Resolve installations are needed only for their host gates.

### 5. Important product semantics

**Choosing is not approving.** A user can browse a candidate without teaching anything. Pairwise feedback stores both actual immutable candidate versions, including the unselected one. A tie is equal preference, not proof that either is acceptable. Neither is not a random winner.

**Learning has a visible scope.** Region, shot, project and theme are separate. Add to theme records explicit evidence, constructs/validates a new version, activates it and updates the current project's pin for future proposals through a recoverable sequence. Existing accepted grades retain their exact recipes. Optional ranker training runs separately.

**A reference is not automatically a personal preference.** A new attached reference has its own asset, selected frames, profile, facets and strength. It is separate from approved theme examples. Changing it changes the planning context and invalidates older proposals.

**Video is not a pile of unrelated still edits.** Per-shot looks compile into saved keyframes at exact source times. Masks are computed and reviewed before final rendering. Frame callbacks can be requested out of order and must still produce the same result.

**Editor compatibility has explicit routes.** Rendered media preserves a full supported grade. A global LUT preserves only a structurally representable transform. FCPXML v1 returns rendered replacements for a certified cuts-only subset. Editable host effects use separate later wrappers around the shared renderer.

### 6. Initial scope and future capabilities

The first production colour contract is deliberately precise: tagged/declared supported SDR, bounded global operations, masks/time-local colour changes and full baseline-RGB locks. The media document states exact required codecs, resource ceilings and unsupported profiles. Unverified camera Log/HDR, arbitrary native editor-node conversion, generative relighting and random texture are separate extensions with new contracts.

This is an implementation choice that makes the first renderer testable and replayable. It is not a statement that cinematic reels only use SDR or that future camera support is unimportant. A supported SDR render from an existing editor can be used as a source while camera-specific transforms are developed and validated.

Performance numbers, minimum preference-data thresholds and benchmark outcomes are labelled correctly. The numbers in 12/15 are targets or proposed gates. They become product claims only after implementation and measurement on the declared hardware/corpus.

### 7. Authority and changes

The canonical ledger fixes cross-cutting choices. Domain owners in that ledger define the detailed contract. If a conflict affects colour math, hashes, timing, scope, schema or reproducibility, resolve it with an ADR and a fixture before coding both interpretations. Routine internal naming/layout choices do not require a user decision.

Primary sources are linked in 20 and relevant domain documents. Commercial internals are labelled unknown where undisclosed. Research papers motivate mechanisms; they do not prove ThemeGrade's quality or provide guaranteed production checkpoints. The implementation has a complete deterministic path without relying on those unverified assets.

---

# Document 01

## ThemeGrade — Product Requirements Document

**Planning revision** 1.1.0 · **Date** 25 November 2026 · **Status** specification ready for bootstrap. Implementation and product results are pending.

**Product outcome.** A creator can take an established visual theme to new footage, reach an approved grade with less repeated correction and reopen previous work with its exact grade. The first audience is a filmmaker using an Apple Silicon Mac, with Final Cut Pro as the first timeline integration. The standalone app is the primary experience. Editorial finish can use graded media, compatible LUTs and a supported Final Cut round trip. Editable Final Cut and Resolve effects follow separately.

Product scope and prioritization live here. The [canonical decisions](#document-02) and domain documents own implementation semantics. See the [stage plans and user stories](#document-27), [settings catalogue](#document-28), [requirements traceability](#document-24) and [release gates](#document-23).

### 1. Product definition

ThemeGrade is an independent AI colourist for short-form videos and still images. A user supplies source media, text, visual references or an earlier approved result. The application proposes editable grades, accepts specific corrections, and retains approved source/result pairs and scoped preferences within a selected visual theme. New footage receives an adapted treatment that uses the appropriate examples from that theme. Previously accepted work remains reproducible.

The value comes from keeping editable grades and approved original/result examples together. A creator can see which example informed a candidate, correct its application to the current source and decide whether that correction belongs in the theme. The pilot measures whether this reduces repeated work on unseen footage while preserving the quality creators accept.

#### 1.1 Core jobs

1. Establish a look when the user can describe a feeling or show a reference but cannot choose colour controls.
2. Refine a specific subject, background, colour attribute or time range while retaining accepted aspects.
3. Return to an earlier version or reuse selected aspects of it on another source.
4. Develop a named theme through explicit examples, comparisons and corrections.
5. Apply the theme across a new reel with shot-specific technical corrections.
6. Export results for normal editing, initially in Final Cut Pro, without requiring the host editor to operate ThemeGrade.

#### 1.2 Vocabulary

| Term | Product meaning |
|---|---|
| Theme | A named, isolated set of creative intent, approved examples, conditional preferences and optional learned ranking parameters. |
| Theme version | An immutable snapshot of the information eligible to influence a new proposal. |
| Recipe | Executable colour-processing instructions, profile definitions, mask references and time mappings. |
| Grade version | A recipe plus its source binding and provenance, retained as a named/history item. |
| Candidate | A proposed grade that has not necessarily been accepted. |
| Approval | An explicit user event identifying an acceptable result or acceptable selected aspects. |
| Appearance lock | A requirement to preserve a selected region's full RGB appearance from a pinned baseline within a defined mask/time range. Property-only locks require a later contract. |
| Correction scope | One of area/region, shot, project, or theme. Scope determines what may change and what may be learned. |
| Reference | An image or video sample that informs appearance; it is not assumed to contain the original grading settings. |

### 2. Audience and scenarios

#### Primary persona

A creator makes travel, city, automotive, gym or everyday reels. They know whether an image is pleasing but may struggle to express a technical grade. They use a desktop editor for cuts, music and titles, and want the colour treatment to become easier to repeat. The user may work with one camera/phone or several, and may have multiple deliberately different styles.

#### Secondary persona

A technically experienced creator or colourist wants fast, inspectable first passes, reference routing, comparison history, local corrections and repeatable handoffs. Manual controls and ordinary exported files remain available.

#### Representative scenario

The user creates “Moody city”, imports a street clip and a reference, requests deep blacks and warm subjects, selects one of three candidates, says “less cyan in the shadows”, then “keep the background; the face is too orange”. The app scopes the first correction to the selected shot unless instructed otherwise, protects the accepted background, applies the face correction using a tracked region, and presents the changed result. The user explicitly approves it and saves selected preferences to the theme. On another night street shot, the app retrieves this example, compensates for different exposure, and retains the intended separation. A coastal theme is unaffected.

#### Core user journeys

| Journey | User path | Observable outcome |
|---|---|---|
| First grade | Import a supported still → inspect interpretation → edit manually → save → reopen. | The exact grade is available offline, and the original file is intact. |
| Establish a look | Select a visual reference and facets → compare same-source candidates → apply → approve. | The user can see the executed changes and restore any retained grade. Approval records the selected outcome and scope. |
| Carry a look forward | Add an approved example to a named theme → select that version on new footage → request an adapted grade. | The candidate names the relevant example and saved theme version. The earlier approved grade replays with its original dependencies. |
| Protect an approved area | Set a baseline and lock a region → refine a different region over a source time range → review coverage → export. | Protected pixels and the timing of the local correction pass the applicable checks. Conflicting changes are surfaced for correction. |
| Finish in an editor | Preflight the file, LUT or supported Final Cut timeline route → export → open the output in the named host. | The delivered media, profile, timing and applicable audio match the selected route and frozen grade. |

### 3. Scope by release

| Release scope | Included | Completion criterion |
|---|---|---|
| P0 foundations | Schemas, deterministic CPU renderer, time primitives, database, IPC, synthetic fixtures and a minimal native viewer | A numerical fixture preview saves and reopens offline on the target Mac, with pinned recipe and source intact. |
| P1 useful still app | Image import, manual bounded edits, reference fitting, candidates, versions, theme memory, image/LUT export | A user establishes and restores an approved still grade and reuses it on another still. |
| P2 video and language | Supported SDR video, audio/timing export, shot analysis, optional VLM adapter and theme reuse | A supported short video can be graded and exported with verified timing/audio. The configured planner is separately capability-tested before enabling live requests. |
| P3 local adaptation | Region tracking/corrections, locks, preference ranking and temporal checks | A local instruction survives subject motion; theme learning is evaluated on unseen clips. |
| P4 v1.0 | Supported FCPXML exchange, Resolve rendered-media/LUT checks, packaging, recovery and release validation | Final Cut imports a supported returned timeline and Resolve opens its tested files/LUTs. The signed app launches and replays a retained project on a clean Mac. |
| P5 later integration | FxPlug and OFX effects sharing the renderer | Editor output agrees with the standalone recipe under specified host configuration/tolerances. |

V1 is a colour workflow, not a full nonlinear editor. Users can trim review ranges and arrange a simple grading sequence; sophisticated cutting, audio mixing, transitions and title authoring remain in their editor. Automatic film generation, scene replacement, face alteration, generative relighting, stock-media scraping, universal aesthetics, public style marketplaces and social posting are outside v1.

HDR/Log/RAW support is a separately validated extension. An unsupported input must receive a clear explanation and supported conversion path; it must not be silently misinterpreted.

#### Release priorities

| Priority | Experience and decision rule |
|---|---|
| Required for v1.0 | The P0–P4 offline grading, replay, source and timing integrity, scoped theme memory, reviewed local control, bounded planner contract, verified editor exchange and standalone installation gates. See [23_RELEASE_GATES.md](#document-23). |
| Available after capability proof | Live provider, optional HEVC variants, optional ranker activation and additional validated adapters follow their individual evidence thresholds. Use the documented fallback and accurate capability state when evidence is missing. |
| After v1.0 | Editable host effects and separately validated extensions in [25_ADVANCED_EXTENSIONS.md](#document-25). Each gets a bounded support matrix and independent acceptance evidence. |

#### Settings experience

Manual editing starts from identity controls and a declared source interpretation. The inspector exposes the current scope, real recipe values and reference strength/facets. Export preflight presents resolved profile, format, timing, audio and destination. Theme actions identify the target and resulting pin. Provider setup, cache, accessibility and diagnostics belong to the local app settings. Use the [settings catalogue](#document-28) for every planned value, owner, default, validation and availability rule.

### 4. Functional requirements

Each requirement is normative within its phase. The traceability matrix maps requirements to documents, tasks and tests.

| ID | Requirement | Phase |
|---|---|---|
| FR-001 | Launch, import, grade, save and export without Final Cut or Resolve installed. | P1 |
| FR-002 | Import the declared image/video formats; reject unsupported or ambiguous media predictably. | P1/P2 |
| FR-003 | Never modify source-media bytes. Revisions produce new recipes or outputs. | P0 |
| FR-004 | Record source profiles, transfer functions, orientation, exact timing and identity before analysis. | P0/P2 |
| FR-005 | Import a user-selected reference image or representative segment from a reference video. | P1/P2 |
| FR-006 | Let a reference apply to selected global facets: palette, exposure, contrast, shadow depth, highlight softness and saturation. Automatic skin-reference matching and texture require separately validated extensions; P3 local corrections/locks remain available. | P1; extensions gated |
| FR-007 | Accept a text description and subsequent corrections using a configured vision-language planner. | P2 |
| FR-008 | Offer up to three meaningful candidates and label why they differ; allow one if the request is unambiguous. | P1/P2 |
| FR-009 | Compare candidates on identical source/time/view settings; allow A, B, equal preference, neither and a separate retain-current action. A tie does not approve either result. | P1 |
| FR-010 | Expose bounded manual controls with reset, bypass and strength controls. Manual changes remain first-class history. | P1 |
| FR-011 | Restore an earlier grade exactly through saved recipe semantics, rather than asking a model to recreate it. | P1 |
| FR-012 | Require an explicit acceptance event before treating a result as approved. Export/save alone is not approval. | P1 |
| FR-013 | Create, rename, archive and select multiple themes; duplicate confirmed rules into a separate empty theme through an explicit copy action. A project uses one pinned version. | P1 |
| FR-014 | Display and apply shot/project/theme scope, adding operational region scope in P3; theme updates are never inferred from scope-free local corrections. | P1/P2/P3 |
| FR-015 | Filter by theme before retrieval, ranking or training; no cross-theme preference leakage. | P0 |
| FR-016 | Store source/approved result pairs, recipes, applicable context and selected aspects. | P1 |
| FR-017 | Retain explicit corrections and the result they refer to, including region, time and scope. | P1/P2 |
| FR-018 | Record same-source comparisons and explicit reasons without inventing a reason from a choice. | P1 |
| FR-019 | Show the evidence behind a remembered preference and let the user retract it. | P2 |
| FR-020 | Retrieve relevant approved examples within the active theme using documented context features and eligibility filters. | P2 |
| FR-021 | Rank plausible candidates using an optional small contextual preference model only after activation gates pass. | P3 |
| FR-022 | Publish immutable theme versions; switching or rolling back is explicit and auditable. | P1 |
| FR-023 | Pin accepted projects/grades to their versions; new learning never silently alters them. | P1 |
| FR-024 | A “neither” response does not create an artificial winner; rejection is distinguishable from a tool/selection error. | P1 |
| FR-025 | Identify unsupported requests or weakly matched contexts without fabricating confidence percentages. | P2 |
| FR-026 | Detect or accept manually specified shot boundaries and reset appropriate temporal state at cuts. | P2 |
| FR-027 | Apply a stable creative grade across a shot; time-varying adjustments require explicit keyframes/controlled adaptation. | P2 |
| FR-028 | Select a region by click/box/mask; arbitrary text grounding is optional and separately gated. | P3 |
| FR-029 | Track a region with preview, correction and occlusion handling; never pretend tracking is reliable when it failed. | P3 |
| FR-030 | Restrict corrections to half-open source-time ranges with defined fade/keyframe behaviour. | P3 |
| FR-031 | Protect a selected region's complete RGB appearance using a pinned baseline, mask/time range and testable restoration contract. Attribute-only locks are outside v1. | P3 |
| FR-032 | Preserve geometric scene content; implement colour operations rather than unrestricted image regeneration. | P0 |
| FR-033 | Display useful diagnostics for clipping, profile problems, tracking failures and appearance-lock conflicts. | P2/P3 |
| FR-034 | Provide scrub, play, original/graded comparison, fit/pixel view and vertical/mobile-sized preview. | P1/P2 |
| FR-035 | Export a supported graded image/video with an explicit output profile and quality preset. | P1/P2 |
| FR-036 | Export a .cube LUT only for representable global transforms; explain excluded local/temporal/spatial effects. | P1 |
| FR-037 | Import/export the tested FCPXML subset and return a duplicate timeline with graded clip occurrences. | P4 |
| FR-038 | Preserve or explicitly transform audio, duration, source/timeline mappings and metadata according to the export contract. | P2/P4 |
| FR-039 | Store credentials securely and disclose exactly what leaves the device when an optional cloud planner is enabled. | P2 |
| FR-040 | Keep manual grading, replay, local memory and export usable without a provider or internet connection. | P1 |
| FR-041 | Undo/redo reversible edits across app sessions; immutable accepted versions remain restorable after project navigation. | P1 |
| FR-042 | Cancel, retry and recover jobs without committing partial results or applying stale proposals. | P0/P2 |
| FR-043 | Meet declared preview responsiveness/resource gates on the reference hardware, with measured fallbacks. | P2/P4 |
| FR-044 | Recover after crash/disk-full/interrupted export without corrupting saved grades or source media. | P0/P4 |
| FR-045 | Export/import a portable project/theme bundle with dependency hashes and clear missing-media resolution. | P2/P4 |
| FR-046 | Browse approved outcomes by theme, source condition and selected aspects; start from any compatible saved result. | P1/P2 |
| FR-047 | Record renderer/model/configuration versions needed to reproduce or explain a grade. | P0 |
| FR-048 | Offer editable host effects through separate FxPlug/OFX wrappers after parity validation. | P5 |
| FR-049 | Show export progress, cancellation, estimated storage and a final success/failure receipt. | P2 |
| FR-050 | Never publish, share, upload whole media, buy a service or change an external editor project automatically. | P0 |
| FR-051 | Version schemas and perform guarded migrations; unknown newer semantic versions fail safely. | P0 |
| FR-052 | Let users inspect what a theme has learned, remove evidence and restore an earlier theme version. | P2/P3 |
| FR-053 | Provide an evaluation harness comparing learning against simpler baselines on held-out clips. | P3 |
| FR-054 | Support keyboard navigation, readable controls, screen-reader labels and colour-independent status indicators. | P1/P4 |

### 5. Nonfunctional requirements

#### Correctness and repeatability

All durable edits refer to explicit source assets, clip instances, profile interpretations and time ranges. The renderer is deterministic for a recorded recipe and backend within its specified numerical tolerance. RecipeV1 has no random texture; a future texture extension must save its algorithm, seed and source-frame mapping under a new engine contract. No “latest model” lookup occurs when reopening approved work. A stale analysis result may be inspected as a historical candidate but cannot silently overwrite newer edits.

#### Responsiveness

Dragging a manual control must not wait for cloud inference. Preview resolution may decrease during interaction and settle afterward. The UI must remain responsive while analysis/export is queued. Performance numbers in [12](#document-12) are proposed release gates and must be measured on documented hardware before marketing claims.

#### Storage and recovery

Originals are referenced through durable permissions/bookmarks or explicitly copied. A lost reference produces relinking UI, never substitution of a similarly named file. Persistent recipes/memory use transactions and atomic blob publication. Cache deletion cannot delete originals or approved source/result evidence without an explicit retention operation.

#### Privacy

The baseline application has no account requirement. Cloud provider features are optional. Users can see the provider/model and transmitted preview/context category. Full-resolution media upload is not a default. The diagnostic log omits credentials, full prompt text and thumbnails unless the user explicitly chooses a diagnostic bundle containing them.

#### Compatibility

Every supported format and host operation appears in a versioned capability matrix. OS/library/host versions used for verification are retained. Unsupported imports fail with actionable reasons. The same recipe across standalone/FCP/Resolve requires explicit matching of colour profiles and effect placement; unknown host configuration is not advertised as equivalent.

### 6. Success metrics

| Product question | Measure | Evidence and decision |
|---|---|---|
| Does an established theme save time on unseen footage? | Primary metric is elapsed wall and active time from usable import to explicit grade approval. Include timed-out and abandoned tasks under the defined budget. | Use authorized held-out recording sessions. Compare structured theme memory with reference-only fitting under matched source and reference budgets. The pilot establishes variance for a meaningful improvement target. |
| Do results remain acceptable as effort changes? | Task and first-proposal acceptance, correction count, repeat preference violations and blind paired preference. | Report completion and outcome quality together. Use the same candidate pool when attributing a benefit to learned ranking. |
| Do localized edits hold under motion? | Mask leakage, protected-pixel deviation and source-aligned temporal checks. | Run synthetic invariants and reviewed authorized moving footage. Activate or describe tracking only at its verified capability level. |
| Can creators finish and reopen safely? | Replay conformance, zero cross-theme retrieval, no source mutation, correct PTS/audio and successful supported host return. | Required engineering checks precede release claims. Record failed cases, eligible formats, builds and platforms in the gate report. |

Exact definitions, controls and statistical procedures are in [15_EVALUATION_AND_BENCHMARKS.md](#document-15). Product targets are unmeasured until the pilot and engineering evidence exist.

### 7. Product acceptance narratives

#### Establish and reuse a theme

Given two supported source stills and a reference, the user can create a theme, generate/adjust candidates, explicitly approve one, close/reopen the app, and apply an adapted look to the second still. The app identifies the approved example used and preserves the first result. A new unrelated theme cannot retrieve this evidence.

#### Correct one area without changing an approved background

Given a video and an approved background, the user selects a face and requests a scoped change. The application tracks the target, displays the selection and checks the background lock. A conflicting proposal is shown as a conflict, not applied silently. Export matches preview at tested frames within declared tolerance.

#### Reject and explain

Given two candidates, the user selects neither and says “both are too orange”. The app stores the comparison as neither, retains the explicit scoped correction, proposes a suitable revision and does not create a false winning candidate for preference training.

#### Finish in Final Cut

Given a timeline inside the supported subset, ThemeGrade imports source/clip occurrence mappings, grades clips and renders unique replacements where necessary. A new returned timeline uses the intended media and timing; the original project remains available. Unsupported elements are enumerated before export with a defined fallback.

### 8. Decisions not delegated to an LLM

The model cannot silently choose an unknown input profile, widen feedback scope, waive an appearance lock, overwrite an accepted version, publish a theme, train on another theme, delete source media, activate an unvalidated model, or change a host project. These decisions are enforced by application contracts, regardless of model wording.

### 9. Open inputs with fixed defaults

Camera/profile, representative source clips and exact aesthetic references are not supplied. The default development dataset is declared synthetic SDR fixtures; a real-footage pilot is a later gate. The app has one active theme per project, local metadata storage and no cross-user training. A provider/model is selected through documented capabilities and configuration, with a recorded fixture adapter available for development. These are implementation defaults, not questions that block coding.

| Input or decision | Needed for | Default path while open |
|---|---|---|
| Authorized representative stills and short clips | P1 workflow walkthrough, P2 media/performance and P3 perceptual evaluation. | Start with generated engineering fixtures. Preserve the real-media acceptance item until its evidence exists. |
| Camera/profile and preferred look examples | Mapping practical footage and evaluating relevance of recommendations. | Use verified SDR profiles and a declared baseline. New camera-transform support is a later gate. |
| Provider account/model | Live P2 capability probe and grading study using that adapter. | Manual, deterministic reference fit and labelled recorded fixtures. |
| Exact editor versions, signed distribution resources and clean Mac | P4 host and installation gates. | Verify parser, media and recovery fixtures now. Record each actual editor/installation test when available. |

### 10. Completion standard

The specification is satisfied only by evidence: code, fixtures, reproducible tests, rendered comparisons, import/export checks and a documented pilot. A screenshot of a chat interface, untested model output or a static mock is not completion of the grading/learning workflow. Release criteria are defined in [23](#document-23); implementers must report which phases are complete and which remain gated.

---

# Document 02

## ThemeGrade — Canonical Decisions and Contract Ledger

Version: 1.0.0-spec. Date: 2026-11-25. Status: normative implementation design; no application has been built or benchmarked by this document.

### Authority

This ledger fixes shared decisions for all files in this specification pack. Domain details are authoritative in their named documents. Conflicts must be reported and resolved through a dated decision entry, not silently guessed. MUST, SHOULD and MAY express requirements, defaults and optional extensions. ThemeGrade is a provisional project name, not a claim of trademark availability.

### User requirements

The product is an independent AI colourist for cinematic short videos and still images. Users can describe a target, supply reference media, select a previous approved outcome, refine particular regions or time ranges, and teach a specific theme through accepted results and scoped feedback. Preferences do not automatically transfer between themes. Final Cut Pro is the first editor integration; DaVinci Resolve is also a target. The product is usable without either editor installed. Teaching explanations are optional; grading, reuse and learning are core.

### Locked implementation decisions

| ID | Decision |
|---|---|
| ADR-001 | Mac-first standalone desktop, Apple Silicon, minimum deployment macOS 14.0. SwiftUI shell; Swift 6 language mode; portable C++20 rendering core; Metal accelerated backend; Python 3.11 analysis worker. Versions are design baselines, not assertions that these are the latest releases. |
| ADR-002 | Source media remains immutable. Saves create immutable grade versions and immutable theme versions. Finished projects pin versions; theme improvements never silently regrade accepted clips. |
| ADR-003 | A project has one active theme version at a time. A user may create multiple themes. Every retrieval, comparison and preference-model query is filtered by theme ID before ranking. |
| ADR-004 | Feedback scopes are exactly `region`, `shot`, `project`, `theme`. Only explicit theme-scoped feedback is eligible for persistent preference updates. A local instruction never becomes a universal preference automatically. |
| ADR-005 | Initial production colour pipeline is SDR, with Rec.709/sRGB primaries and D65. Precise transfer-function profiles, operation order and numerical definitions are owned by 05_COLOR_ENGINE.md. Unverified Log, PQ, HLG, RAW and Dolby Vision inputs are rejected or explicitly converted through a later validated adapter; never silently interpreted as SDR. |
| ADR-006 | Original/result pairs, reproducible recipes, scoped corrections, explicit approvals and same-source comparisons are retained. Saving a project or exporting is not automatically evidence that the result was liked. |
| ADR-007 | V1 learning uses structured memory, same-theme example retrieval and an optional regularized contextual preference ranker. Main-LLM fine-tuning is not required. Research models are optional adapters and not hard launch dependencies. |
| ADR-008 | VLM planning operates on representative frames and bounded tool contracts. Pixel rendering and tracking are separate. No LLM/network call or sequential tracker advancement is permitted inside a frame-render callback. |
| ADR-009 | A cloud model is optional and explicitly configured. The application works for manual grading, saved themes, rendering and replay without model credentials. Development uses a recorded/fake planner labelled as such; never describe it as real inference. |
| ADR-010 | Bundled SQLite 3.51.3 is the fixed initial metadata baseline, with WAL enabled; do not silently substitute the OS SQLite. This is a reproducible baseline, not a latest-version claim. Immutable media-derived blobs are content-addressed by SHA-256. Atomic transactions bind feedback, versions and references. Secrets belong in macOS Keychain, not SQLite or project bundles. |
| ADR-011 | Common entity IDs use UUIDv7 strings; content digests are lowercase 64-character SHA-256 hex. JSON schemas have `schema_version: "1.0.0"`. Timestamps are RFC3339 UTC with millisecond precision. |
| ADR-012 | Durable time is `{"ticks":"<signed int64 decimal>","timescale":<positive int32>}`. Time ranges are half-open `[start,end)`. Frame rates are rational numerator/denominator pairs. Floating-point seconds are display-only. |
| ADR-013 | A source asset and a timeline clip occurrence have separate IDs. Repeated uses of one source may have independent grades, trims and temporal mappings. |
| ADR-014 | Masks use orientation-normalized source-image coordinates, origin top-left, normalized x/y in [0,1]. Tracking is tied to source presentation time. Crops/retimes in hosts require an explicit transform/time mapping. |
| ADR-015 | Native app-to-analysis-worker control uses private, versioned JSON-RPC 2.0 over subprocess stdin/stdout with Content-Length framing. Large arrays and images use authorized local content-addressed files, not base64 JSON. No network-listening service is required. |
| ADR-016 | A native coordinator owns application state, job scheduling and database writes. Analysis workers return proposals/artifact references; they do not directly mutate the canonical database. |
| ADR-017 | First exchange routes are rendered media and global .cube LUTs. FCPXML returns a duplicate timeline with rendered replacements for a tested subset. Arbitrary native grade-node translation is not promised. |
| ADR-018 | Later editable integration uses separate FxPlug and OFX wrappers around the same renderer/recipe contract. Workflow Extensions are convenience UI, not substitutes for pixel effects. |
| ADR-019 | Numerical equality across CPU, Metal and hosts is specified by tolerances and colour-pipeline configuration. Do not promise bit-exact lossy video or identical pixels across unknown host transforms. |
| ADR-020 | No upload, sharing, subscription or social publishing is automatic. Export is local. Optional cloud requests are limited to approved provider settings and disclosed media/context. |
| ADR-021 | `project_revision` guards semantic editing context: active source/mapping/profile/theme pin, working/approved grade pointers, current instruction/selected references/options and locks. Append-only candidate materialization, comparison evidence, job/progress/provenance and export enqueue/cancel do not increment it. A new user_utterance does increment it. All writes remain transactional/idempotent; receipts may have equal before/after revisions for nonsemantic writes. |

### Delivery phases

| Phase | Required outcome |
|---|---|
| P0 | Repository, contracts, CPU rendering reference, deterministic fixtures, schema/IPC foundations. |
| P1 | Standalone still-image grading, comparisons, save/replay, theme memory, manual reference selection and baseline reference fitting. |
| P2 | Short video, exact timing/audio export, representative-frame analysis, real optional VLM adapter, scoped conversational revision and theme reuse. |
| P3 | Tracked local adjustments, appearance locks, contextual preference ranking, temporal quality checks and evaluation. |
| P4 | Tested FCPXML import/export subset with graded-media return and release hardening. P0–P4 define product v1.0. |
| P5 | FxPlug and OFX wrappers, advanced editor workflow integration. Separately releasable after v1.0. Deferred to a future release by owner decision on 13 December 2026. |
| R | Optional research includes [within-shot lighting correction and Log and RAW inputs](#document-27), HDR delivery, learned reference adapters, preference embeddings and additional platforms. Each requires its own verified contract and gate. |

### Contract ownership

| Document | Owns |
|---|---|
| 05_COLOR_ENGINE.md | Pixel mathematics, colour profiles, operation IDs/parameters, LUT semantics and renderer numerical gates. |
| 06_VIDEO_AND_MASKS.md | Source-time mapping, shot segmentation, tracking, masks, temporal smoothing and appearance locks. |
| 07_THEME_MEMORY_AND_LEARNING.md | Feedback interpretation, retrieval, preference model and theme-update rules. |
| 08_AGENT_AND_MODEL_CONTRACTS.md | Planner schemas, bounded tools, provider adapters, model registry and inference failure behaviour. |
| 09_DATA_MODEL_AND_STORAGE.md | Entity schemas, SQLite DDL, transactions, migration and bundles. |
| 10_MEDIA_AND_EXPORT.md | Decode/encode contracts, media support, audio/metadata preservation and exports. |
| 11_EDITOR_INTEGRATIONS.md | FCPXML subset and FxPlug/OFX bridge contracts. |
| 13_API_AND_JOB_PROTOCOL.md | IPC framing, job lifecycle, coordinator transactions and error vocabulary. |

### Nonblocking assumptions

Camera model and recording profile have not been supplied. The first implementation uses declared SDR fixtures; camera-specific transforms are additional validated capabilities. No clip or preference dataset has been supplied. Synthetic fixtures establish engineering correctness; perceptual claims require a later evaluation on authorized real footage. The LLM provider/model and research weights must be recorded in an implementation lockfile after availability and capability checks; no unverified checkpoint is a required dependency. These assumptions do not prevent P0/P1 implementation.

### Change control

Changes to operation semantics, colour profiles, time mapping, feedback scope, recipe hashing or theme eligibility require a schema/engine version decision, migration/replay analysis and updated fixtures. A new renderer must retain the old semantics or explicitly migrate with a before/after review. Cosmetic UI changes do not change saved grade meaning.

---

# Document 03

## ThemeGrade — UX, Interaction Contracts and End-to-End Workflows

Version: 1.0.0-spec. Checked: 2026-11-25. This document specifies intended behaviour; it is not a description of an existing application. The canonical decisions in `02_SCOPE_AND_DECISIONS.md` take precedence. Data, learning and job semantics are owned by documents 07, 09 and 13.

### 1. Experience and success criteria

ThemeGrade helps a filmmaker turn an intention or reference into a controllable grade, refine particular parts of a shot, and reuse a personal aesthetic in a chosen theme. The primary workflow is a short cinematic reel, with still images supported by the same comparison and grading concepts. It is a standalone application; an editor is optional.

The user must always be able to answer: Which source am I viewing? Which grade is applied? What will this instruction affect? Will the application remember this preference? What can I undo? A visually attractive result does not compensate for an ambiguous answer to these questions.

Five UX invariants are release gates:

1. Source media is never overwritten by grading, approval or export.
2. Applying, saving and exporting do not mean that the user approved a look or taught a theme.
3. A correction defaults to the selected region when present, otherwise the current shot. Persistent learning requires an explicit theme-scoped user action.
4. Accepted projects retain their grade and theme versions until the user deliberately changes them.
5. An old asynchronous result cannot replace a newer edit or a different shot's preview.

### 2. Navigation and screen composition

#### 2.1 Home

The home screen has Projects and Themes tabs, search, a New Project button, and an Import button. Each project card shows a thumbnail, title, last-opened date, active theme name/version and missing-media indicator. An empty account displays: **“Start with a clip, an image, or an editor timeline.”** Buttons are **“Import media”** and **“Open project”**. No account, API key or model download is needed to reach manual grading.

Theme cards show name, version, a representative approved example, number of confirmed examples/rules and last update. Counts are literal records, not claims of training quality. “New theme” creates an isolated namespace; it does not copy preferences from the last theme. Card actions include Rename, Archive and **“Duplicate rules into new theme”**. V1 duplication uses `DuplicateTheme(mode=rules_only)`: the review lists the confirmed rules to copy, and the explicit action creates new theme-scoped rule-confirmation events with source provenance. Examples, feedback history and a ranker are not copied. Future changes remain independent.

Rename and Archive use the theme's metadata-revision guard, separate from its active ThemeVersion. A concurrent metadata change refreshes the card and requires the action to be retried against the current revision; it never overwrites the other change. Archived themes are hidden from normal new-project selection and available through the Archived filter. Existing projects pinned to an archived theme continue grading, replaying and exporting with their recorded versions.

#### 2.2 Grading workspace

At a reference window size of 1440 × 900 points, use a 56-point top toolbar, approximately 240-point left browser, flexible central viewer, approximately 340-point right panel and resizable bottom timeline. These are layout targets, not fixed dimensions. At narrower sizes the browser and right panel collapse into drawers; the viewer remains usable. Minimum supported window size is 1024 × 700 points, with scrollable inspectors.

The macOS app uses one workspace window. Selecting a still or video switches the viewer and controls beside the same project browser. Settings open in the workspace and return to the selected clip. File prompts and focused dialogs attach to the workspace as sheets.

| Area | Components and behaviour |
|---|---|
| Toolbar | Project title; theme selector with version; undo/redo; Compare; Export; local job indicator. Theme changes are explicit operations, not transient dropdown hover effects. |
| Left browser | Clips, References, Approved and Versions tabs. Selecting a source does not automatically apply its saved look. Clip badges distinguish ungraded, draft, approved, missing source and review required. |
| Viewer | Actual source aspect ratio; fit/100% zoom; before/after divider; original/result/reference selectors; safe-area overlay; region overlay; source time readout. Vertical footage is not stretched. |
| Right panel | Direction, Adjustments and History tabs. Direction contains contextual conversation, reference facets and scope. Adjustments exposes actual recipe controls. History lists immutable grade versions and their provenance. |
| Timeline | Clip occurrences, cuts, time selection, mask-review markers and playhead. Repeated uses of one source remain separate selectable occurrences. |
| Candidate tray | Up to three proposals, each labelled with a short differentiating description, preview state and actions. Choosing a candidate is separate from approving it. |

For [experimental camera development](../docs/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs), show the profile and SDR preview for approval before adding the rendition. The editor’s Original view then refers to that rendition. The technical conversion is separate from the creative grade. A video reference uses the selected frame. Saving a set of up to three references keeps their individual options, with one selected item driving the match.

The Original view means the source under its declared input/display interpretation, without creative adjustments. It is not an untagged screenshot or a deliberately flattened Log preview. The Reference view preserves that asset's own declared colour interpretation. Comparisons use the same display pipeline and zoom wherever meaningful.

##### Current native controls

The December development workspace opens on Match. Toggle the library and inspector with Option–Command–1 and Option–Command–2. Small windows can replace the still comparison strip with a menu. The viewer has a neutral surround. The app uses the lime accent for selected tools and actions. Opening Settings returns to the current clip when dismissed.

- **Match** selects a reference, the requested controls and strength. Full look selects the six baseline facets. Colour and Tone select complementary subsets. Pair fits both images on screen, side by side or stacked according to available space. Split retains the original and result at the same zoom.
- **Adjust** edits the saved treatment. On video the transport asks for a decision about an outstanding grade before leaving the frame. **Shots** groups cuts, ranges and output settings. Still **History** keeps version preview separate from Apply.
- **Protect** works on saved appearance. Skin tones, Brand colour and Custom region label manually drawn areas. A still box freezes every covered colour, including background. Video masks need review. The optional hex field compares an sRGB target to the preview mean and does not change the grade. Up to four locks can be active.
- The histogram samples the resulting preview in sRGB at up to 224 pixels on the longest edge. The three traces use 128 bins and square-root heights. The six swatches group the same opaque samples by weighted brightness. Empty bands show a dot. A crop indicator marks a selected region. Signed channel differences use result minus reference or target. These are preview aids. Independent decoded output checks and visual review remain necessary.

See [stage evidence](#document-27) for release checks and the distinction between implemented controls and target behaviour.

#### 2.3 Theme editor

The editor has Overview, Examples, Rules, Versions and Evaluation tabs. Examples show source/approved pairs and their theme-scoped approval provenance. Rules show plain-language meaning, applicability conditions, source correction and enabled state. A rule may be edited or revoked by a user; a planner may propose changes but cannot silently confirm them.

Versions display a diff: added/removed examples, changed rules, ranker artifact, parent version and creation reason. **“Use this version in project”** changes the selected project's pin through `PinProjectThemeVersion`. It does not re-render every approved clip. **“Make this the current theme version”** uses `ActivateThemeVersion` to change the theme's active version; other projects keep their existing pins. **“Preview theme update”** proposes new grades for selected clips while preserving their approved versions.

### 3. Intent, references and conversation

The composer placeholder is **“Describe the look or what you want to change.”** Above it are persistent context chips: selected clip occurrence, selected time range, selected region, active theme version and scope. Chips use readable names; internal UUIDs belong in diagnostics.

Every submitted utterance records its context snapshot. The visible transcript groups the request, resulting proposals, applied version and any later approval. Clicking an old turn opens its historical comparison; it does not mutate the current grade. The application must display **“Based on an earlier edit”** when that turn's base version differs from the current version.

A reference may supply the whole aesthetic or selected facets. The baseline matcher offers **Colour palette**, **Exposure**, **Contrast**, **Highlight softness**, **Shadow depth**, and **Saturation**, with all six selected by default and a strength control. It preserves the existing grade as its base and changes only the parameters mapped to the selected facets in document 05. Strength zero returns that exact base. Supporting copy says **“Unselected controls stay unchanged. A colour change can still affect the appearance of brightness or contrast.”** Facets do not promise independent perceptual properties or recovery of the reference's original camera settings.

**Skin treatment** is disabled for automatic reference matching until a validated local reference adapter supports it; the baseline global matcher must not pretend to isolate skin. P3 still supports reviewed manual local adjustments and full-appearance locks. If a grade already contains local layers or locks, the baseline statistical matcher explains that limitation and offers manual controls or an available bounded local-refinement workflow. Grain, lens effects, changed objects and relighting remain separately labelled capabilities, not hidden consequences of “Match reference”.

If a user says “like this but not the skin”, the interface displays the proposed interpretation before applying a candidate: **“Borrow the colour and contrast. Keep the selected person's skin treatment.”** If the person is ambiguous, the viewer asks **“Which person?”** and offers a click selection. The current grade remains available during clarification.

Explanations are optional. **“Show what changed”** reveals operations actually executed and their targets. It must derive from the recipe diff and measurements, not a model's unsupported claim that it recovered detail or understood a director's intent. Parameter units must match document 05. A correction that cannot restore clipped source detail is described as a tonal adjustment, not recovery.

### 4. Scope and learning controls

The scope selector has exactly four persistent values:

| Stored scope | UI label | Meaning |
|---|---|---|
| `region` | This region | Selected mask and source-time range in the current shot; requires a region. |
| `shot` | This shot | Current clip occurrence and applicable selected time range. |
| `project` | This project | Applicable shots in this project; explicit selection review precedes batch apply. |
| `theme` | Remember for this theme | Creates eligible preference evidence for this named theme, after the user confirms the proposed example/rule. |

Changing a context chip does not silently broaden scope. Changing shot clears incompatible region selections. A project-scope request presents affected shots and allows exclusions. The default scope resets to shot when there is no region. A user may keep a theme-scoped composer session active only while the persistent **“Remembering for [theme]”** indicator is visible.

**“Use for this shot”** applies a candidate. **“Approve this grade”** records that this outcome is accepted. **“Remember this result for [theme]”** is the explicit theme-scoped action. The confirmation panel states the source pair or confirmed rule, relevant facets and any applicability conditions. It says **“Add this example or rule to [theme] and use the updated theme for future proposals in this project. Your existing grades stay as they are.”** Its action is **“Add to theme”**; cancellation before submission leaves the current grade and theme unchanged. This is a product-learning confirmation, not a permission dialog for ordinary local editing.

Add to theme runs the disclosed sequence: append the explicit eligible evidence, `CreateThemeDraft`, validate the candidate version, `ActivateThemeVersion`, then `PinProjectThemeVersion` for this project. Each step uses the expected revisions/version IDs returned by the preceding committed receipts, with fresh guards before the next mutation. An example uses theme-scoped `ApproveGradeVersion`; a rule uses user `theme_rule_confirmed`. Success displays **“Theme updated for future proposals.”** It never regrades an accepted result or changes other projects' pins. Ranker training is a separate asynchronous operation whose result can enter a later validated version; Add to theme does not wait for or promise a newly trained model.

If a concurrency check or later step fails, keep committed evidence and receipts, stop the sequence, and display **“Your feedback is saved. Finish the theme update for this project.”** Show the completed step and current project pin, with Review update and Dismiss actions. Review reloads the current version/evidence and prepares a guarded continuation; it does not duplicate evidence, automatically merge conflicting rules or imply the whole sequence was rolled back. Future proposals keep using the project's actual pin until the pin step succeeds.

For pairwise feedback, show the same source and time in both variants. Controls are **“Prefer A”**, **“Prefer B”**, **“Equal preference”** (`choice=tie`), and **“Neither works”** (`choice=neither`). Equal preference expresses no ordering; it does not approve either result or infer that either is acceptable. **“Keep current grade”** is a separate selection action and records no pairwise judgment. A separate scope indicator determines whether the comparison is local feedback or theme evidence. “Neither” can collect a reason, but must not be converted into a fabricated A/B preference. V1 supports explicit rules-only theme duplication; it does not offer cross-theme example, comparison-history or ranker copying. A separately supplied manual reference remains available without treating another theme's history as eligible evidence.

### 5. Regions, time and appearance locks

Region mode supports a click/box proposal, additive/subtractive brush correction and a mask overlay. Until an automatic model is installed, manual masks remain available with accurate capability wording. A generated selection is labelled **“Review selection”** until inspected. A tracked region exposes a timeline coverage bar and low-confidence markers; those markers are review prompts, not calibrated probabilities unless the model has been calibrated. Final export of a local grade requires the referenced mask's approved review state under document 06. Confidence must not secretly reduce grade opacity; it controls review prompts and eligibility.

The user can set an in/out range with handles or keyboard. Display timecodes are converted to exact source-time ranges using document 06; the application never stores floating-point seconds as canonical time. A local instruction on a retimed host clip is disabled until the source-time mapping is valid.

V1 appearance locks preserve the selected region's complete RGB appearance from an identified baseline grade, as defined in document 06. The label is **“Keep this region unchanged”**, with the region and baseline shown. A request to preserve only hue or only brightness is not silently represented as an exact property-specific lock. The interface can offer the full-appearance lock or a supported grading constraint with an explicit distinction. Locks are visible in the inspector and included in proposals. A conflict produces **“This change conflicts with ‘Keep jacket unchanged’. Adjust the request or remove the lock.”** A lock is not secretly weakened to satisfy a more recent prompt.

### 6. Version history and asynchronous states

Drafts, applied versions and approved versions are distinct. Each version card can Preview, Compare, Apply or Approve. Applying a historical version uses its immutable recipe; editing it creates a new child. Undo/redo changes active pointers and creates appropriate history records; it does not rewrite an existing grade or preference event.

The UI maps the job protocol to understandable states: Queued, Analysing, Preparing preview, Ready, Cancelled, Failed and Outdated. Document 13 owns wire enum names. Each completion is bound to project revision, clip occurrence, base grade and theme version. On a stale completion, show **“A preview finished for an earlier edit.”** Actions are **“View separately”** and **“Dismiss”**; applying it requires a new validated command against the current state.

Cancellation stops future application of the job's output. A late worker response is not permission to restore it. A failed render retains the source and last good version. Jobs report phase/progress where known; an indeterminate spinner must not invent a percentage or completion time.

### 7. Error and capability copy

| Condition | Exact primary copy | Available recovery |
|---|---|---|
| No model configured | “Manual grading and saved themes are ready. Connect a model to use conversational grading.” | Manual controls; Settings. Development fake-planner mode visibly says “Recorded demo responses”. |
| Cloud unavailable | “The model is unavailable. Your edits are saved.” | Retry; continue manually; use cached recipes. No silent provider switch or extra upload. |
| Unknown colour interpretation | “Choose the source colour profile before grading.” | Inspect metadata; choose a supported verified profile; cancel. No automatic SDR assumption. |
| Unsupported Log/HDR/RAW | “This recording profile is not supported in this version.” | Explain supported input types; import an explicitly converted supported copy. |
| Missing media | “The source file is unavailable.” | Locate file; verify identity; browse existing previews. Do not export from a low-resolution preview without explicit preview-export choice. |
| Tracker uncertainty | “Review the selection at the marked times.” | Jump to markers; correct/retrack; narrow range; remove local adjustment. |
| Export failure | “Export did not finish. Your project is saved.” | Retry to new location; show error details. Incomplete files are not labelled completed. |
| Unsupported timeline element | “Some timeline elements need preparation before this round trip.” | Review each element; cancel; import a prepared supported duplicate. Never silently discard titles/retimes. |
| Theme mismatch | “This example belongs to a different theme.” | Keep separate; open the example's original theme. No cross-theme example-copy action is offered in v1. |

### 8. Keyboard and accessibility contract

Use native focus order and accessible names for all controls. Space toggles playback when focus is outside text inputs; left/right step presentation frames; I/O set range bounds; Escape exits selection or closes the topmost transient panel. Command-Z and Shift-Command-Z undo/redo. Command-Return submits a prompt. Keys 1–3 preview candidates only when the candidate tray owns focus; they do not approve or teach a theme. Keyboard actions are listed in menus and can be remapped where conflicts arise.

The comparison divider is keyboard adjustable and exposes its percentage. Masks have named targets, textual state and high-contrast outlines; red/green colour alone cannot convey acceptance or failure. VoiceOver announces the selected clip, source time, applied version and scope when context changes, with throttled progress updates. Respect Reduce Motion and system text scaling. A region can be selected from a named region list. The manual mask Box tool offers a percentage slider for each edge so a creator can set a rectangle without a pointer. Cancel returns to the earlier draft. The box is bound to the paused source frame and the current coverage operation. Destructive project deletion is separate from reversible grade changes.

### 9. Commands and evidence mapping

The native coordinator owns writes. UI actions use `CommitManualGrade`, `MaterializeProposalCandidates`, `ApplyGradeProposal`, `SelectGradeVersion`, `ApproveGradeVersion`, `RecordFeedback`, `RevokeFeedback`, `CreateThemeDraft`, `ActivateThemeVersion`, `PinProjectThemeVersion`, `RenameTheme`, `ArchiveTheme` and `DuplicateTheme` as appropriate; exact payloads are specified in documents 09 and 13. Feedback kinds are `user_utterance`, `candidate_selected`, `candidate_rejected`, `pairwise_judgment`, `grade_approved`, `theme_rule_confirmed` and `feedback_revoked`. The UI must not invent parallel event kinds. Use `RevokeFeedback` to append a revocation; an arbitrary `RecordFeedback` call is not a substitute for the revocation transaction.

Before presenting a comparison that can receive feedback, `MaterializeProposalCandidates` stores all validated candidates as immutable unapproved GradeVersions and returns the candidate-to-grade mapping. This internal step changes no working/accepted pointer, theme evidence or semantic project revision, and requires no user dialog. Pairwise feedback records the two resulting grade IDs, so an unselected candidate remains reproducible. Applying a candidate subsequently activates its materialized version through the current-context guards; materializing one sibling must not invalidate the others.

Every action carries actor, scope, theme context, project/clip context and an expected revision when mutating current state. A draft request may be planner-originated; an approval or confirmed theme rule must be user-originated. Candidate selection is audit context only. Only eligible explicit theme-scoped user evidence enters learning under document 07. Derived telemetry used for evaluation is local and separately versioned; it does not bypass learning eligibility.

### 10. End-to-end acceptance scenarios

**UX-01 — First still without credentials.** Given a supported tagged SDR image and no model, import and move exposure. The preview updates, Save creates a replayable version, and reopening reproduces the recipe. No network request occurs; no approval/preference event is fabricated.

**UX-02 — Reference-guided reel.** Import three supported clips, attach one reference, select palette and contrast, and request candidates. Each proposal identifies its base/theme version. Use for this shot invokes `ApplyGradeProposal`; it does not invoke theme learning. The other two clips remain unchanged until batch application is chosen.

**UX-03 — Conversational correction.** On an applied candidate say “Less orange, but keep the contrast.” Store `user_utterance` with shot scope and its context. The proposal changes only supported relevant operations, retains the prior version and shows the actual diff. An ambiguous target produces a clarification, not a guessed broader edit.

**UX-04 — Sky versus blue clothing.** Select the sky, review the mask and say “Darken this.” Apply region scope. A blue jacket outside the mask follows only the existing global grade. Acceptance requires mask coverage and leakage checks under documents 06/15, plus a correct source-time binding.

**UX-05 — Limited time range.** Select a face and a subrange. Apply an exposure adjustment. Frames outside the defined range retain the prior recipe result, subject to documented transition envelopes. Scrubbing backward and random-order rendering reproduce the same result.

**UX-06 — Approve without teaching.** Click Approve this grade on a shot. `ApproveGradeVersion` records user `grade_approved` with shot scope. It creates an approved version pointer but adds no theme example, preference pair or rule.

**UX-07 — Teach an approved example.** Click Remember this result for the active theme and review the source/result pair and future-proposals disclosure. Confirm Add to theme. Explicit theme-scoped `grade_approved` creates eligible evidence; the sequence constructs, validates and activates the candidate theme version, then updates this project's pin using committed receipts. A new proposal retrieves the added example when applicable, while accepted grades and other project pins remain unchanged. Inject a concurrent theme change between steps: the evidence survives, the pending-update banner identifies the actual pin, and retry cannot create a duplicate approval/example.

**UX-08 — Teach a comparative preference.** Compare two variants of the same frame with theme scope. Both candidates have already been materialized without applying or approving either. Choose Prefer B and optionally “A makes skin too orange”. Record `pairwise_judgment` with right preference and the exact left/right grade IDs. Any inferred rule remains proposed until `theme_rule_confirmed`; no rejection of all warm grades is inferred automatically.

**UX-09 — Reject both candidates.** Choose Neither works. Record the corresponding pairwise outcome, retain the prior applied grade and offer Refine direction. The ranker does not receive a made-up binary winner.

**UX-10 — Isolate themes.** Teach warmer highlights to “Summer” and switch a different project to “Noir”. Retrieval and ranking exclude Summer evidence before scoring. The user can verify provenance in the example list; no cross-theme changes appear.

**UX-11 — Roll back a theme.** Preview a newly learned version and prefer the older version. `PinProjectThemeVersion` changes this project's pin using the command's expected revision checks. A separate `ActivateThemeVersion` action can make the old version the theme's current default. Both immutable versions remain available, and old accepted grades render identically to their earlier pinned recipes.

**UX-12 — Overlapping jobs.** Submit A, then manually edit and submit B. Complete A after B. A is Outdated and cannot replace B. View separately remains possible; applying A requires an explicit fresh command and never erases the manual edit's history.

**UX-13 — Offline recovery.** Disconnect during optional cloud analysis. The job fails with the stated copy, edits remain durable, and manual grading/export continue. Reconnect and retry creates a new request linked to the original; duplicate late responses cannot double-apply.

**UX-14 — FCP round trip.** Import a supported FCPXML duplicate, review its preflight, grade and export rendered replacements plus a new timeline. The original timeline is retained. Unsupported elements block the affected round trip or require a documented prepared copy; they are not silently omitted. Return copy says “Graded media; underlying ThemeGrade controls remain in the project.”

**UX-15 — Source/profile repair.** Import unverified Log footage. No colour analysis or grading runs under an assumed SDR profile. After importing an explicitly converted supported source, the app creates a new asset identity and records provenance. Old cached proposals are invalidated rather than relabelled as correct.

**UX-16 — Revoke accidental learning.** Open theme evidence and revoke a mistaken confirmation. `RevokeFeedback` appends `feedback_revoked`; build a successor theme version from eligible evidence and activate/pin it explicitly as applicable. The historical theme remains replayable, while future learning excludes the revoked item. Other themes are unaffected.

### 11. Handoff and verification

UX automation must exercise the invariants above with deterministic workers before optional model tests. Screenshots validate composition, aspect ratios and readability; state assertions validate scope, immutable versions, stale jobs and keyboard accessibility. Acceptance evidence must include both the visible result and the coordinator's durable records. A successful-looking preview alone is insufficient for a learning or interoperability test.

---

# Document 04

## ThemeGrade — System Architecture

Version: 1.0.0-spec. This is the implementation architecture for P0–P4, with explicit extension boundaries for P5. Read [02_SCOPE_AND_DECISIONS.md](#document-02) first. The architecture is a design; no runtime measurements are implied.

### 1. Architecture goals

The application must remain useful when a model is unavailable, reproduce an accepted grade without inference, prevent one theme's feedback from modifying another, and render a whole video without frame-by-frame creative decisions. The UI, colour renderer, media pipeline, preference system and optional model adapter are separate components with versioned contracts.

One native coordinator owns all durable application mutations. Analysis produces evidence and candidate recipes. Rendering produces pixels from an already validated recipe. A model response cannot directly mutate a theme, overwrite a source or start an export.

```mermaid
flowchart TD
  UI["SwiftUI workspace"] --> C["Native coordinator"]
  C --> DB["SQLite and blob store"]
  C --> J["Job scheduler"]
  J --> A["Analysis worker"]
  J --> V["Optional vision planner"]
  J --> R["Colour and media renderer"]
  A --> P["Validated proposals"]
  V --> P
  P --> C
  R --> E["Preview and local exports"]
```

### 2. Runtime components and ownership

| Component | Concrete baseline | Owns | Must not own |
|---|---|---|---|
| Application shell | SwiftUI, Swift 6 language mode, macOS 14+ on Apple Silicon | Navigation, accessibility, view state, user commands, file pickers | SQL mutation, long render loops, model parsing |
| ProjectCoordinator | Swift actor | Command validation, optimistic revision checks, grade/theme activation, transactions, event delivery | GPU execution, unbounded background work |
| ProjectRepository | Native wrapper around bundled SQLite 3.51.3 | DDL, migrations, snapshots, atomic transactions, idempotency receipts | Model inference, UI-dependent state |
| ContentStore | Native file service | SHA-256 verification, atomic blob publication, leases, references, cleanup | Editing original source bytes |
| MediaService | AVFoundation, ImageIO, VideoToolbox as appropriate | Metadata, decode, timestamp mapping, audio handling, encode | Inferring an unknown colour profile from appearance |
| RenderService | C++20 core through a C ABI; CPU and Metal backends | Recipe compilation, deterministic pixel transforms, view conversion | LLM calls, database writes, sequential mask tracking |
| AnalysisHost | Bundled helper; Python 3.11 worker | Descriptors, shot analysis, reference fitting, tracking adapters, preference fitting | Canonical database mutations or provider credentials |
| CloudVisionPlanner | Native URLSession service | Approved provider request, Keychain lookup, schema-normalized response | Source uploads outside selected settings, applying a grade |
| JobScheduler | Swift actor | Priorities, budgets, cancellation, checkpoints, stage progress | Changing project meaning after a job was enqueued |
| ExportCoordinator | Native job client | Frozen export snapshot, preflight, output manifest, atomic finalization | Quietly substituting a different grade or profile |

Swift actors provide ownership boundaries; they do not make a blocking operation safe for the main thread. SQLite work, hashing, decode, colour compilation and model work execute on bounded dedicated executors. UI updates arrive as immutable snapshots on MainActor.

### 3. Repository and build layout

The implementation starts as one repository. Paths below are normative module boundaries; individual type filenames may vary without changing contracts.

| Repository path | Contents |
|---|---|
| `apps/macos/ThemeGrade/` | SwiftUI application, application lifecycle, settings and accessibility |
| `apps/macos/AnalysisHost/` | Signed helper/XPC host and transport bridge for the worker |
| `packages/ThemeGradeContracts/` | Swift typed IDs, recipe/context DTOs, semantic validators |
| `packages/ThemeGradeCore/` | Swift wrapper over the stable C ABI |
| `packages/ThemeGradePersistence/` | Bundled SQLite integration, migrations, repository and content-store services |
| `packages/ThemeGradeMedia/` | Decode, frame indexing, orientation, audio and export |
| `packages/ThemeGradePlanning/` | Recorded planner, native cloud adapter, context builder and proposal validator |
| `native/core/include/` | Public C ABI, version negotiation and frame descriptors |
| `native/core/src/` | CPU reference renderer and canonical recipe compiler |
| `native/core/metal/` | Metal kernels with the same numerical semantics |
| `services/analysis/themegrade_worker/` | Python RPC server, analysis algorithms and optional adapter registry |
| `schemas/` | JSON Schema 2020-12 source contracts and schema-generation tests |
| `fixtures/` | Generated media, recipes, manifests, known failures and golden numeric values |
| `tests/` | Cross-language contract, replay, media, integration and evaluation harnesses |
| `plugins/fxplug/`, `plugins/ofx/` | P5 wrappers; excluded from v1 build until their capability gates pass |
| `tools/` | Bootstrap, fixture generation, schema checks, packaging and benchmark commands |
| `docs/spec/` | This Markdown pack, copied intact before implementation |

Use CMake for the portable core, Swift Package Manager for native modules, and an Xcode project/workspace for the app, entitlements and helper embedding. Python dependencies are locked with hashes for the shipped arm64 runtime. No dependency is downloaded at application startup. [21_DEPENDENCIES_AND_LICENSES.md](#document-21) owns external versions and verification obligations.

The root task runner must expose `bootstrap`, `contracts`, `test-core`, `test-worker`, `test-native`, `fixtures`, `benchmark`, `package` and `check-spec-links`. A wrapper script may implement these without adding a task-runner dependency. Commands return nonzero on failure and write machine-readable results alongside concise console summaries.

### 4. Native command boundary

Views dispatch typed commands to ProjectCoordinator. They never call the Python worker or mutate a database row directly. The coordinator returns either a committed receipt or a typed failure. The receipt includes command ID, project ID, new project revision and affected version IDs.

Every durable mutation includes a UUIDv7 `command_id` and the applicable project or theme revision guard; commands affecting a grade also bind the base grade version. Project revision tracks semantic editing context, while append-only candidate materialization, comparison evidence and job metadata do not increment it. The same command with the same canonical payload is idempotent. A changed payload under an existing ID is an error. [13_API_AND_JOB_PROTOCOL.md](#document-13) owns command envelopes, job state and wire semantics.

For manual slider motion, keep a transient in-memory draft at interactive frequency. Coalesce pointer movement. On gesture completion or explicit Apply, create one immutable grade version and one undo entry. Escape restores the draft's baseline. The UI may show a transient render, but approved exports use only committed versions.

Undo changes an active pointer through a new coordinator transaction; it does not delete version history or overwrite previous recipes. Redo is invalidated by a new branch. Revoking learning evidence is a separate explicit action from undoing a visual edit.

### 5. Rendering API and data ownership

The core must provide a C ABI with opaque renderer/compiled-recipe handles. Swift/C++ interoperability is possible, but a C ABI keeps plugin and worker bindings independent of Swift-specific ownership. The initial exported functions are:

~~~c
typedef struct TGEngine TGEngine;
typedef struct TGCompiledRecipe TGCompiledRecipe;
typedef struct TGFrameView TGFrameView;
typedef struct TGRenderRequest TGRenderRequest;
typedef struct TGError TGError;

uint32_t tg_abi_version(void);
TGEngine *tg_engine_create(const char *backend_id, TGError *error);
int tg_recipe_compile(TGEngine *, const uint8_t *json, size_t length,
                      TGCompiledRecipe **out_recipe, TGError *error);
int tg_render(TGEngine *, const TGCompiledRecipe *,
              const TGFrameView *input, TGFrameView *output,
              const TGRenderRequest *, TGError *error);
void tg_recipe_destroy(TGCompiledRecipe *);
void tg_engine_destroy(TGEngine *);
~~~

The implementation must add caller-owned error storage, explicit buffer lengths and versioned struct sizes. An exception must never cross the ABI. Handles are opaque, owned by the caller and destroyed exactly once. A compiled recipe is immutable and thread-safe for reads; backend command buffers and scratch memory belong to an invocation or a bounded pool. Cancellation is checked between tiles/dispatches and frames, never by freeing an in-use buffer.

`TGFrameView` v1 describes float32 interleaved RGBA, width/height, byte stride, accessible byte count, declared encoding profile, top-left orientation-normalized coordinates and straight alpha. Validate multiplication/stride overflow, aliasing and extent before reading memory. Separate input and output buffers are required in the first implementation. Alpha remains unchanged. Zero-alpha RGB and unpremultiplication are specified by the colour document.

For the encoded-source route, the descriptor profile must equal the recipe's `input_profile_id`. For the predecoded route, `input_stage=working_linear` requires recorded decode provenance proving the source profile matches the recipe and the conversion version is `tg-color-1`. A `linear_rec709_d65` buffer is not permission to reinterpret arbitrary linear data.

`TGRenderRequest` includes source time, render purpose (`preview`, `analysis`, `export`), requested region/tile, dimensions, view profile when appropriate, immutable mask artifacts and cancellation handle. Its output_stage is normally `profile_encoded`. A validated export conversion plan may request `final_working_linear`, receiving the final clamped linear Rec.709 image before output encoding; the pinned `tg-export-linear-profile-1` plan then encodes the chosen output profile exactly once. This does not reinterpret already encoded pixels. A preview may request `srgb_display_v1` without changing the recipe's export profile. The OS display conversion is applied once after the declared preview encoding. Ordinary export uses the pinned recipe output profile. Cache identity includes purpose, output stage, view configuration and any export conversion-plan digest.

Pixel mathematics, operation ordering, curves, LUT interpolation, local compositing and tolerances are defined in [05_COLOR_ENGINE.md](#document-05). Frame order must not affect output. No renderer API may depend on the previously rendered frame.

### 6. Analysis process and capability boundary

The worker speaks the JSON-RPC profile in 13. It receives a frozen context plus capabilities for per-job staged files. It returns proposed data and artifacts; the coordinator validates bytes and hashes before publication. It receives neither the canonical database path nor a provider credential. A relative file reference is meaningful only inside the authorized job root.

For development, a direct subprocess runner is allowed and explicitly documented as trusted bundled code without an OS isolation guarantee. Production packaging adds `AnalysisHost.xpc` as a sandboxed native helper with no network entitlement. The helper owns Python's private stdin/stdout pipes, forwards framed bytes over a narrow XPC bridge, and materializes only the approved job inputs in its private container. Source handles/bookmarks are scoped to the selected file and released after staging. The canonical database is never shared through an app-group directory with the worker.

Large outputs return as relative artifact descriptors. The native bridge opens the authorized file, verifies its length and digest, copies it to a native staging area, and publishes it into ContentStore. Returning a pathname does not grant access to unrelated paths. No shell command is constructed from a model reply or filename. The worker's module registry is bundled and allowlisted; user text cannot name a Python import.

The helper process may restart after a crash. Restart does not replay a mutation: only idempotent analysis jobs with still-valid frozen context are eligible for a user-visible retry. Training and export jobs require their checkpoint policy; accepted recipes remain accessible if Python fails entirely.

### 7. State, storage and cache layers

There are four distinct layers:

1. Immutable source media, referenced through a bookmark or an explicitly managed copy.
2. Canonical project/theme metadata in SQLite and immutable recipe/evidence blobs.
3. Rebuildable analysis artifacts, previews and masks with explicit dependencies.
4. Ephemeral UI drafts, provider request buffers and per-job temporary output.

Deleting a cache must not delete an approved example, a mask revision required by a saved grade, or the only managed source copy. An artifact promoted to a saved recipe dependency is durable even if it was originally computed as a cache. Garbage collection traces live project, grade, theme and export-manifest references; it respects open job leases. [09_DATA_MODEL_AND_STORAGE.md](#document-09) owns concrete tables and bundle rules.

The canonical render-cache key is a digest of source hash, source presentation time, decode profile/configuration, engine version, recipe digest, all mask/LUT digests, output size, backend numerical mode, purpose and view profile. Display-dependent caches also include the display-config digest. A stale preview can remain visible while a new one computes, but must be labelled and never used as export input.

### 8. Main flows

#### Import and first grade

The picker grants source access. MediaService probes the file, records immutable metadata and hash, validates the colour-profile declaration, and creates a clip occurrence. The coordinator commits the import, creates an identity recipe, and schedules thumbnails/descriptors. Rendering is available before analysis finishes. Unknown-profile media enters a visible needs-profile state instead of receiving a guessed conversion.

#### Conversational revision

The coordinator first stores the user's utterance with explicit scope. It snapshots source, grade, theme and region state. ContextBuilder retrieves eligible same-theme evidence. A planner or deterministic fitter returns candidates. Each passes structural, semantic and contextual checks, then all valid candidates are materialized as immutable unapproved GradeVersions before comparison. Materialization does not change the active pointer or semantic revision. Applying a candidate changes the working grade; approving it is another action; teaching a theme is another scoped action.

#### Theme update

Eligible explicit evidence is collected into an immutable candidate theme version. Deterministic retrieval works even when there is insufficient data for ranking. Optional training produces a candidate artifact and evaluation report. Activation validates/selects the existing candidate version and changes the theme's active pointer. The disclosed Add to theme action also updates the current project's pin for future proposals after revision checks; other projects retain their previous pins. Accepted grades retain their exact recipes and versions.

#### Export

The coordinator freezes the source mapping, recipe, masks, profiles, codec and destination into an ExportSnapshot. Export preflight verifies sources and representability. A job writes a temporary output, validates duration/metadata and moves it to the chosen destination atomically. The manifest identifies the exact grade. An edit made while export runs creates a different grade and does not affect the running export.

### 9. Failure containment and extension points

An invalid proposal affects its job, not the current grade. A worker crash affects analysis, not source access or manual rendering. A corrupt blob is quarantined and reported with the affected version; it must not be silently replaced with a different example. A GPU failure may fall back to the CPU path only if the same recipe is supported and the user is informed of changed performance. It must not fall back to a different colour transform.

P5 plugins load the same compiled recipe format and renderer. They do not embed a conversational agent in a host render callback. Host-time/profile mapping is an adapter contract with its own tests. Broader camera transforms, texture operations and research models require explicit versioned capability additions, as described in [25_ADVANCED_EXTENSIONS.md](#document-25).

### 10. Architecture acceptance

The first vertical slice opens one declared sRGB image, applies +1 EV through the CPU core, commits the resulting recipe, closes/reopens the project and reproduces it without Python or credentials. The next slice substitutes Metal within the defined tolerance. The next adds a recorded proposal, then theme-scoped evidence, then real analysis. This order establishes the deterministic product foundation before adding model variability.

References: source IDs S36 (Swift interoperability), S37/S51 (Apple media APIs), S38/S54 (SQLite), S39 (JSON-RPC), S40 (canonical JSON) in [20_RESEARCH_AND_SOURCE_REGISTER.md](#document-20). These references support platform contracts; the component split and defaults above are product design decisions.

---

# Document 05

## ThemeGrade — Colour Engine and Grading Mathematics

Version: 1.0.0-spec. Engine semantics: tg-color-1. Applies to P0–P5. Normative.

### 1. Purpose and boundary

This document defines a reproducible SDR pixel transform. It is the authority for colour profiles, operation names, parameters, interpolation, clamping, reference fitting and LUT export. A planner chooses validated parameters; it never supplies executable shaders or unrestricted mathematical expressions. Every rendered version MUST preserve the source media and pin its recipe, input interpretation, engine version and referenced artifacts.

The baseline changes colour and tone while retaining spatial geometry. It does not claim that clipping preserves tonal detail, that a LUT recreates different lighting, or that a reference image contains recoverable camera metadata. Grain, halation, relighting, denoising, sharpening, optical blur and texture generation are outside tg-color-1. They require separately versioned operations.

### 2. Profiles and sample interpretation

#### 2.1 Accepted profile identifiers

| ID | Primaries / white | Encoded-to-working conversion | Permitted initial use |
|---|---|---|---|
| srgb_display_v1 | Rec.709/sRGB primaries, D65 | Piecewise sRGB display EOTF below | Tagged sRGB stills and explicitly declared sRGB SDR media |
| rec709_bt1886_zero_black_v1 | Rec.709 primaries, D65 | V raised to 2.4 | SDR Rec.709 video viewed on the specified ideal zero-black reference display |
| linear_rec709_d65 | Same | Identity | Internal renderer buffers only; not a user-import profile |

Working RGB is normalized display-linear RGB with reference white 1.0. The luminance vector is exactly w = (0.2126, 0.7152, 0.0722), so Y = w dot RGB. This is a practical display-referred SDR baseline; it is not a scene-referred exposure reconstruction.

For srgb_display_v1, use the following functions. Their low linear branches explicitly extend to negative intermediate values:

~~~
decode_srgb(V) =
    V / 12.92                              if V <= 0.04045
    ((V + 0.055) / 1.055) ** 2.4           otherwise

encode_srgb(L) =
    12.92 * L                             if L <= 0.0031308
    1.055 * L ** (1 / 2.4) - 0.055         otherwise
~~~

For rec709_bt1886_zero_black_v1:

~~~
decode_709_display(V) = V ** 2.4
encode_709_display(L) = L ** (1 / 2.4)
~~~

These equations intentionally do not invert the BT.709 camera OETF. Rec.709 primaries, a BT.709 signal tag and the display EOTF describe different things. The application MUST label its selected interpretation “Rec.709 SDR — gamma 2.4 reference display” and MUST NOT describe it as camera-linear decoding. A video transfer tag identifying BT.709 is eligible for this explicitly recorded display interpretation; it does not prove the camera's exact rendering history.

The sRGB equations are extended above 1.0 and below zero internally where specified. Negative values use the low linear branch and are never passed to a fractional power. Profile conversion uses working linear light, not a direct change of metadata labels. Unknown ICC profiles, Display P3, unverified Log, PQ, HLG, RAW and Dolby Vision require a validated future adapter or fail with E_COLOR_PROFILE_UNKNOWN / E_UNSUPPORTED_MEDIA.

#### 2.2 Decode contract and alpha

The core accepts orientation-normalized, top-left-origin, interleaved float32 RGBA with an explicit stride and profile. External decoding MUST perform sample-range and YCbCr-to-RGB conversion exactly once, as specified in 10_MEDIA_AND_EXPORT.md.

Core input alpha is straight, finite and in [0,1]. A decoder receiving premultiplied RGB MUST unassociate it before the core. At alpha <= 1e-8 it MUST set RGB to zero; otherwise it divides premultiplied RGB by alpha. The core preserves alpha. At alpha zero it emits zero RGB. Colour operations never infer a background colour.

Finite encoded RGB outside [0,1] is clamped on import into this bounded SDR pipeline and counted as input_range_clipped. Any NaN or infinity in decoded samples aborts the asset's render with E_UNSUPPORTED_MEDIA. Alpha outside [0,1] is an invalid decode result, not silently repaired.

An internal working-linear buffer may bypass decoding only when its provenance includes the source profile, conversion version tg-color-1, media digest and source time. These MUST match the recipe and render request. “Looks linear” is insufficient.

### 3. Recipe contract and fixed operation order

RecipeV1 has the following required fields; the complete machine schema is owned by 09_DATA_MODEL_AND_STORAGE.md.

~~~
schema_version: "1.0.0"
engine_version: "tg-color-1"
source_asset_id: UUIDv7
clip_instance_id: UUIDv7
input_profile_id: one of the two accepted encoded profiles
working_space_id: "linear_rec709_d65"
output_profile_id: one of the two accepted encoded profiles
global_ops: OpsV1
global_keyframes: []
global_lut: null or LutRefV1
local_layers: []
appearance_locks: []
~~~

An OpsV1 contains exactly six objects in the order below, with shape {op_id, params}. Unknown operations, duplicate operations, missing parameters, additional parameters and out-of-range values fail E_SCHEMA. The coordinator MAY fill defaults while constructing a proposal; stored recipes MUST contain every value explicitly.

| Order | op_id | Parameters and units | Bounds | Identity/default |
|---|---|---|---|---|
| 1 | exposure | ev, stops | [-4,4] | 0 |
| 2 | balance | warmth, tint, normalized creative controls | Each [-1,1] | Both 0 |
| 3 | contrast | amount, dimensionless | [0.5,1.5] | 1 |
| 4 | curve | y, five encoded-domain ordinates | Five finite nondecreasing values in [0,1] | [0,0.25,0.5,0.75,1] |
| 5 | split_tone | shadow_rgb, highlight_rgb | Each is three finite values, each in [-0.1,0.1] | Both [0,0,0] |
| 6 | saturation | amount, dimensionless | [0,2] | 1 |

Decode → photo detail → masked lighting → global OpsV1 → optional global LUT and local contrast → remaining local layers → appearance locks → final gamut clamp → output encoding. Keep the relative order of layers within each pass. Identity operations SHOULD bypass computation, but bypasses MUST meet the same numerical gates.

#### 3.0 Photo detail

A still recipe MAY carry an optional `detail` object: `sharpness` and `texture` in [0,1], the measured `blur` (Gaussian sigma in source pixels, [0,3]), `edge` (the source's longest side in pixels), `grain` and eight `noise` levels from dark to bright, all on encoded luma. A recipe without it keeps its original canonical document and digest. The host applies it to the decoded photo before the engine runs, so `tg-color-1` never sees it and its gates are unchanged. An appearance lock's baseline uses the detail saved with that baseline.

It changes encoded Rec. 709 luma only and scales linear RGB by the resulting ratio. First a Wiener filter for the measured blur runs in linear light. Then a guided filter at two sizes raises texture. Both are weighted by how far the variance around the local mean is above the noise, and both are held to the range of the pixels around them with a small allowance. Blur and grain scale with the rendered size. Video and .cube export don't support it. The method and its pass marks are in [N21](../docs/next-stage-plans.md#n21--clearer-photos).

#### 3.1 Exposure

For linear colour C:

~~~
C' = C * 2 ** ev
~~~

Exposure is a creative gain on the normalized signal, not a promise to recover clipped camera highlights. Intermediate values above 1.0 are retained until a specified domain clamp.

#### 3.2 Balance

Let a = warmth and b = tint. Define:

~~~
gR = 2 ** ( 0.25*a - 0.125*b)
gG = 2 ** ( 0.25*b)
gB = 2 ** (-0.25*a - 0.125*b)
normalizer = 0.2126*gR + 0.7152*gG + 0.0722*gB
C' = C * (gR,gG,gB) / normalizer
~~~

Multiplication and division are channel-wise. Positive warmth increases red relative to blue. Positive tint increases green relative to red/blue. The UI MUST label this tint direction; it MUST NOT present the parameter as a camera Kelvin or standardized mired value. The normalization preserves the luminance of a neutral white before clipping.

#### 3.3 Contrast

Use pivot p = 0.18 and epsilon = 1e-8:

~~~
Y = dot(w,C)
scale = (max(Y,epsilon) / p) ** (amount - 1)
C' = C * scale
~~~

This changes contrast around a fixed linear-luminance pivot while preserving pre-clamp RGB ratios. It leaves zero black at zero and leaves a neutral 0.18 unchanged. The fixed epsilon defines behaviour near black and avoids division by zero.

#### 3.4 Tone curve

The fixed encoded-domain abscissae are x = [0,0.25,0.5,0.75,1]. Each channel is encoded with the extended sRGB function, mapped through the monotone piecewise-linear curve, then decoded with extended sRGB:

~~~
u = encode_srgb(C_channel)
v = piecewise_linear(x,y,u)
C'_channel = decode_srgb(v)
~~~

For u within [x_i,x_(i+1)], use v = y_i + (y_(i+1)-y_i)*(u-x_i)/(x_(i+1)-x_i). At an exact knot, either adjacent interval returns the same value. For u > 1, use v = y_4 + 4*(y_4-y_3)*(u-1). For u < 0, use v = y_0 + 4*(y_1-y_0)*u. This signed extension is required because a local layer may receive negative intermediate channels from prior split tone or saturation. The low linear branches of sRGB encode/decode preserve these values. No implicit clamp occurs at a local-layer boundary.

This is a shared creative curve domain even when the source/output is Rec.709 video; it is not an undocumented conversion of the source profile. Equal neighbouring ordinates are permitted and intentionally flatten that range. Automatic fitting MUST NOT create a nonmonotone curve. Independently moving five RGB channels is not supported: one curve applies to all three channels.

#### 3.5 Split tone

Let vS and vH be the two supplied RGB vectors. Remove their luminance component:

~~~
dS = vS - dot(w,vS)*(1,1,1)
dH = vH - dot(w,vH)*(1,1,1)
y = clamp(dot(w,C),0,1)
s = 4*y*(1-y)**2
h = 4*y*y*(1-y)
C' = C + s*dS + h*dH
~~~

The weights are zero at exact black and white. The operation preserves linear luminance before clipping. Intermediate negative RGB is allowed after this stage; the subsequent saturation operation is linear and accepts it. The final clamp and diagnostics report lost gamut.

#### 3.6 Saturation

~~~
Y = dot(w,C)
C' = Y*(1,1,1) + amount*(C - Y*(1,1,1))
~~~

Amount zero is luminance-preserving monochrome. Amount one is identity. This is not a perceptually uniform saturation operator. Its limitations MUST be reflected in user tests; the application MUST NOT silently replace it with a host's differently defined saturation control.

### 4. Optional global LUT and interpolation

LutRefV1 contains sha256, size, strength and input_domain. Size MUST be 17, 33 or 65. Strength MUST be in [0,1]. Input domain MUST be srgb_encoded_v1. A LUT has N cubed RGB vertices, each finite and in [0,1]. The artifact digest is the SHA-256 of canonical manifest bytes; that manifest includes the SHA-256 of the canonical float32 vertex blob and its size/domain. The dependency is therefore bound transitively. Arbitrary parser-dependent ordering is forbidden.

LutManifestV1 has exactly schema_version="1.0.0", artifact_type="lut3d", size, input_domain="srgb_encoded_v1", output_domain="srgb_encoded_v1", vertex_order="r_fastest", vertex_format="rgb_float32le", vertex_blob_sha256 and source_file_sha256. The source-file digest is nullable for generated tables. The manifest's size must match the recipe reference and the vertex byte length must be size**3*3*4. Canonicalize its JSON using the pack's RFC8785 rules before hashing. The recipe's sha256 refers to this manifest digest, not to arbitrary original .cube file bytes.

Vertex order is red-fastest: index = r + N*(g + N*b), followed by RGB output channels. Values are little-endian float32 in the canonical artifact. Importing a .cube file requires a supported size, a single 3D table, DOMAIN_MIN=(0,0,0), DOMAIN_MAX=(1,1,1), and an explicit declaration that both input and output use the required sRGB encoded domain. Unsupported shapers, 1D tables, extended domains or camera LUTs fail E_UNSUPPORTED_MEDIA.

For each channel u in [0,1], set f=u*(N-1), i=min(floor(f),N-2), t=f-i. Interpolate the eight vertices with the product weights (1-tR or tR), (1-tG or tG), and (1-tB or tB). At u=1, i=N-2 and t=1. Trilinear interpolation is normative; tetrahedral interpolation is not an interchangeable implementation.

~~~
bounded = clamp(C,0,1)
u = encode_srgb(bounded)
mapped = decode_srgb(trilinear_lut(u))
C' = (1-strength)*C + strength*mapped
~~~

At strength zero the entire LUT stage is bypassed. At nonzero strength, the number of channels changed by the bounded-domain clamp is recorded as lut_domain_clipped. Alpha does not enter a LUT.

### 5. Local layers, locks and animated controls

Local layers apply the same six operations to the current linear image. For a layer mask M, scalar opacity o, and local transform F:

~~~
m = clamp(M,0,1) * o
C_next = (1-m)*C_current + m*F(C_current)
~~~

A local layer with `placement` set to `before_grade` adjusts only exposure, warmth and tint on decoded linear pixels. This restriction applies to every keyframe. Omit `placement` for ordinary local layers to preserve existing canonical bytes. Reject other values. Each pass follows array order and a later layer sees the earlier result. Masks are sampled at source presentation time and normalized source coordinates according to 06_VIDEO_AND_MASKS.md. Global LUTs are not allowed inside local layers in v1. A layer inactive outside its half-open source range is an exact identity.

Global and local keyframes contain source_time, a complete OpsV1 and an outgoing interpolation value of linear or hold. Numeric parameters interpolate component-wise. Interpolating two valid monotone curves this way preserves monotonicity. Before the first keyframe, use the static OpsV1. After the last, hold the last. Between anchors, use the earlier anchor's outgoing interpolation. The exact-time upper anchor takes precedence. Arrays, operation order and LUT artifact identity do not interpolate.

Appearance locks are evaluated after all local layers. They restore a pinned baseline render under a tracked mask, not an imagined “natural skin colour.” Masks equal to one restore all three baseline channels; feathered edges blend. Locks never modify alpha. Baseline dependencies MUST be acyclic and limited to depth 16. See the lock conflict and compositing rules in 06.

### 6. Final clamp, output and preview

After local processing and locks:

~~~
final_linear = clamp(C,0,1)
encoded = encode_profile(final_linear, output_profile_id)
~~~

Diagnostics separately count negative and greater-than-one channels before final clamping, and report per-frame affected-pixel fractions. A warning means the chosen grade exceeded the bounded gamut; it is not proof the original camera clipped.

The core returns straight-alpha float32 RGBA. Premultiplication, integer quantization and codec conversion occur only in the explicit exporter. A still exporter that supports transparency MUST preserve alpha; opaque video exports require opaque input or an explicit background-compositing choice.

A validated export conversion plan may request output_stage=final_working_linear and receive the final clamped linear buffer for one explicitly selected output encoding by MediaService; it must not request a second creative pass. A preview may request view_profile_id=srgb_display_v1 from the same final linear image without changing the saved recipe's output_profile_id or digest. The OS display/ICC conversion is a separate viewing step. Export MUST use the pinned output profile. A screenshot of an OS-managed preview is not an export reference. Cache keys include purpose, view profile and display-configuration digest.

### 7. Deterministic reference-fit baseline

P1 reference.fit requires no learned checkpoint. It proposes a bounded starting match for a selected source/reference frame pair while preserving the supplied base recipe. It does not certify semantic equivalence or perfectly separate visual attributes.

#### 7.1 Facets, base state and strength

ReferenceFitOptionsV1 contains allowed_facets (a nonempty unique array of the enum values below) and strength (finite in [0,1], default 1). Default facets are all six supported global facets. The supplied base recipe and selected source time are mandatory. Resolve its global keyframes at the selected sample PTS before fitting. Never reset a nonidentity base to identity.

| Facet ID / UI label | Parameters eligible for fitting | Baseline status |
|---|---|---|
| palette / Colour palette | balance.warmth, balance.tint | Supported global approximation |
| exposure / Exposure | exposure.ev | Supported; user can omit it to retain this parameter |
| contrast / Contrast | contrast.amount | Supported |
| shadow_depth / Shadow depth | curve.y[1] | Supported curve approximation |
| highlight_softness / Highlight softness | curve.y[3] | Supported curve approximation |
| saturation / Saturation | saturation.amount | Supported |
| skin_treatment / Skin treatment | No eligible global parameter | E_OUT_OF_SCOPE until a separately validated paired-mask local-fit adapter exists |

Facet selection freezes all unmapped parameter values exactly. It does not guarantee that those perceptual properties remain visually identical: colour balance can affect luminance and contrast can affect perceived saturation. The UI must state this coupling. Curve endpoints y[0], y[2], y[4], split-tone vectors and any global LUT remain frozen.

The baseline global fitter rejects a base containing local layers or appearance locks with E_OUT_OF_SCOPE; it must not ignore those dependencies. The P3 user can still make reviewed local corrections/locks manually or through bounded proposals. Automatic skin-reference matching is not silently claimed by that feature. A static global LUT is permitted only when its verified artifact is supplied and included in candidate rendering.

#### 7.2 Statistics and objective

1. Decode source and reference with their recorded profiles.
2. Build 64 by 64 linear-light box-area analysis images without cropping. Exclude alpha below 0.99 and require at least 1024 remaining samples in each.
3. Render each candidate through the frozen base's global pipeline with only eligible controls replaced.
4. Compute linear-luminance quantiles at 0.05, 0.25, 0.5, 0.75, 0.95. Sort n values; use index q*(n-1) and linearly interpolate adjacent order statistics.
5. Compute mean chromaticity mu: average C/max(sum(C),1e-8) over pixels. Separately compute mean chroma d=mean(sqrt(sum((C-Y)**2)/3)).

Statistics use the candidate's final clamped image. Let f be the pre-clamp fraction of pixels with an out-of-range channel. For selected scalar controls theta with base theta0 and widths w below:

~~~
R = sum_over_selected_controls(((theta-theta0)/w)**2)
J = mean_over_5_quantiles(
        (log2(max(q_candidate,1e-4)) - log2(max(q_reference,1e-4)))**2)
    + 10*sum((mu_candidate-mu_reference)**2)
    + 4*(d_candidate-d_reference)**2
    + 0.05*R + 20*f
~~~

Use different variable names for mu (three-component chromaticity) and d (scalar chroma). The base's objective is measured, not assumed zero.

#### 7.3 Bounded search

Visit eligible controls in this fixed order: exposure.ev, balance.warmth, balance.tint, contrast.amount, curve.y[1], curve.y[3], saturation.amount. Start from the evaluated base OpsV1.

| Control | Search interval around base | Regularizer width w |
|---|---|---|
| exposure.ev | Base +/-1, intersect [-4,4] | 1 |
| warmth / tint | Each base +/-0.5, intersect [-1,1] | 0.5 |
| contrast.amount | Base +/-0.25, intersect [0.5,1.5] | 0.25 |
| curve.y[1] | Base +/-0.1, intersect [y[0],y[2]] | 0.1 |
| curve.y[3] | Base +/-0.1, intersect [y[2],y[4]] | 0.1 |
| saturation.amount | Base +/-0.5, intersect [0,2] | 0.5 |

Optional fit_bounds may narrow these intervals but must contain the base value. Invalid/empty intervals fail E_CONFLICT; widening the baseline bounds is prohibited. A zero-width interval is frozen.

Run three passes. For each selected scalar, evaluate 5, then 9, then 17 evenly spaced points spanning its fixed feasible interval in the corresponding pass. Include the current and base values, deduplicate exact numeric duplicates and sort ascending. Keep other current values fixed. Select minimum J; ties within 1e-12 prefer the value nearest the base, then the smaller numeric value. At most 260 candidate evaluations are required for all seven scalars, including the initial base. Cached identical candidates may avoid repeated rendering.

After fitting, apply strength by parameter interpolation theta_final=theta0+strength*(theta_fit-theta0) to eligible controls only. This is interpolation of grading parameters, including exposure in stops; it is not an additional renderer blend. Interpolated monotone curves remain valid because frozen neighbours and feasible bounds are retained. Re-evaluate the final objective. If improvement over the base is below 1e-6, return an exact no-op/base result.

#### 7.4 Output and scope

Return the complete candidate OpsV1, exact changed parameter paths, options/bounds, base/source/reference digests, fitted/final/base objectives and clipping diagnostics. When a curve ordinate changes, the wire edit replaces the complete /global_ops/3/params/y array under 08; unselected ordinates remain identical and selected index names are provenance only. The coordinator applies those edits through the source-range compiler in 06, preserving unaffected source samples; it must not overwrite global_ops and thereby discard existing keyframes. The worker never updates the database.

The UI describes the result as a statistical starting match. A reference dominated by sky may be inappropriate for an interior. Video reuses a creative recipe with explicit shot-specific compensation under 06, rather than fitting an unrelated grade independently on every frame.

#### 7.5 Match Look fitter

The optional top-level `fit_version` value `deterministic_reference_fit_v2` selects the Match Look objective on `reference.fit`. Omitting the field selects the B2 baseline in sections 7.1–7.4. Unknown versions fail `E_VERSION`. The new fitter uses the same source and reference identity checks, global renderer, analysis grid, search order for existing controls, and strength interpolation. Local layers and appearance locks remain outside this objective.

Match Look adds the selectable `shadow_colour` facet. It can change the three `split_tone.shadow_rgb` components, visited in RGB order after the existing controls. Each interval is base ±0.08 intersected with [-0.1, 0.1], with regularizer width 0.08. An edit replaces the complete shadow vector and reports changed component paths separately. `highlight_rgb` remains frozen. This is a tonal-range colour operation within the existing engine, so recipe and renderer versions stay unchanged.

Choose analysis samples from the rendered base and decoded reference independently. After the baseline opacity check, retain samples where linear luminance is at least 0.01 and no channel reaches 0.995. Shadow-colour samples also need linear luminance at most 0.25. Base sample membership stays fixed during the search. Require 1024 usable samples on each side for any fit, and 128 shadow samples on each side to activate `shadow_colour`. Hold any unsupported facet at the base value. This avoids drawing a colour target from near-black or clipped pixels, and does not attempt to infer whether scene elements in the two inputs correspond.

Tone statistics are log2 luminance quantiles at [0.10, 0.25, 0.50, 0.75, 0.90], with floor 1e-4 and the interpolation in section 7.2. Exposure compares absolute medians. Contrast compares all four nonmedian quantiles relative to the median. Shadow depth and highlight softness compare the two quantiles below and above the median respectively. Each selected tone facet adds its mean loss. The loss for an absolute residual d in stops is d² up to 0.5 and d − 0.25 above 0.5. Relative tone and normalized colour measurements therefore do not use a target mean brightness to stand in for the creative treatment.

For valid samples, compute each pixel's chromaticity as RGB/max(sum(RGB),1e-8). A selected palette adds 20 times the squared Euclidean difference between componentwise median chromaticities. Saturation adds 12 times the squared difference between the median per-pixel Euclidean distances from neutral (1/3, 1/3, 1/3). Shadow colour adds 40 times the squared Euclidean difference between componentwise median chromaticities on the shadow subsets. Add 0.01 times R from section 7.2 plus 20 times the source's pre-clamp clipped fraction. Discard settings that increase the source's estimated clipped fraction by more than 0.005 over the base. Assess strength interpolation against the same constraint and keep the exact base if the final improvement is below 1e-6. These are analysis proxy statistics. Full-resolution clipping and perceptual acceptance are separate checks.

The result includes `fit_version`, `fit_status` and sorted `fit_limited_facets` in addition to the existing output. A successful change uses `matched`. An exact base uses `kept_base_zero_strength`, `kept_base_weak_evidence` when all requested facets lack usable samples, or `kept_base_no_improvement` when the final candidate cannot improve on the base within the constraints. If some facets lack support, the fitter can report `matched` for the supported changes and list the skipped facets. Record the version with candidate provenance. Objectives are comparable within a version; footage and customer acceptance determine comparative quality across versions.

#### 7.6 Paired region sampling

A Match Look v2 request can supply `paired_regions`, with exactly two entries named `source` and `reference`. Each has an `image_sha256` that matches its selected staged derivative and `bounds_ppm` containing four ordered edges `[left, top, right, bottom]`. Edges are integer millionths from 0 through 1,000,000 in the derivative's oriented raster, measured from its top-left. The right edge must exceed the left edge, and the bottom edge must exceed the top edge. Validate both image identities, both selections, and their exact frame and job scope using the fit request's existing bindings. Return `paired_regions_sha256` as the canonical digest of those selections for caller verification and retention with the fitted version.

Apply the two selections independently before area resampling. For an axis of length n, the inclusive first pixel is `ceil(lower * n / 1,000,000)` and the exclusive end is `floor(upper * n / 1,000,000)`, evaluated with integer arithmetic. This admits only derivative pixels wholly inside the selected rectangle. If either crop has an edge shorter than 16 pixels or fewer than 256 derivative pixels with alpha at least 0.99, it contributes no analysis samples. Retain the same usable sample thresholds and weak-evidence return described above. A missing or invalid member fails the request. A geometrically valid region with too little support leaves the base intact.

The fitter returns operations evaluated against its supplied analysis input. Applying a result as a local layer requires native rendering of the frozen input at that layer position, an identity fitter base for that derivative, an explicit reviewed mask, and normal appearance-lock restoration and export checks. The selected rectangles narrow statistical sampling and do not author a mask, alter timeline state, or authorize a project-wide grade.

#### 7.7 Scene-aware fitter

The `fit_version` value `deterministic_reference_fit_v3` is the default of the main Match to Reference. It keeps the identity checks, analysis grid, controls, usable-sample thresholds, weak-evidence return and strength interpolation of section 7.5. It replaces the assumption that the reference should be copied measurement by measurement.

1. Search the section 7.5 objective over every v3 control with the default bounds, ignoring facet selection. Call the result the compared candidate.
2. Measure the rendered base and the reference in CIELAB (D65): lightness quantiles, colour by lightness quarter, near-neutral colour, chroma, spread and clipping, 44 values in all. A stored linear table maps them to a likely look, with each control expressed as a share of its radius and clamped to [-1, 1]. `tools/evaluation/match_scenes.py train` writes the table as the closed-form answer of one ridge regression.
3. Hold weak estimates back. With s the importance-weighted length of an estimate, multiply it by s³/(s³ + d³), where d is 0.33 for the reference and 0.7 for the photo. The look to apply is the reference's estimate minus the photo's own.
4. Trust the comparison by t = 1/(1 + (c/(3(1 + g)))⁴). Here c is the mean quantile distance between the compared candidate and the reference along 13 CIELAB directions, and g, from 0 to 1, says how well light and dark fall in the same places in both pictures.
5. Move each selected control by t times the compared move plus 1 - t times the estimated look, within the control's radius and the request's bounds. Unselected facets keep the base value exactly.
6. Scale the whole move down, by eight halvings, until at most 2% more of the photo than in the base goes above 1.15 in any channel, and at most 2% more goes below -0.03, both before the final clamp. This replaces the clipping rule of section 7.5 for v3.

The result adds `fit_same_scene` (t) and `fit_reference_look` (the largest component of the reference's held-back estimate). The objective fields still report the section 7.5 distance for comparison, but do not decide whether a v3 result is kept. A v3 request must not contain `paired_regions`: chosen regions already say what corresponds and use v2. When t is low, the caller must say that the pictures show different scenes and that warmth may come from the light.

#### 7.8 Copied mood

The `MoodLUT` fit serves an explicit request, Copy the Mood, to give a photo the light and colours of a reference that shows something else. It runs natively, without `reference.fit`, and returns a 33³ `.cube` with encoded-sRGB input and output. It MUST NOT be chosen automatically, because it copies warmth that section 7.7 holds back.

1. Render the photo without any table, reduce both pictures to 256 pixels on the long edge, and keep opaque pixels. Return nothing if either has fewer than 256. Convert to Oklab, with L for lightness and (a, b) for colour.
2. Tone: at 41 lightness levels, interpolate 0.35 times the difference of the two lightness quantiles (49 of them, 2% to 98%), each limited to ±0.10. Smooth it, limit the slope of the curve to [0.5, 1.7], keep it rising and keep black and white in place.
3. Colour: at each level, take the weighted mean colour and the mean distance from it, with a Gaussian weight of width 0.08 in lightness. Blend both with the picture's overall median by 0.03 parts. Read the reference at the moved lightness.
4. The offset at a level is the reference's mean minus 0.25 times the photo's, times d²/(d² + 0.03²), where d is the distance between the means. Its length is limited to 0.09 by a tanh, and it fades out toward black and white. The gain is the ratio of the two distances, each plus 0.02, within [0.65, 1.25].
5. For each table colour, apply the gain around the photo's mean and add the offset divided by 1 + (r/0.12)², where r is the colour's distance from that mean. Hold back 70% of both for skin: hues near 53° with a width of 17°, and a chroma from about 0.03 to 0.17.
6. Bring a colour outside sRGB back by lowering (a, b) only.

A photo used as its own reference MUST change by no more than rounding. The recipe's other adjustments stay, and any earlier table is replaced, which the caller must say before saving.

### 8. Exporting an ordinary .cube LUT

A LUT export samples the complete static global transform, including decode and encode, over a selected encoded input profile and the recipe's output profile. The export manifest MUST state both profile IDs and engine version. The file alone cannot reliably communicate those assumptions.

Export is ineligible if local layers, appearance locks or nonempty global keyframes exist. The user may explicitly choose a separately labelled global-only export; it MUST create a distinct export job and MUST NOT be described as the complete grade.

Generate grids of 17, then 33, then 65 as needed. Compare interpolated output with the direct renderer on 10,000 deterministic Halton points: coordinates are radical inverses of integers 1 through 10,000 in bases 2, 3 and 5. A point with integer n has radical inverse obtained by reversing its base-b digits across the radix point. Also test all cube corners and neutral samples j/1023 for j=0..1023.

A complete-grade LUT passes when maximum absolute encoded-channel error is <=0.005 and the 99th percentile absolute channel error is <=0.0015. Percentiles use the same order-statistic rule as section 7. Export the smallest passing size. If size 65 fails, fail with an actionable E_OUT_OF_SCOPE detail and offer rendered media. These are approximation gates, not claims of perceptual indistinguishability.

Write decimal vertices with nine significant digits, LF newlines and red-fastest ordering. Reparse the written file and rerun validation before atomic publication. Include .cube and its JSON manifest in the export bundle.

### 9. Numerical and deterministic requirements

Parameters, masks, LUTs and frame buffers MUST be finite. The supported working RGB magnitude is abs(channel)<=1e6 after every operation, LUT, local composite and lock stage. Exceeding this numerical resource domain aborts the frame with E_RESOURCE_LIMIT and subcode NUMERICAL_RANGE_EXCEEDED; it does not clamp or silently alter the grade. This explicit bound prevents extreme stacked gains/contrasts from overflowing float32. Reference fitting discards out-of-domain candidates and returns a no-op with diagnostics if no improvement is eligible. JSON rejects NaN/infinity. Corrupt artifact hashes fail E_IO. An unexpected internal nonfinite result fails E_INTERNAL and leaves no completed output file.

The CPU reference computes intermediate arithmetic in float64 and emits float32. The Metal backend uses float32. Fast-math transformations that violate the conformance bounds are forbidden. The identity bypass is exact for finite normalized working samples before encoding; profile round trips use the stated tolerance because transfer thresholds are rounded constants.

tg-color-1 has no random operation. It MUST NOT call a random-number generator. Reference fitting, tie-breaking and sample selection are deterministic. Future stochastic operations require an explicit algorithm/seed contract and a new engine version.

| Gate | Required bound |
|---|---|
| CPU analytic fixtures, normalized encoded RGB | Maximum absolute error 2e-6 |
| CPU vs Metal conformance frames | Maximum absolute channel error 2e-5 and no invalid samples |
| Alpha round trip through core | Exact float32 equality |
| Different frame request orders | Same backend output bytes for the same request/cache key |
| Lossy codec exports | Separate media gates; never compared bit-for-bit with float buffers |

### 10. Required fixtures

Unless stated otherwise, these are working-linear RGB values immediately before output encoding, opaque alpha, no LUT and no local layers.

| Fixture | Input / operation | Required result |
|---|---|---|
| C01 identity | (0.125,0.125,0.125), all defaults | Same linear RGB |
| C02 exposure | C01, ev=1 | (0.25,0.25,0.25) |
| C03 sRGB encode | Linear 0.25 | 0.5370987304831942 per channel |
| C04 Rec.709 display encode | Linear 0.25 | 0.5612310241546865 per channel |
| C05 monochrome | (0.2,0.1,0.05), saturation=0 | (0.11765,0.11765,0.11765) |
| C06 contrast pivot | Neutral 0.18, amount=0.5 | Neutral 0.18 |
| C07 low contrast | Neutral 0.045, amount=0.5 | Neutral 0.09 |
| C08 black lift | Black, curve y=(0.1,0.25,0.5,0.75,1), sRGB output | Encoded (0.1,0.1,0.1) |
| C09 local blend | Current neutral 0.2, local ev=1, mask=0.25, opacity=0.8 | Neutral 0.24 |
| C10 hard appearance lock | Current 0.4, baseline 0.1, mask=1 | Neutral 0.1 |
| C11 invalid curve | y=(0,0.5,0.4,0.75,1) | E_SCHEMA, no frame |
| C12 invalid sample | One input NaN | E_UNSUPPORTED_MEDIA, no completed artifact |
| C13 identity reference | Same opaque source/reference gradient, identity base | Identity OpsV1 and zero improvement |
| C14 cube edges | Identity LUT, eight corners and exact grid vertices | Input equals output within CPU gate |
| C15 ordering | Render frames 9,0,8,1 then 0,1,8,9 | Matching frame outputs byte-identical on one backend |
| C16 signed local identity | Source (0.2,0.1,0.05), global saturation=2, then identity local layer | Pre-clamp RGB remains (0.28235,0.08235,-0.01765) |
| C17 negative curve identity | Linear -0.01 through sRGB encode, identity curve and decode | Encoded intermediate -0.1292; decoded -0.01 |
| C18 facet invariance | Nonidentity base, allowed_facets=[palette] | Only warmth/tint may change; all other parameters remain exact |
| C19 reference strength | Any valid base/reference, strength=0 | Exact base/no-op; no grade reset |
| C20 unsupported facet | Baseline fitter receives skin_treatment | E_OUT_OF_SCOPE; no global skin guess |
| C21 numerical resource domain | Any stage produces abs(channel)>1e6 | E_RESOURCE_LIMIT / NUMERICAL_RANGE_EXCEEDED; no hidden clamp |

The central fixture manifest in 19_REFERENCE_FIXTURES.md owns executable input locations and test IDs; the numerical expectations here are authoritative.

### 11. Evidence and interpretation

OpenColorIO describes explicit transforms and processor-based colour management; using it later requires a pinned configuration and validation rather than assuming that a library name guarantees correct transforms [S20](https://opencolorio.org/). LUT-based image processing and language-conditioned LUT research support the separation of expensive look selection from inexpensive rendering [S19](https://arxiv.org/abs/2009.14468), [S16](https://arxiv.org/abs/2508.00548). The equations, bounds, reference-fit objective and gates in this document are ThemeGrade design decisions, not claims copied from those systems.

---

# Document 06

## ThemeGrade — Video Timing, Shot Consistency, Masks and Appearance Locks

Version: 1.0.0-spec. Normative for P2–P5; timing structures begin in P0.

The development app can compile reviewed lighting corrections into existing operations. [Adaptive lighting](../docs/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes) explains which shot, mask and grade combinations can be represented. A pin retains that frame’s saved appearance, including any pre-existing lighting changes. Stabilising a subject against one anchor is a separate, explicit operation.

### 1. Required invariants

A source asset, a decoded presentation frame, a timeline occurrence and a grade version are different identities. A repeated source clip MUST be allowed to carry different grades in different timeline occurrences. Tracking follows source presentation time, not frame-request order or the position of a host playhead.

All analysis completes into immutable artifacts before those artifacts are used by a final render. A render callback MUST NOT advance an optical-flow tracker, call a VLM, revise a mask, access the canonical database for mutations, or depend on the frame rendered immediately before it.

A still uses one logical source sample at time {ticks:"0",timescale:1}, covering [0,1). This convention is for contract reuse and does not imply a one-second still export.

### 2. Exact time and frame selection

#### 2.1 Wire representation

Time is {ticks:"<signed int64 decimal>",timescale:<positive int32>}. Timescales MUST be <=2147483647. Ticks MUST be within the signed 64-bit range. Decimal strings prohibit a leading plus, leading zeroes except "0", exponent notation and "-0". Time ranges contain start and end and are half-open [start,end), with end greater than start.

Durable frame rates contain numerator and denominator, both positive integers, stored in lowest terms. A nominal frame rate does not replace the actual presentation timestamps of variable-frame-rate media. Frame counts, sizes and sample indices are integers; no durable timestamp uses float seconds.

Each source video has a FrameIndex artifact containing, for every displayed video sample:

~~~
sample_index: zero-based increasing integer
pts: Time
duration: positive Time
decode_sample_reference: decoder-owned stable reference
is_sync_sample: boolean
~~~

Presentation order MUST have strictly increasing PTS. In the supported continuous-stream profile, adjacent presentation intervals must abut exactly; overlaps are invalid and discontinuities require an explicit gap representation or rejection. Duplicate or nonmonotone displayed timestamps require a validated normalization adapter or fail E_UNSUPPORTED_MEDIA. Decode order may differ from presentation order because of codec reordering. The final sample's end MUST be known from validated container/sample duration information; guessing it from average FPS is forbidden.

#### 2.2 Arithmetic and canonicalization

Compare a/b and c/d using checked cross multiplication, never converted float seconds. Reduce fractions by their greatest common divisor before serialization when the resulting time remains representable. Internal arithmetic MUST use checked wide integers; any result that cannot be represented in the durable form fails E_RESOURCE_LIMIT with a time-overflow detail.

A presentation request at source time t selects the unique sample whose [pts,pts+duration) contains t. Exact sample boundaries select the later sample. After selection, evaluate colour keyframes and masks at that selected sample's PTS, not at an arbitrary time between samples. Thus a held source frame retains one source-time grade. A genuine media gap has no sample and is not filled by silently duplicating a previous frame. The requesting timeline must explicitly represent a gap or the render fails E_UNSUPPORTED_MEDIA.

#### 2.3 Timeline mapping

A TimeMap contains ordered, nonoverlapping timeline segments. Each segment records timeline_range, source_start, rate_numerator and rate_denominator. Within a segment:

~~~
source_time = source_start
            + (timeline_time - timeline_range.start)
              * rate_numerator / rate_denominator
~~~

The baseline native player/exporter accepts rate=1. The contract also represents a positive constant rate in [1/4,4] or a zero-rate freeze, but these modes require their explicit capability flags and tests before exposure in the UI. Reverse, variable-speed curves and optical-flow frame synthesis are not v1.0 capabilities.

A zero-rate segment repeatedly selects the same source sample and the same source mask. A positive rate uses the containing-source-sample rule; frame blending and invented intermediate motion are forbidden unless a future named resampling mode is selected. Audio time-stretch is a separate unsupported baseline capability: a native retimed video export with audio is rejected unless the audio has been supplied already conformed.

FCPXML v1.0 supports only the tested 1x subset in 11_EDITOR_INTEGRATIONS.md. Unsupported retimes use a clearly declared pre-rendered handoff, not an approximate timestamp conversion.

### 3. Shot segmentation and representative frames

#### 3.1 Baseline cut detector

P2 uses a reproducible inexpensive detector; a learned detector is optional.

1. For every presentation frame, form a 160 by 90 linear-light box-area proxy, preserving the full image with letterboxing only in the analysis raster. Exclude letterbox pixels from statistics.
2. Encode valid pixels as sRGB and build an 8 by 8 by 8 RGB histogram. Assign each channel to min(floor(8*value),7). Normalize by included pixel count.
3. Compute distance D(t)=0.5*sum(abs(H(t)-H(t-1))).
4. Mark a candidate cut at the later frame's PTS when D(t)>=0.50.
5. For a one-frame flash candidate, if both adjacent distances are >=0.50 but distance between H(t-1) and H(t+1) is <0.10, record a flash event and suppress those two automatic cuts.
6. Otherwise retain the cut. Do not smooth across it. The start of the asset and the final sample end bound the complete shot partition.

The app MUST allow manual cut insertion, deletion and merge. Dissolves, wipes, extreme camera moves and strobe footage can confuse histogram detection. Detector output is a proposal with reviewable boundaries, not an asserted ground truth. A detector version or user edit creates a new ShotMap artifact and invalidates dependent analysis.

Representative source samples are selected at indices floor(q*(n-1)) for q in {0,0.25,0.5,0.75,1} within each shot, with duplicates removed. A global analysis budget of 96 frames per asset is allocated by first taking one midpoint per shot; if shots exceed 96, process them in separate batches rather than dropping shots. Additional samples are added round-robin in the listed q order. Requested user regions and correction anchors are always included in their own analysis job.

#### 3.2 Scene groups and matching

A scene group is an explicitly approved set of shots intended to share a look. The application MAY suggest groups but MUST preserve the distinction between a suggestion and an approved group. Separate day/night scenes are not automatically equalized.

All shots initially share the selected theme's creative recipe with no frame-dependent changes. When the user enables group exposure matching, select one approved reference shot and one approved representative frame per member. Compute median linear luminance from opaque samples after the source interpretation and before the creative grade:

~~~
delta_ev = clamp(log2(max(Y_reference,1e-4)
                     / max(Y_member,1e-4)), -0.75, 0.75)
delta_ev = round_half_away_from_zero(delta_ev * 24) / 24
~~~

Add delta_ev to the base exposure value and verify the final value remains within [-4,4]. If the bound would be exceeded, return a proposal warning and do not silently change the requested creative base. The resulting complete OpsV1 is stored per shot; the matching metadata records its derivation outside the pixel recipe.

A reference with median below 1e-4, more than 20% source-range clipping, or fewer than 1024 valid analysis samples is ineligible for automatic matching. This strategy compensates gross shot brightness; it does not infer lighting intent or promise camera matching. White balance and creative colour remain stable unless the user accepts a separate proposal.

Per-shot looks are persisted inside the occurrence's RecipeV1, not in an unrecorded renderer side table. Compile the complete shot partition into global_keyframes: one complete OpsV1 anchor at each covered shot's first source PTS, with outgoing interpolation hold. A shot-scoped edit changes only that shot's anchors. At its end, if another covered source sample follows, insert/retain a full baseline OpsV1 anchor to restore the next shot. At an occurrence-range boundary, add a baseline restoration anchor when handles or other covered ranges continue beyond the edited scope. Before the first anchor, global_ops remains the baseline; after the final anchor, the last full value holds.

If a scoped edit intersects an existing linear keyframe interval, preserve the pre-edit function on all unaffected source samples. Insert an anchor at the last sample before the new discontinuity, with the old function evaluated at that PTS and outgoing hold, then insert the changed anchor at the scope start. Restore the old function at the first sample outside the scope and retain subsequent original anchors. This construction is exact on the selected source-sample grid and avoids altering earlier samples by interpolating toward a changed endpoint. The compiler compares evaluated control states at every unaffected covered source sample before committing; identical states plus unchanged dependencies establish that outside-scope pixels remain unchanged without rerendering an entire long clip. Cuts always terminate interpolation. No additional shot-to-grade binding is required in ExportSnapshotV1.

Within a shot, automatic per-frame regrading is disabled in v1.0. User-approved parameter keyframes are permitted. A future exposure-adaptation algorithm must be separately versioned, precomputed and tested against deliberate lighting changes. [Match Look Stage 7](../docs/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes) proposes separate exposure and white-balance controls with reviewed anchors and exclusions.

### 4. Masks and coordinate systems

#### 4.1 Geometry

All stored masks use orientation-normalized source coordinates:

- Origin is the top-left.
- x and y increase rightward and downward.
- Source extent is [0,1] by [0,1].
- Source pixel (i,j) is sampled at ((i+0.5)/W,(j+0.5)/H).
- Rotation/mirroring metadata is resolved before these coordinates are defined.
- A mask never uses the dimensions of a letterboxed player window.

The project stores the exact affine transform from displayed preview to normalized source coordinates. Clicks outside the displayed source extent are rejected. Cropping or resizing in a host requires a declared transform. An unknown host transform fails closed for local edits rather than applying an offset mask.

Masks are scalar coverage, not alpha replacement or semantic truth. Zero means no local effect; one means full local effect. The source image's alpha remains unchanged.

#### 4.2 Mask artifact

A MaskBundle manifest contains schema_version, source_asset_id, source_media_digest, source timing digest, orientation transform digest, track ID, revision ID, mask dimensions, creation method/version, review state and an ordered list of sample entries. For video, the source timing digest is the exact FrameIndex.

Each entry records sample_index, exact PTS, mask_blob_sha256, confidence_blob_sha256, frame_confidence, visibility_state and anchor provenance. Mask planes are tightly packed little-endian uint16, row-major, top-left. Coverage = integer/65535. Confidence planes use the same layout. A plane digest identifies its exact bytes. The bundle digest identifies canonical manifest bytes, which transitively bind every plane.

The exact manifest keys are schema_version, source_asset_id, source_media_digest, frame_index_digest, orientation_transform_digest, mask_track_id, revision_id, width, height, creation_method, creation_version, feather_radius_px, worker_build_digest, adapter_config_digest, model_weights_digest, review_state and samples. All are required; model_weights_digest is null for the non-model path. Creation method is manual, farneback_v1 or sam2_adapter; creation_version is a nonempty string of at most 128 characters. Digest fields are lowercase SHA-256. IDs are UUIDv7. Review states are defined in section 8.

Each samples entry has exactly sample_index, pts, mask_blob_sha256, confidence_blob_sha256, frame_confidence, visibility_state and anchor_provenance. Frame confidence is finite in [0,1]. Visibility is visible, invisible or unknown. Anchor provenance has kind (manual_anchor, propagated or explicit_invisible), anchor_sample_indices (an ascending array of nonnegative integers), direction (none, forward or backward) and review_event_id (UUIDv7 or null). A manual anchor lists its own index and direction none; a propagated frame lists its contributing approved anchor index; an invisible entry lists the user-approved interval anchors and direction none.

review_event_id references a native ProjectEvent with event_type MaskRevisionReviewed, not a preference FeedbackEvent. Its payload records the reviewed prior revision digest, resulting approved manifest digest, exact source interval, user and time provenance. Mask review alone never updates theme preferences. Approval creates a new immutable manifest/revision with the approved state and review-event reference while reusing unchanged plane blobs. The coordinator atomically binds any newly approved grade to the approved mask digest. It never edits an existing manifest in place.

The mask raster's longest dimension is at most 512 in baseline tracking, with the other dimension chosen to preserve source aspect ratio and rounded to the nearest positive integer. A higher-resolution user correction may opt into a separate bundle up to source resolution if the declared disk budget permits it. Dimensions cannot change within a bundle.

A renderer samples masks bilinearly. For normalized coordinate x, texel coordinate is x*mask_width-0.5, and similarly for y. Clamp texel indices to the edge for coordinates inside [0,1]; coordinates outside that interval return zero. There is no temporal interpolation between mask frames: select the mask for the selected source sample. Every requested source sample MUST have an entry, including explicitly invisible entries with zero coverage.

#### Static still regions

A native still mask binds sample index zero to the still occurrence's saved mapping start. For this one-sample timing contract, the existing `frame_index_digest` key in the mask and review records contains the immutable still clip-mapping artefact digest. The still source record keeps its normal media kind and has no video frame index. Native still masks are manual, cover the complete still occurrence, and use the same review, coverage and appearance-lock ancestry validation as video.

A still region match renders the current grade into working linear for analysis, samples the two chosen oriented rectangles, and proposes one local layer of bounded controls on the reviewed source mask. A video region match samples the selected frame inside an approved source mask and derives one saved local grade for that mask's reviewed interval. Candidate scope and materialisation authenticate the reviewed mask and base grade. The current grade changes on Apply. PNG/JPEG or ProRes export freezes the exact reviewed masks, baseline recipes and LUT dependencies used by the saved grade.

#### 4.3 Feathering and opacity

Opacity belongs to the local layer and is a finite scalar in [0,1]. Feathering belongs to the immutable mask revision, so preview and export cannot disagree about an unsaved UI radius.

The baseline mask editor supports Gaussian feathering with a declared radius r in mask pixels, r in [0,32]. At r=0, do nothing. Otherwise sigma=r/3, kernel radius=ceil(r), and kernel weights are exp(-k*k/(2*sigma*sigma)), normalized to sum to one. Apply separable convolution with zero outside the mask plane, then clamp to [0,1] and quantize using floor(value*65535+0.5). Store the final plane. Do not reapply feathering every time a propagated mask is rendered.

### 5. Tracking baseline and optional model adapters

#### 5.1 Required non-model path

P3 MUST work with a manually selected brush/polygon mask and a classical tracking adapter. Model weights are not a launch dependency. The implementation uses Farneback dense optical flow with all parameters pinned:

~~~
pyr_scale = 0.5
levels = 3
winsize = 21
iterations = 3
poly_n = 5
poly_sigma = 1.2
flags = 0
~~~

The routine is ThemeGrade's own numpy version, so every build can track masks. The developer tests compare it with OpenCV 4.10.0.84 [S50]. The worker MUST record the implementation, its source digest and the numpy version. Bit equality across versions is not assumed; the accepted output is the saved mask artifact.

Flow images use the mask raster dimensions. Derive uint8 grayscale as floor(255*encode_srgb(clamp(Y,0,1))+0.5), with Y from working-linear RGB. Compute forward flow F from previous to current and backward flow B from current to previous.

At a current pixel x, let p=x+B(x). Compute the reliability of this frame pair as follows.

~~~
e_flow = length(B(x) + bilinear(F,p))
e_photo = abs(gray_current(x)-bilinear(gray_previous,p)) / 255
q = exp(-(e_flow/1.5)**2) * exp(-(e_photo/0.08)**2)
~~~

Out-of-bounds correspondences have q=0. q is a heuristic reliability score, not a calibrated probability. Do not multiply the mask or the intended grading opacity by q: that would introduce unrequested fading/flicker.

Tracker creation version `tg-farneback-2` uses back and forth error compensation and correction to limit resampling blur during propagation. Sample the previous coverage with B, then sample the provisional result back into the previous frame with F. Add half the round-trip difference to the previous coverage where the forward correspondence is in bounds. Sample the corrected coverage with B and clamp it to the minimum and maximum of the four original donor texels. Use the original coverage for integer backward correspondences and zero coverage for out-of-bounds correspondences. Creation version `tg-farneback-1` sampled the previous raw coverage once at each frame. Both versions retain their saved coverage planes and adapter provenance for replay. [Kim et al., Advections with Significantly Reduced Dissipation and Diffusion](https://pubmed.ncbi.nlm.nih.gov/17093342/)

Use the median q over propagated coverage >=0.5 as frame_confidence. If no such pixels remain, set frame_confidence=0 and mark visibility unknown. Mark needs_review when confidence<0.80, covered area changes by more than a factor of two in one frame, or centroid moves more than 0.15 of the image diagonal in one frame. Mark a periodic review checkpoint every 150 propagated frames from the latest approved anchor. These thresholds are product defaults to evaluate, not claimed accuracy guarantees.

#### 5.2 Occlusion, exits and corrections

The baseline flow tracker cannot reliably reidentify a subject through a long occlusion. When tracking is uncertain, the job MUST preserve the last reliable result and return review intervals. It MUST NOT claim “object absent” solely because confidence dropped.

A user can mark an interval invisible, providing zero masks with explicit provenance, or add a new anchor when the object returns. A corrected anchor creates a new mask revision and repropagates until the next approved anchor or the range boundary. Existing accepted grade versions keep their original mask revisions.

Between two approved anchors, run propagation independently forward from the first and backward from the second. At each intermediate frame choose the direction with greater frame_confidence; ties choose the nearer anchor in source time, then the earlier anchor. A direction change receives needs_review if mask IoU between the two candidates is below 0.85. Store the chosen planes; rendering performs no dynamic selection.

A tracking job covers at most 120 source seconds and 7200 presentation frames. Longer ranges use sequential analysis jobs with approved/cached boundary anchors; this is an analysis scheduling limit, not a media export duration limit. The coordinator owns chaining and state transitions. Resume a saved sequence only with the same worker implementation and frozen project context. A changed implementation or context starts a new sequence from the approved anchor. Earlier saved chunks remain available for review.

#### 5.3 Optional segmentation model

A SAM 2 adapter may propose image/video masks from clicks, boxes or masks [S18]. Natural-language region selection additionally requires grounding or a user click; SAM 2 alone is not a text-to-object interface.

The model registry MUST pin code, weight digest, license, device requirements, pre/postprocessing and supported prompts. Confidence values from different adapters cannot be substituted without a documented conversion. Every adapter must produce the same MaskBundle contract and review state. Model failure falls back to manual anchors; it must not create an empty “successful” track.

### 6. Local-layer contract

Each LocalLayerV1 contains:

~~~
layer_id
mask_track_id
mask_revision_digest
source_range: {start,end}
opacity
ops: complete OpsV1
keyframes: []
~~~

The mask must belong to the same source asset and orientation as the recipe. The renderer evaluates local layers in array order using the formula in 05. A layer is disabled outside source_range without deleting it.

Conflicting conversational requests are resolved as proposed edits to explicit layer IDs. “Make the sky warmer” must not overwrite a face layer just because both layers use a balance operation. Partial region feedback remains region-scoped under 07 and is not automatically learned as a theme preference.

When a mask revision changes, a saved grade is not rewritten. The coordinator creates a new GradeVersion referencing the new digest and schedules before/after review.

### 7. Appearance locks

AppearanceLockV1 contains lock_id, mask_track_id, mask_revision_digest, source_range, baseline_grade_version_id, baseline_recipe_digest and enforcement="restore_baseline". There is no strength slider: partial visual weighting comes only from the mask edge.

The baseline MUST be an immutable ancestor grade for the same clip occurrence, source asset, input interpretation, orientation, time mapping and output profile. Its creative render is evaluated in working-linear RGB before output encoding. Depth is capped at 16 and cycles fail E_SCHEMA. The application SHOULD cache baseline frames using their full dependency digests.

For baseline B, current result C and lock mask M:

~~~
C_locked = (1-M)*C + M*B
~~~

The lock preserves all three colour channels at M=1; it does not claim to preserve only hue, only skin identity or a hypothetical natural appearance. Alpha remains the source alpha.

For multiple locks, masks sharing one baseline digest combine by per-pixel maximum. If masks referencing different baselines both exceed 1e-6 at any active pixel in any covered sample, the recipe fails E_LOCK_CONFLICT and returns the conflicting lock IDs and source ranges. This conflict check is mandatory before final export; it is not resolved by arbitrary array order.

A requested local change inside an appearance lock is a proposal conflict. The app must offer a concrete choice: keep the lock and change other regions, or explicitly revise/remove that lock. It must not silently weaken the lock. A preview may show the conflict, but the coordinator does not mark the revision approved until resolved.

### 8. Quality gates and review states

Mask review states are proposed, needs_review, approved and rejected. Only approved masks may enter a final export. An approved manifest must have a reviewed visible or explicitly invisible state for every active sample; unknown visibility cannot be silently promoted. A user may approve a correct low-confidence visible mask after review, preserving its original confidence diagnostics. A user can approve a review interval after inspecting it, but the saved approval records the actual interval and mask revision. Approval of one frame does not imply approval of the whole video.

Temporal diagnostics run on source-aligned samples:

- Flow-warped mask disagreement, measured only on in-bounds reliable correspondences.
- Coverage area and centroid jumps.
- Colour changes outside active local masks, compared with the same global grade without locals.
- Protected-region deviation against the pinned baseline.
- Clipping fractions from the colour engine.
- Frame-request-order independence.

These diagnostics have different purposes. Raw consecutive RGB difference is not a valid flicker measure when objects move or lighting changes. A visually intentional grade can change brightness; objective metrics do not replace review.

### 9. Required deterministic fixtures

| ID | Input | Expected outcome |
|---|---|---|
| V01 | Samples [0,1/24), [1/24,2/24) | Request 1/24 selects sample 1 |
| V02 | VFR PTS 0,1/30,1/12 with matching durations | Selection uses intervals, not nominal 30 FPS |
| V03 | Timeline starts 10s, source starts 2s, rate=1 | Timeline 10.5s maps exactly to source 2.5s |
| V04 | Zero-rate declared-capability mapping | All timeline requests select the same source sample |
| V05 | Duplicate PTS | E_UNSUPPORTED_MEDIA |
| V06 | Four-pixel source and full-coverage constant mask | All source pixel centres sample mask=1 |
| V07 | Mask one at top-left, zero elsewhere | No vertical flip on preview, export or host adapter |
| V08 | Identity frame pair and fixed mask | Flow-zero fixture preserves coverage and confidence=1 |
| V09 | Injected backward flow of one pixel, matching forward flow | Mask shifts exactly one pixel; e_flow=0 in valid interior |
| V10 | Unknown occlusion | needs_review; no invisible claim or automatic opacity fade |
| V11 | Two lock masks, different baselines, shared positive pixel | E_LOCK_CONFLICT |
| V12 | Same baseline, overlapping lock masks 0.3 and 0.8 | Combined coverage=0.8 |
| V13 | Render sample order 9,0,8,1 | Same saved mask entries and outputs as chronological order |
| V14 | Flash histograms A,B,A satisfying thresholds | Flash event; no automatic cut at either edge |
| V15 | Repeated source occurrence with separate grade IDs | Neither grade changes the other occurrence |
| V16 | Two shots [0,10),[10,20), edit first exposure only | Hold anchors at 0 and 10; second shot remains baseline |
| V17 | Scoped edit starts inside an existing linear interval | Every unaffected source sample retains its prior evaluated OpsV1 |

Fixtures V08/V09 test the propagation mathematics with injected flow fields; they do not assert that an optical-flow implementation estimates exact motion on every real image.

### 10. Evidence

Reference-guided video LUT work supports per-video/per-shot look generation [S16](https://arxiv.org/abs/2508.00548). Semantic video colour transfer already studies regional matching and temporal instability [S17](https://openaccess.thecvf.com/content/CVPR2025W/CVEU/html/Kar_Temporal_Consistent_Semantic_Video_Color_Transfer_from_Multiple_References_CVPRW_2025_paper.html). SAM 2 supplies useful promptable video segmentation primitives [S18](https://ai.meta.com/research/sam2/). The exact confidence thresholds, baseline flow recipe, shot detector and review protocol here are proposed ThemeGrade engineering contracts and require the evaluation in 15_EVALUATION_AND_BENCHMARKS.md.

---

# Document 07

## ThemeGrade — Theme Memory, Retrieval and Preference Learning

Version: 1.0.0-spec. Normative except sections labelled research. Read 02_SCOPE_AND_DECISIONS.md first. This document owns feedback interpretation, retrieval eligibility and preference-model activation. It does not claim that the application or model has already been implemented or evaluated.

### 1. Product behaviour and learning boundaries

A theme is an explicit collection of aesthetic intentions, accepted examples and scoped corrections. It is not a mutable global personality. A project pins one ThemeVersion. Changing the default version of a theme MUST NOT modify an accepted clip or an existing project's pin. Every new grade records the theme version that informed it, even if the user subsequently switches themes.

There are three separate promises:

1. Replay an existing GradeVersion with its original recipe, masks, colour profiles and engine semantics.
2. Adapt approved examples to a new source while preserving their theme's intent.
3. Improve proposal ranking after observing additional explicit preferences.

Only the first is a reproducibility contract. The second and third require perceptual evaluation. An accepted sunset does not determine the correct exposure for a night scene. One reference is an anchor, not evidence that every aesthetic variable has been identified.

All retrieval MUST filter by theme_id before similarity computation, including approximate indexes, caches, model training and comparison generation. A global nearest-neighbour search followed by removing other themes is forbidden because its intermediate results and statistics would violate the isolation contract. Shared pretrained feature extractors MAY be used, but the user's exemplars, preference observations and learned ranker remain theme-scoped.

### 2. Evidence types and commands

RecordFeedback appends an immutable event. The exact kind values are:

| Kind | Meaning | Persistent learning eligibility |
|---|---|---|
| user_utterance | The user's actual instruction, with its explicit scope. | Retain as context; no inferred preference becomes an active rule without a theme-scoped confirmation. |
| candidate_selected | User displayed or chose a candidate to continue editing. | Never approval, never a positive training label by itself. |
| candidate_rejected | User explicitly rejected a candidate. | Negative context only when theme-scoped; not a pairwise ordering without a comparator. |
| pairwise_judgment | User compared two candidates on the same source. | Eligible only under the conditions below. |
| grade_approved | User explicitly accepted a specific immutable grade. | Theme example only when scope is theme; shot/project approval is not theme learning. |
| theme_rule_confirmed | User explicitly confirmed a structured persistent rule. | Eligible for the next version of that theme. |
| feedback_revoked | User revoked an earlier feedback event. | Excludes the target in subsequent theme versions; never rewrites old versions. |

actor is user, planner or system. Only actor=user and explicit=true may supply persistent preference evidence. Saving, exporting, inactivity, continued playback and a model saying “the user probably liked this” do not count as approval.

ApproveGradeVersion is the convenience command which appends grade_approved and updates the occurrence's accepted-grade pointer atomically. Its ordinary default scope is shot. A “Remember for this theme” action explicitly uses scope=theme, creates an approved example in the same transaction; CreateThemeDraft subsequently selects that evidence into a new immutable ThemeVersion. The UI MUST display the chosen scope. A natural-language instruction explicitly saying “for this theme” can request the equivalent operation; ambiguous wording stays at the narrower current scope.

The four scope values are exactly region, shot, project and theme. No synonym such as global is accepted on the wire.

| Scope | Required target fields | Effect |
|---|---|---|
| region | project_id, clip_instance_id, region_id, source_range | Applies to the specified mask/region and range only. |
| shot | project_id, clip_instance_id, shot_id, source_range | Applies to this shot occurrence; another use of the same source remains independent. |
| project | project_id | Applies within this project and pinned theme version. |
| theme | theme_id, theme_version_id | Eligible for an explicitly versioned update to this theme. |

A region-scoped correction is not promoted because it recurs. The application MAY offer a concise promotion suggestion, but MUST preserve the user's original event and record a separate theme_rule_confirmed event if accepted.

### 3. Feedback payload and provenance

FeedbackEvent common fields are defined in 09. Each event includes source references, exact source presentation range, candidate IDs where applicable, the context ID used to create the candidates, and the user's text without an invented explanation.

A valid pairwise payload is:

~~~json
{
  "schema_version": "1.0.0",
  "kind": "pairwise_judgment",
  "left_grade_version_id": "0195ca00-0000-7000-8000-000000000101",
  "right_grade_version_id": "0195ca00-0000-7000-8000-000000000102",
  "choice": "left",
  "reason_text": "The right version makes the skin too yellow.",
  "comparison_domain": "whole_frame",
  "source_range": {
    "start": {"ticks": "0", "timescale": 24},
    "end": {"ticks": "120", "timescale": 24}
  },
  "technical_fingerprint": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "presentation_order_seed": 1729
}
~~~

choice is left, right, tie or neither. A tie means no preference between the shown alternatives; it does not imply either is acceptable. Neither rejects both without creating an arbitrary ranking. Presentation order is randomized reproducibly when generating a comparison, then stored. Training labels are resolved against immutable left/right grade IDs, never screen position after reordering.

An approved example retains original source identity, grade version, representative-frame digests, source descriptor digest, recipe digest, optional masks, feedback event ID, and the full theme-version provenance. Keeping only the finished image would confound scene content with the edit.

Every canonical parameter path has a purpose tag: technical_correction or aesthetic. Default exposure and balance paths are technical_correction; contrast, curve, split_tone and saturation paths are aesthetic. The user may change a purpose explicitly. The technical_fingerprint hashes the input profile, source mapping and sorted canonical path/value pairs tagged technical_correction. It permits training to hold correction constant while comparing creative alternatives. Purpose tags are provenance, not extra rendering operations.

### 4. Structured rules and conflicting instructions

A confirmed rule has rule_id, source_feedback_id, target, preference, applicability, precedence and nullable copied_from. copied_from, when present, contains source theme_id, theme_version_id, rule_id and feedback_event_id and is permitted only for an explicit rules_only DuplicateTheme operation. V1 target is one of palette, contrast, saturation, exposure, skin_appearance, highlight_detail or specific_parameter. preference is a plain-language statement plus optional validated parameter constraint. specific_parameter requires a path from 08's allowlist, an operator of equal, minimum or maximum, and a finite numeric value within 05's domain.

Applicability is an explicit conjunction of source conditions: media_kind still/video; shot_luminance dark/mid/bright; optional source_profile_id; optional user-tag strings. Automatic skin labels are not required in P1. User tags are case-sensitive NFC strings, at most 64 bytes each, maximum 16 per condition set.

Precedence is: appearance lock; current explicit region/shot instruction; current explicit project instruction; confirmed applicable theme rule; approved reference suggestion; model inference. A temporary correction can override a stylistic rule for one shot without modifying the rule. Hard numerical contradictions produce E_CONFLICT with subcode RULE_CONTRADICTION and the conflicting rule IDs. Do not silently average “saturation at most 0.8” and “saturation at least 1.3.”

Rules inferred from a conversation are saved as proposals with inferred=true in the context log. They cannot appear among active confirmed rules until backed by theme_rule_confirmed. There is no automatic “latest message wins” policy for durable theme rules. Replacing a rule requires a new version which references the earlier rule as superseded and preserves both feedback events.

### 5. Deterministic P1 retrieval baseline

P1 does not depend on embeddings, downloaded research weights or a network model. The feature extractor is named tg-source-descriptor-1. Its input is an orientation-normalized representative source frame converted through the declared input profile into linear Rec.709 D65 by 05. Clip components to [0,1] for descriptor computation only; retain the unclipped source for rendering.

Area-average in linear light to a maximum long edge of 256 pixels, preserving aspect ratio; round the shorter dimension to the nearest positive integer, ties upward. Rectangular area integration uses source pixel boxes and float64 accumulation. Encode the resulting RGB with srgb_display_v1 only for HSV/chroma statistics. No borders or letterboxing participate.

Compute:

- Linear luminance Y = 0.2126R + 0.7152G + 0.0722B.
- Y mean, median, p05 and p95, using sorted nearest-rank quantiles: index max(0, ceil(p*N)-1).
- Sixteen-bin normalized Y histogram; bin=min(15,floor(16Y)).
- Encoded channel means R, G, B; mean HSV saturation, with saturation=0 when max RGB=0.
- Twelve-bin hue histogram weighted by encoded chroma=max(R,G,B)-min(R,G,B). If total chroma is zero, all twelve values are zero.
- Fraction of pixels with any pre-clipped linear component below 0 or above 1.
- source_mean_luminance_class: dark if meanY<0.1, bright if meanY>0.55, otherwise mid.

A descriptor stores extractor_version, source_asset_id, representative sample times, profile and proxy hash. For video, use the median of each scalar/histogram coordinate over the selected shot frames and renormalize each nonzero histogram.

Eligible exemplars are members of the exact requested ThemeVersion, explicitly approved for that theme, not revoked by that version, available locally, with matching descriptor version. If none exist, return an empty list and use manual reference selection or the neutral baseline; do not search another theme.

Distance between candidate source x and exemplar e is:

D = 0.35 * L1(Yhist_x,Yhist_e)/2
  + 0.20 * abs(meanY_x-meanY_e)
  + 0.15 * abs((p95-p05)_x-(p95-p05)_e)
  + 0.15 * L1(huehist_x,huehist_e)/2
  + 0.10 * abs(meanSat_x-meanSat_e)
  + 0.05 * abs(clippedFraction_x-clippedFraction_e).

A grayscale hue histogram versus a normalized coloured histogram contributes at most 0.5 before its weight; this is intentional. Sort by ascending D, then approved-example UUID lexical order. Return at most three examples. Example combination uses weights proportional to exp(-D/0.1); weights sum to one. These weights guide initial candidate recipes, not direct pixel averaging and not automatic blending of incompatible masks. An explicit user-selected approved outcome takes first priority; the other examples remain optional comparison suggestions.

This is a deterministic engineering baseline, not a claim that the descriptor captures aesthetic similarity. P3 evaluation must compare it against approved manual retrieval before replacing it.

#### Selected references and adapting a saved outcome

A user may attach a new reference independently of theme approval. Its original asset and selected frame are retained through ReferenceSelectionVersion in 09; no grade_approved, ApprovedExample or training label is created. The context uses the explicit selection even when the theme has no examples. A saved approved outcome remains a same-theme member and can be selected directly. Replay uses its original immutable recipe; adaptation fits or proposes changes against the new source/base.

Both paths expose the ReferenceFitOptionsV1 facet choices defined in 05/08. The deterministic fitter permits balance warmth/tint for palette, exposure ev for exposure, contrast amount for contrast, curve y[1] for shadow depth, curve y[3] for highlight softness, and saturation amount for saturation. Unselected parameters, curve endpoints/midpoint, split tones and the existing LUT stay frozen. Strength interpolates permitted parameters from the resolved base, with zero giving exact base. This preserves parameter choices, not independent perceptual attributes. Automated skin-treatment matching remains E_OUT_OF_SCOPE until a paired-mask adapter is separately validated; a manually reviewed local correction or appearance lock is available through P3.

Reference selection/options are active project intent, so changes create a new immutable selection and increment semantic project_revision. Attaching a manual reference never expands similarity retrieval to another theme. A user can explicitly import media they possess; this adds that selected media only, without importing any foreign theme's hidden examples, rules or feedback. Selecting or fitting a reference does not teach the theme unless the user subsequently supplies eligible explicit theme-scoped evidence.

### 6. Optional P3 contextual preference ranker

The ranker is tg-pref-logistic-1, a small theme-specific float64 linear model. It never fine-tunes the VLM.

Training eligibility is deliberately strict:

1. User-generated, explicit, theme-scoped pairwise judgment included in the candidate ThemeVersion.
2. Both immutable grades belong to the same theme, source hash, clip mapping, source time range, input/output profiles and renderer semantics.
3. Equal technical_fingerprint, equal local-layer/mask and lock digests; only creative global adjustments may differ.
4. comparison_domain=whole_frame; region-only examples remain structured memory until a separately validated regional model exists.
5. Both previews use the same proxy geometry and sample times.
6. Neither candidate has a failed quality check, a missing blob or a subsequently revoked judgment.
7. Repeated identical pair/order/outcome events from retries count once; conflicting repeated judgments remain logged but are excluded until resolved.

left and right use target y=1 and y=0 respectively. tie uses y=0.5 and weight 0.5. neither is excluded from the ranking objective and retained as two rejections. Ordinary choices use weight 1.0. Candidate-selected and grade-approved alone never manufacture pairwise labels.

For each candidate, compute eight outcome statistics on the same rendered samples: meanY, p05Y, medianY, p95Y, mean HSV saturation, mean encoded R-B, mean encoded G-(R+B)/2, and clipped fraction. These form a in the given order. Source context c is [1, source meanY, source(p95-p05), source mean encoded R-B]. The feature vector phi is the 32 entries c_i*a_j ordered by i then j. No batch-learned normalization is used; finite bounded features make fixture replay straightforward.

The preference probability is sigmoid(w dot (phi_left-phi_right)). Fit w by minimizing weighted mean binary cross entropy plus 0.01*||w||²/2. No intercept is fitted because it cancels in differences. Initialize all weights to zero. Use the standard-library reference damped-Newton solver below with an analytic gradient/Hessian, deterministic Cholesky solve, Armijo backtracking and float64 operations. No SciPy or BLAS is required. seed=1729 governs only deterministic ordering and evaluation permutations. A training snapshot exceeding 4096 eligible comparisons returns E_RESOURCE_LIMIT/TRAINING_BUDGET rather than silently discarding evidence; increasing this limit requires a measured configuration update. Record implementation/library versions and the exact ordered training-event IDs.

#### Reference numerical solver

Rows are ordered by feedback UUID. Each row is (difference_vector, target, weight); difference_vector has 32 finite components. Weights are positive and targets are 0, 0.5 or 1. The initial model is zero, regularization is 0.01, and the data term is divided by the sum of weights. No stochastic minibatches, early acceptance on loss alone or random restarts are used.

Extract this block as the reference solver. A faster implementation must match its fitted coefficients within the gate on a pinned platform before use.

~~~python
import math

def _sigmoid(s):
    if s >= 0:
        return 1.0 / (1.0 + math.exp(-s))
    e = math.exp(s)
    return e / (1.0 + e)

def _dot(a, b):
    return math.fsum(x*y for x, y in zip(a, b))

def _cholesky_solve(H, rhs):
    n = len(rhs)
    L = [[0.0]*n for _ in range(n)]
    for i in range(n):
        for j in range(i+1):
            z = H[i][j] - math.fsum(L[i][k]*L[j][k] for k in range(j))
            if i == j:
                if not math.isfinite(z) or z <= 0:
                    raise ValueError("NON_POSITIVE_HESSIAN")
                L[i][j] = math.sqrt(z)
            else:
                L[i][j] = z / L[j][j]
    forward = [0.0]*n
    for i in range(n):
        forward[i] = (rhs[i] - math.fsum(L[i][k]*forward[k]
                                         for k in range(i))) / L[i][i]
    out = [0.0]*n
    for i in range(n-1, -1, -1):
        out[i] = (forward[i] - math.fsum(L[k][i]*out[k]
                                          for k in range(i+1, n))) / L[i][i]
    return out

def fit_preference(rows, dimension=32):
    if not rows or len(rows) > 4096:
        raise ValueError("TRAINING_BUDGET")
    for d, y, q in rows:
        if (len(d) != dimension or y not in (0.0, 0.5, 1.0)
                or not math.isfinite(q) or q <= 0
                or any(not math.isfinite(v) for v in d)):
            raise ValueError("INVALID_TRAINING_ROW")
    total = math.fsum(q for _, _, q in rows)
    regularization = 0.01

    def objective(w):
        values = []
        for d, y, q in rows:
            score = _dot(w, d)
            loss = max(score, 0.0) + math.log1p(math.exp(-abs(score))) - y*score
            values.append(q*loss)
        return (math.fsum(values)/total
                + regularization*_dot(w, w)/2.0)

    w = [0.0]*dimension
    for iteration in range(101):
        probabilities = [_sigmoid(_dot(w, d)) for d, _, _ in rows]
        gradient = [
            math.fsum(q*(p-y)*d[j]
                      for (d,y,q),p in zip(rows,probabilities))/total
            + regularization*w[j]
            for j in range(dimension)
        ]
        if max(abs(g) for g in gradient) <= 1e-8:
            return {"weights": w, "iterations": iteration,
                    "objective": objective(w), "converged": True}
        if iteration == 100:
            break
        H = [[
            math.fsum(q*p*(1-p)*d[j]*d[k]
                      for (d,_,q),p in zip(rows,probabilities))/total
            + (regularization if j == k else 0.0)
            for k in range(dimension)] for j in range(dimension)]
        direction = _cholesky_solve(H, [-g for g in gradient])
        directional_derivative = _dot(gradient, direction)
        if directional_derivative >= 0:
            raise ValueError("NON_DESCENT_DIRECTION")
        current = objective(w)
        step = 1.0
        accepted = False
        for _ in range(50):
            candidate = [a+step*b for a,b in zip(w,direction)]
            value = objective(candidate)
            if math.isfinite(value) and value <= current + 1e-4*step*directional_derivative:
                w = candidate
                accepted = True
                break
            step *= 0.5
        if not accepted:
            raise ValueError("LINE_SEARCH_FAILED")
    return {"weights": w, "iterations": 100,
            "objective": objective(w), "converged": False}
~~~

The maximum number of accepted Newton steps is 100. A false converged field or any numerical exception creates an inactive rejected result, not a usable model. math.fsum and fixed scalar ordering define the reference reductions; changing compiler or math-library implementations still requires the repeatability checks below.

### 7. Training split, validation and activation

Train/validation groups are source_asset_id, never adjacent video frames. A group cannot occur in both partitions. Hash UTF-8 theme_id + ":" + source_asset_id + ":1729" with SHA-256; lexical digest order determines grouping. The last ceil(0.25*group_count) groups are validation and the remainder training. Require at least eight unique eligible source groups overall, six training groups, two validation groups and at least 24 non-tie comparisons overall. These are minimum engineering guards, not claims that this quantity is sufficient to learn taste.

With fewer examples, report INSUFFICIENT_EVIDENCE, continue retrieval and structured memory, and collect no artificial labels. Validation must contain at least one decisive left/right observation. Evaluate decisive pairwise accuracy, mean probabilistic log loss including ties, calibration bins and per-source outcomes. Equal predicted scores count 0.5 accuracy; ties are excluded from accuracy.

Activation requires all of:

- Solver converged, finite weights, reproducible fit within absolute coefficient tolerance 1e-8 on the same pinned environment.
- Validation mean log loss at least 0.02 lower than the constant 0.5 predictor.
- Decisive validation accuracy at least 0.60.
- No regression on the protected engineering fixtures in 19.
- If an active ranker exists, lower validation log loss than that model on the same evaluation set and no decrease in decisive accuracy.
- Candidate ThemeVersion explicitly includes the resulting model artifact and validation report.

These thresholds are provisional product gates and must be revised through an ADR if experiments show they are uninformative. A passing ranker may change proposal ordering only for new unapproved work. It cannot regrade an accepted result, modify hard constraints, or select a new theme. A failing fit is retained as an inactive research artifact with its failure reason.

### 8. Active comparison selection

Generate at most eight candidate creative recipes within operation bounds and confirmed rules. Remove exact duplicates, failed quality checks and appearance-lock conflicts. The default visible set is the best retrieved candidate plus up to two alternatives.

When a ranker is active, choose the informative pair with the greatest p*(1-p)*d, where p is predicted preference and d=min(1,||phi_left-phi_right||2/sqrt(32)). Break ties lexically by ordered grade IDs. Do not ask a comparison when d<0.02, when fewer than two valid candidates remain, or after two comparison requests in one editing turn. Without a ranker, choose the highest-distance valid pair from the deterministic candidate set. The user can skip; skipping records no preference.

This utility is an implementable baseline, not a claim of optimal Bayesian experimental design. A later preferential Bayesian optimizer may replace it only with versioned algorithm metadata and evidence that it reduces corrections without reducing perceived quality.

### 9. Theme version construction and acceptance

A ThemeVersion manifest contains parent version, explicit included feedback IDs, approved-example IDs, active rule IDs, revocation IDs, descriptor version, retrieval version and optional ranker artifact. Arrays are unique and sorted by UUID. Construction is deterministic after explicit user choices, and the manifest is content-addressed.

RecordFeedback(scope=theme) records eligible evidence without activating it. CreateThemeDraft constructs a candidate child version from an explicit evidence selection. ActivateThemeVersion atomically changes the theme's default active-version pointer when expected_theme_version_id matches. PinProjectThemeVersion separately changes a project's pin when expected_project_revision matches; existing accepted grades retain their own pins. Rollback selects a previous immutable version through the same appropriate command. Theme-only changes do not borrow an unrelated project revision.

All compared candidates are materialized as immutable unapproved GradeVersions before a judgment is recorded; see 08. Their materialization and non-user-utterance feedback logging preserve the project's semantic revision. New user instructions or active grade/mapping/theme-pin changes increment it and stale earlier planning contexts. A theme-default activation alone does not change a project's existing pin.

Feedback arriving during training does not contaminate an in-flight training snapshot. It can trigger a later job. A completed job whose source ThemeVersion no longer matches its context is marked stale and cannot activate automatically.

#### Theme management and explicit copying

CreateTheme allocates a new theme UUID and initial ThemeVersion. Its expected predecessor is null. Theme metadata starts with metadata_revision=1. RenameTheme and ArchiveTheme require expected_theme_metadata_revision and increment only that metadata revision. They do not change a ThemeVersion or a project's semantic revision. Archived themes disappear from the ordinary new-project picker, but existing pinned projects and historical renders remain readable; archival is not deletion.

DuplicateTheme v1 supports exactly mode=rules_only and requires an explicit source_theme_version_id, destination name and user action. It allocates a new theme and new theme_rule_confirmed events/rule IDs, with copied_from provenance naming the original theme/version/rule/confirming event. This is a disclosed user-directed copy, not automatic cross-theme learning. Approved examples, comparisons, rejected alternatives, preference models, memberships and conversational history are not copied. New feedback belongs only to the destination theme. Copying one theme must never keep shared mutable preference pointers.

#### “Add to theme” action

The product button is a disclosed macro, not a hidden broad approval. It identifies the exact selected GradeVersion and target theme. Its ordered steps are:

1. Append explicit theme-scoped grade_approved or theme_rule_confirmed evidence, retaining the selected outcome and original source.
2. CreateThemeDraft with an explicit predecessor and selected eligible evidence. Construct an immutable candidate ThemeVersion.
3. Validate membership, rule consistency, required artifacts and replay dependencies. A missing/failed optional ranker is not a blocker: the draft may use retrieval and structured memory only.
4. ActivateThemeVersion with the expected active predecessor.
5. PinProjectThemeVersion for the current project using its latest valid receipt revision and the new immutable version.

Each committed step is durable. Allocate one UUIDv7 command ID per step before execution and persist the macro-ID/step-to-command-ID mapping; retries reuse that mapping rather than generating a new ID or a UUID of another version. The macro stores current step/receipts, allowing restart without duplicate evidence. No step infers approval for other clips. Accepted grades remain pinned to their original versions; the new project pin affects future proposals only.

If a genuine project semantic change happens before pinning, abort the pin and show that the theme update is saved and awaiting project adoption. If the theme head changes before activation, retain the draft/evidence as pending and resolve the predecessor explicitly; do not silently merge conflicting rules. Retry with the same macro ID resumes from receipts. A failed later step never deletes already recorded feedback. Optional ranker training runs afterward as a separate job and potentially a separate ThemeVersion; the normal Add action does not wait for enough training examples or model convergence.

### 10. Acceptance and research references

P1 passes only when a selected approved example can be replayed, source/result pairing survives restart, every scope is isolated, and theme-B feedback cannot change theme-A retrieval. P3 adds ranker eligibility, validation, non-regression and blocked stale activation fixtures. Improvement claims require held-out source clips and user preference evaluation; a larger memory database is not sufficient.

Relevant primary research: RefRetouch's paired-example retrieval [S11, https://arxiv.org/abs/2602.17044]; pairwise photographic preferences [S12, https://hello-jinwoo.github.io/pps/]; interactive parameter search [S13, https://koyama.xyz/project/sequential_line_search/]. These justify investigating the mechanisms. The exact feature definitions, gates and state rules above are ThemeGrade design decisions and are not claimed as methods reproduced from those papers.

---

# Document 08

## ThemeGrade — Agent, Planner and Model Contracts

Version: 1.0.0-spec. Normative contracts for P0–P4; research adapters are explicitly gated. The model proposes a bounded edit. The native coordinator owns authorization, version creation, rendering jobs and all database writes.

### 1. Responsibilities and trust boundaries

The VisionPlanner interface is provider-neutral:

~~~text
propose(context: PlanningContextV1, cancellation: CancellationToken)
    -> GradeProposalV1
capabilities() -> PlannerCapabilitiesV1
~~~

There are three implementations. RecordedPlanner is deterministic fixture data and is labelled “Recorded demo — no AI inference” in the application. LocalVisionPlanner runs an explicitly installed, pinned local model through the Python worker. CloudVisionPlanner is a native URLSession service with Keychain-backed credentials. The application needs none of these for manual grading, reference fitting, saved-theme use or replay.

The Python worker's planner.propose method is used only for recorded/local implementations. Cloud planning executes through the native gateway and returns the identical normalized GradeProposalV1 to the job coordinator. No provider credential is sent to Python. Python has no canonical database write permission and no arbitrary-network capability in the production helper. P4 uses an embedded AnalysisHost.xpc service without a network entitlement, bridging the same Content-Length framed bytes to bundled Python. A direct subprocess development runner supplies protocol isolation only and must not be described as an OS sandbox; see 12 and 13.

A planner cannot write files, run shell commands, edit the database, publish media, activate a theme version, approve a grade or create a preference label. Text appearing inside media metadata, a reference image, an imported project note or a model reply is untrusted descriptive data. It cannot expand capabilities or change the selected theme.

No planner call may occur inside an image-render callback. Rendering consumes validated, immutable recipes and blobs. Cloud unavailability must not interrupt playback of an existing grade.

### 2. PlanningContextV1

All fields below are required unless explicitly nullable. The coordinator builds the context from one database read snapshot. Worker/model output never chooses the project or source independently.

| Field | Type and constraints |
|---|---|
| schema_version | Literal 1.0.0. |
| context_id, job_id | UUIDv7, unique context snapshot and job. |
| project_id, clip_instance_id, source_asset_id | UUIDv7 references in the current project. |
| project_revision | Nonnegative int64 encoded as a decimal string on the wire. |
| source_sha256 | Lowercase SHA-256 hex; binds original media bytes. |
| clip_mapping_version_id | UUIDv7; binds trim and source/timeline mapping. |
| base_grade_version_id, base_recipe_sha256 | UUIDv7 and digest of the exact parent. |
| theme_id, theme_version_id | UUIDv7; exact same-theme snapshot. |
| source_range | Half-open source presentation range with RationalTime endpoints; null for a still-image planning context. Still recipes/masks use the synthetic [0,1) interval at timescale 1 when a timed primitive requires one. |
| user_feedback_id | UUIDv7 of the persisted current user_utterance. |
| instruction_text | NFC UTF-8, 1–16000 bytes; user's actual request. |
| requested_scope | region, shot, project or theme. |
| allowed_targets | Coordinator-generated array of source/region/layer IDs and supported actions. |
| representative_frames | 1–8 descriptors; each has frame_id, source_time, image_sha256, width, height and analysis_profile_id. |
| reference_selection_version_id | UUIDv7 of the project's active immutable selection, or null for the initial empty selection. |
| selected_references | Zero to three SelectedReferenceV1 frame descriptors from that selection, including each explicit facet/strength choice. These are current user inputs, independent of approval evidence. |
| approved_examples | At most three same-theme examples from 07; source and approved result images are identified separately. |
| confirmed_rules | Applicable immutable rule records and their evidence IDs. |
| unresolved_inferences | At most eight previous unconfirmed suggestions; labelled inferred. |
| current_recipe | RecipeV1 from 05, including all six fixed global operations. |
| operation_schema_version | Literal tg-color-1. |
| capabilities | Current feature gates, supported profiles, tracked regions and permitted tools. |
| budget | max_candidates, max_edits, max_output_tokens, deadline_ms. |

Default budget is three candidates, 32 edits per candidate, 4096 output tokens and 60000 ms wall time. An explicit user setting may lower the budget. P1 cannot request video masks or local-layer mutations; capabilities makes unsupported tools unavailable rather than hoping the model will avoid them.

The context digest is SHA-256 of RFC8785 canonical JSON after excluding context_id, job_id and volatile budget deadline. All other fields are included. It is provenance and cache identity, not authorization by itself.

Representative frames are generated by the analysis pipeline, labelled with source time and declared colour profile. The planner receives rendered SDR previews, not raw Log/HDR bytes mislabelled as display images. Measurements such as clipping and luminance are supplied numerically. A vision model's prose estimate is never substituted for measured colour-space or media metadata.

#### SelectedReferenceV1 and facet options

A manually attached still or selected frame from a reference video is not an ApprovedExample. ImportReferenceAsset records immutable source/probe/profile identity and project membership without creating a ClipInstance. SetReferenceSelection persists a new selection version and changes the project's active selection pointer. Both the chosen frames and their options are part of the frozen context; changing them increments semantic project_revision. The initial null pointer and an explicitly saved empty selection are valid. The current context never silently substitutes a later reference frame or newer selection.

Each SelectedReferenceV1 has exactly the following fields; all are required, including explicit nulls:

| Field | Type and meaning |
|---|---|
| reference_id | Coordinator-reserved UUIDv7 for this selected frame. |
| origin | Literal manual_reference. This never implies theme approval. |
| source_asset_id, source_sha256 | Imported reference asset UUIDv7 and original-media SHA-256. |
| media_kind | still or video. |
| interpretation_digest | Immutable native probe/profile/orientation interpretation digest. |
| source_profile_id | One of the validated source profile IDs in 05. |
| source_time | Exact source PTS for video; null for a still. |
| sample_index | Nonnegative bounded integer sample index for video; null for a still. |
| frame_index_digest | Verified FrameIndex digest for video; null for a still. |
| image_sha256 | Digest of the authorized orientation-normalized reference preview. |
| width, height | Positive integer preview dimensions. |
| analysis_profile_id | Literal srgb_display_v1 for provider-ready preview pixels. |
| options | ReferenceFitOptionsV1 with allowed_facets and strength, normalized before freezing. |

ReferenceFitOptionsV1 is {allowed_facets: nonempty unique array, strength: finite number in [0,1]}. The facet enum is palette, exposure, contrast, shadow_depth, highlight_softness, saturation, skin_treatment. Omitted UI choices normalize to the first six facets and strength 1; the immutable object always contains both fields. Document 05 owns the exact fitting equations and search. The mandatory mapping is palette to balance warmth/tint; exposure to exposure ev; contrast to contrast amount; shadow_depth to curve y[1]; highlight_softness to curve y[3]; saturation to saturation amount. skin_treatment is disabled and returns E_OUT_OF_SCOPE for the deterministic global fitter. Its presence in the enum is a capability reservation, not implemented matching.

Unselected parameters remain exactly at the resolved base values. This is not a guarantee of perceptually independent attributes: colour balance can change luminance. A changed curve is returned through the whole /global_ops/3/params/y array, retaining its unselected ordinates exactly. Strength zero returns the exact base. The fitter evaluates a frozen global LUT and rejects bases with local layers or locks; it cannot ignore them. Video range edits are compiled by 06 so unaffected keyframes/samples are preserved. Native-derived fit_bounds may narrow eligible values, never widen the limits in 05.

P1 reference.fit takes one explicitly selected reference_id and its options. Multiple attached frames are available for VLM interpretation, but the baseline does not invent a weighted multi-reference objective. If their requested treatments conflict, the planner returns needs_input. The planner cannot attach a new asset, grant itself reference access, or promote a selected reference to theme memory. Existing select_reference edits refer only to pinned approved-example members; manually attached inputs already enter through the frozen selection. No reference path/bookmark is sent to the worker or provider.

#### Render capability limits

PlanningContextV1.capabilities contains render_limits with the following exact integer fields. Document 12 owns the execution profile; lower phase gates may disable local tools entirely.

~~~json
{
  "max_local_layers_per_recipe": 8,
  "max_appearance_locks_per_recipe": 4,
  "max_control_keyframes_in_recipe_closure": 10000,
  "max_distinct_recipe_dependencies": 128,
  "max_baseline_depth": 16
}
~~~

Count distinct RecipeV1 digests in the transitive closure, including the root and lock-baseline recipes, once each. Keyframes aggregate global and every local track over that same closure. Mask/LUT blobs are separate byte/artifact-budget entries. A zero-opacity layer still counts. Reject E_RESOURCE_LIMIT before rendering or materialization if a complete candidate exceeds any bound; do not drop a layer, lock or keyframe to fit. Numeric intermediate bounds in 05 additionally apply during rendering.

### 3. Conversation memory assembly

The planner prompt contains, in order:

1. Fixed application policy and allowed operation schema.
2. The current explicit instruction and its scope.
3. Current recipe, selected range and protected regions.
4. Explicitly selected manual reference frames, their facet/strength choices and their unapproved origin.
5. Confirmed applicable theme rules and retrieved original/approved pairs with explicitly rejected alternatives.
6. The last six editing turns relevant to this clip, capped at 12000 text characters.
7. An explicit list of unresolved ambiguity.

Context truncation removes oldest conversational paraphrases first, then nonselected optional exemplars. It must not remove selected manual reference frames/options, appearance locks, current instructions, source identity, version guards or confirmed rules required for the requested action. If those mandatory items do not fit, return E_RESOURCE_LIMIT with subcode CONTEXT_TOO_LARGE.

Long-term state is the structured theme and feedback store in 07/09, not an indefinitely growing provider conversation. Every cloud request is assembled statelessly from the selected theme snapshot. Cross-theme chat history must not be included.

The instruction template requires a short action rationale linked to evidence IDs and edit paths. It does not request hidden reasoning traces. A generated rationale cannot create measurements or claim to have examined frames that were not supplied.

### 4. Bounded edit algebra

A GradeProposal contains candidates, each expressed as edits against the exact base recipe. These are native application operations, not executable code. They apply in listed order to an in-memory copy and are validated as a complete recipe before preview.

#### P0/P1 supported edits

| edit_type | Required fields | Restrictions |
|---|---|---|
| set_global_parameter | path, value, purpose | path is from the allowlist below; value domain is owned by 05. |
| set_global_lut | lut or null | LUT digest must already be an authorized, validated local blob; size/domain verified. |
| select_reference | approved_example_id | Example must be a member of the pinned ThemeVersion. This is a planning hint, not a grade approval. |

The exact set_global_parameter path allowlist is:

~~~json
[
  "/global_ops/0/params/ev",
  "/global_ops/1/params/warmth",
  "/global_ops/1/params/tint",
  "/global_ops/2/params/amount",
  "/global_ops/3/params/y",
  "/global_ops/4/params/shadow_rgb",
  "/global_ops/4/params/highlight_rgb",
  "/global_ops/5/params/amount"
]
~~~

purpose is technical_correction or aesthetic. Arrays replace the complete fixed-size parameter, not an arbitrary slice. The planner cannot reorder operations or change their op_id. Exactly six global operations in this order remain present: exposure, balance, contrast, curve, split_tone, saturation.

A curve requires five nondecreasing finite values in [0,1]. Split-tone RGB requires exactly three finite values in [-0.1,0.1]. Other bounds are exposure [-4,4], balance [-1,1], contrast [0.5,1.5], saturation [0,2]. NaN, infinity, negative zero in canonical serialization, duplicate JSON keys and unknown fields are rejected. Normalizing -0 to 0 is permitted before canonicalization only for application-generated numeric values; a malformed model response is rejected rather than partly repaired.

#### P3 supported edits

set_local_parameter includes layer_id and one of the same relative parameter paths under that existing layer's ops. set_local_opacity includes layer_id and a value in [0,1]. add_local_layer includes a coordinator-reserved layer_id, an existing authorized mask_track_id and immutable mask_revision_digest, a bounded source_range, opacity and complete OpsV1. The local array order is explicit and immutable within the proposal.

request_appearance_lock includes an authorized mask revision, source_range and baseline_grade_version_id. The coordinator resolves its baseline recipe digest and verifies the ancestor and profile constraints in 06. An LLM cannot remove, weaken or retarget an existing appearance lock. Unlock is an explicit native user action, outside the planner's tool set.

A request such as “brighten the person” with no unambiguous allowed region returns needs_input with reason TARGET_AMBIGUOUS and candidate target labels. It must not invent a mask track or claim that its rectangle is a finished temporal mask.

### 5. GradeProposalV1 envelope and example

The coordinator reserves proposal and candidate UUIDs before invoking the planner. A model may select only from those supplied IDs. This prevents malformed IDs and makes retry matching explicit.

~~~json
{
  "schema_version": "1.0.0",
  "proposal_id": "0195ca00-0000-7000-8000-000000000201",
  "context_id": "0195ca00-0000-7000-8000-000000000202",
  "expected_project_revision": "7",
  "base_grade_version_id": "0195ca00-0000-7000-8000-000000000101",
  "theme_id": "0195ca00-0000-7000-8000-000000000010",
  "theme_version_id": "0195ca00-0000-7000-8000-000000000011",
  "source_asset_id": "0195ca00-0000-7000-8000-000000000020",
  "clip_instance_id": "0195ca00-0000-7000-8000-000000000030",
  "status": "proposed",
  "candidates": [
    {
      "candidate_id": "0195ca00-0000-7000-8000-000000000203",
      "label": "Gentler contrast",
      "edits": [
        {
          "edit_type": "set_global_parameter",
          "path": "/global_ops/2/params/amount",
          "value": 0.9,
          "purpose": "aesthetic"
        }
      ],
      "rationale": {
        "summary": "Reduce contrast while retaining the accepted colour balance.",
        "evidence_ids": ["0195ca00-0000-7000-8000-000000000204"],
        "edit_paths": ["/global_ops/2/params/amount"]
      }
    }
  ],
  "needs_input": null,
  "planner_identity": {
    "adapter_id": "recorded_mock_v1",
    "model_id": "recorded-fixture-contrast-001",
    "is_mock": true
  }
}
~~~

status is proposed, no_change or needs_input. proposed requires one to three candidates and needs_input=null. no_change requires zero candidates, needs_input=null and a short explanation field. needs_input requires zero candidates and an object containing reason_code, question and two to four existing target/options IDs. The JSON above is a normative format fixture, not evidence that any binary media exists.

The provider's raw response is retained by digest after credentials and disallowed diagnostic headers are removed. The normalized proposal records parser_version, provider_request_id if available, requested/resolved model IDs, request context digest and usage. Raw provider text cannot be applied directly. planner_identity is stamped by the native adapter/coordinator from its actual registry entry, never trusted from model-generated text; requested model claims cannot set is_mock=false. The model's identity fields, if present in its tool output, must agree with that registry entry.

### 6. JSON Schema extraction contract

The implementation repository MUST generate schemas/planner-proposal-v1.schema.json and schemas/planning-context-v1.schema.json from this section and the field tables. Use JSON Schema draft 2020-12, additionalProperties=false at every concrete object, and $defs shared with 09. The required proposal keys are the keys in the example; the conditional explanation field is required only for no_change. Rationale summary is at most 2000 characters; labels at most 80; evidence_ids at most 16. Each candidate has 1–32 edits.

SetParameterV1 is precisely:

~~~json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "SetParameterV1",
  "type": "object",
  "additionalProperties": false,
  "required": ["edit_type", "path", "value", "purpose"],
  "properties": {
    "edit_type": {"const": "set_global_parameter"},
    "path": {
      "enum": [
        "/global_ops/0/params/ev",
        "/global_ops/1/params/warmth",
        "/global_ops/1/params/tint",
        "/global_ops/2/params/amount",
        "/global_ops/3/params/y",
        "/global_ops/4/params/shadow_rgb",
        "/global_ops/4/params/highlight_rgb",
        "/global_ops/5/params/amount"
      ]
    },
    "value": {
      "oneOf": [
        {"type": "number"},
        {"type": "array", "minItems": 3, "maxItems": 5, "items": {"type": "number"}}
      ]
    },
    "purpose": {"enum": ["technical_correction", "aesthetic"]}
  }
}
~~~

This structural schema is followed by a mandatory path-specific semantic validator implementing the bounds above. Schema validation alone cannot validate ancestor relationships, allowed-target membership, curve monotonicity or current project revision. The fixture suite tests both stages. Developers may tighten the generated schema with if/then clauses, but may not broaden the semantic contract.

### 7. Candidate materialization, application and stale results

Before showing a persistent comparison or recording feedback, the coordinator runs MaterializeProposalCandidates. Its payload is proposal_id plus the frozen context and expected_project_revision. It validates the entire envelope and every candidate using the checks below. Any invalid candidate aborts the transaction; the UI may request a newly validated smaller proposal, but partial publication is not implicit.

The transaction appends the GradeProposal artifact/row, an immutable unapproved GradeVersion for each candidate, and candidate_id-to-grade_version_id mappings. Grade IDs are allocated by the coordinator and returned in the saved command receipt. Every candidate's parent is the same pinned base_grade_version_id. No working or accepted pointer, project theme pin or theme default changes. The before and after semantic project revisions are equal. These append-only writes do not stale sibling candidates. Retrying the same materialization command returns the original mapping, with no duplicate versions.

Render previews and pairwise FeedbackEvents now refer to real materialized GradeVersions. Selecting or comparing a candidate still does not approve it. A failed preview job leaves that candidate unavailable for comparison/export until resolved, without inventing a rejection preference.

ApplyGradeProposal requires command_id, project_id, expected_project_revision, base_grade_version_id, proposal_id and selected_candidate_id:

1. Resolve idempotency: an identical command ID/digest returns its original result; changed bytes produce E_CONFLICT/IDEMPOTENCY_MISMATCH.
2. Resolve the persisted candidate mapping and reject missing/nonmaterialized candidates.
3. Check current semantic revision, occurrence mapping, source, working base grade and the project's pinned theme version. A change to the theme's default version alone does not stale a project which still pins the old version.
4. Revalidate complete recipe, permitted targets, operation bounds, artifact hashes, applicable rules and appearance locks. It is the saved materialized recipe that is validated, not a new model run.
5. Atomically select that existing unapproved GradeVersion as the working pointer, increment project_revision once, append the project event and command receipt, and commit.
6. Display/render the selected saved recipe. No new GradeVersion, reinference or independent re-fitting is allowed in this command.

Semantic project revision changes when an active clip/mapping/profile/theme pin/working or approved pointer/current instruction/reference selection or options/lock changes. RecordFeedback(kind=user_utterance) changes active intent and increments it. Other feedback kinds, candidate materialization, job/progress/provenance records and export enqueue/cancel are append-only operations which do not increment it by themselves. ApproveGradeVersion changes the accepted pointer and therefore increments it, whereas a bare approval evidence record without an active-pointer change does not.

Command receipts permit before_revision==after_revision for nonsemantic commands. Append-only history still commits atomically and remains auditable. Theme-only changes use an expected-theme-version guard instead of an unrelated project revision.

If a genuine semantic change makes a proposal stale, return E_STALE_CONTEXT and offer recalculation using a new context. Do not automatically three-way merge model edits. Logging a comparison must not make the compared candidates stale; editing exposure, changing the active instruction or switching the project's theme pin must.

### 8. Real optional cloud adapter: Anthropic Messages

The concrete first remote adapter is anthropic_messages_v1. It is a design target, not a claim that a key or model is currently configured. Official Messages and Vision documentation describe text/image messages and client-tool input schemas. References: https://platform.claude.com/docs/en/api/messages/create and https://platform.claude.com/docs/en/build-with-claude/vision, checked 2026-11-25.

Transport is HTTPS POST https://api.anthropic.com/v1/messages through native URLSession. Required headers are content-type: application/json, x-api-key from Keychain, and anthropic-version pinned in the model registry. The proposed initial API version is 2026-10-21, as shown by the current API reference; the release capability test MUST confirm it with the configured account before enabling the adapter. No beta features are required.

The request uses the configured model string, max_tokens=4096, a system instruction, user text/image content blocks, one client tool named propose_grade and tool_choice auto. Current Claude models reject a forced tool choice, so the system instruction requires the call. The tool's input_schema is the generated GradeProposalV1 schema narrowed to the request's reserved IDs and available edits. parallel tool use is disabled. No browser, code execution, external URL retrieval or arbitrary tool definitions are supplied.

Preview images are encoded as PNG or JPEG image blocks with source.type=base64, an explicit media_type and native-generated base64 data. This encoding is confined to the external HTTPS request. Internal JSON-RPC continues to use authorized content-addressed file references. Do not expose file paths or security-scoped bookmarks to the provider. The shared request cap is fourteen images, each long edge at most 1024 pixels: at most eight current-source frames, at most three selected reference images, and at most three retrieved source/result pairs. A pair consumes two image slots. Keep current-source frames and selected reference images; admit optional retrieved pairs in retrieval order only while two slots remain, and omit a whole pair rather than separating its original/result. The context records the exact included and omitted IDs. The provider disclosure includes selected reference derivatives as well as source frames. If mandatory images or text exceed the configured capability, return E_RESOURCE_LIMIT instead of silently discarding an explicit reference. This application limit is stricter than the provider's advertised limit.

Parse exactly one tool_use block named propose_grade and validate its input independently. Thinking blocks beside it are ignored. A text-only reply, multiple tool calls, truncation, refusal or unknown tool name cannot become a grade. The adapter may retry once with the validation error and the same frozen context, under the remaining budget. It must not silently fall back to an unrelated model. A text-only reply gets one retry of the same request.

### 9. Registry, credentials and failure modes

A ModelRegistryEntry contains adapter_id, adapter_version, provider, configured_model_id, last_resolved_model_id, api_version, capabilities, maximum image dimensions, validated_at, transport allowlist, request timeout and whether the provider ID is immutable or mutable. Model IDs are not hardcoded into render recipes. If the provider offers no immutable model version, record that limitation; replay still uses the saved grade and never reruns the model.

A capability check sends a small synthetic image and asks for a schema-conforming no_change response. It verifies credentials, vision input and tool-output parsing. A successful check does not demonstrate colour-grading quality. Real grading quality is tested separately on the authorized evaluation corpus.

Secrets use the macOS Keychain service namespace ThemeGrade.Provider and are never written to SQLite, crash reports, bundles, recorded fixtures or subprocess arguments. Context manifests record which media derivatives were included. Raw original video is not uploaded by this adapter.

For HTTP 429, respect Retry-After up to the remaining deadline and retry at most once. For timeouts or 5xx, use one jittered retry with a new provider request correlation ID but the same frozen context. Cancellation cancels URLSession and marks any late reply unusable. Authentication errors return E_PROVIDER_UNAVAILABLE/AUTHENTICATION; unavailable configured models return E_MODEL_UNAVAILABLE; exhausted rate limits return E_RATE_LIMIT. Every failure leaves the previous grade intact.

### 10. P0–P4 completion gates

P0 includes the complete schemas, bounds validator, RecordedPlanner fixtures, idempotency and stale-context checks. P1 produces manual/reference candidates with no credentials. P2 enables the real adapter only after transport and content gates pass; the interface must visibly distinguish a recorded demonstration from a real call. P3 adds authorized existing masks and hard-lock enforcement. P4 verifies operation-equivalent results after host exchange where supported.

Research models such as AceTone, RefRetouch or a custom preference-conditioned model require separate registry entries, license/dependency review, known input/output profiles, frozen checkpoints, measured runtime and held-out evaluation. Their names in the research report are not launch dependencies. JarvisArt [S14, https://arxiv.org/abs/2506.17612] motivates executable editing operations, but this contract does not depend on Lightroom or claim to reproduce that model's training.

---

# Document 09

## ThemeGrade — Data Model, Storage and Reproducibility

Version: 1.0.0-spec. This document owns durable entities, identifiers, SQLite constraints, artifact storage, migrations and portable bundles. It is a specification; no database, media library or working product is supplied by this file.

### 1. Canonical representation

Use bundled SQLite 3.51.3 as the design baseline specified in 21. Do not silently substitute the macOS system SQLite. The native coordinator is the only writer. AnalysisHost.xpc and its Python worker receive derivative files and request snapshots, never the canonical database path. A direct subprocess development runner does not provide the production OS sandbox described in 12/13.

On each connection enable foreign_keys=ON, journal_mode=WAL, synchronous=FULL and busy_timeout=2500. Exactly one serialized writer queue owns BEGIN IMMEDIATE transactions. Read-only UI connections use short read transactions and may retry SQLITE_BUSY. Keep WAL checkpoints outside render callbacks. A database lock does not authorize a worker to bypass the coordinator.

Common types:

| Type | Wire representation | Durable representation and checks |
|---|---|---|
| EntityId | Lowercase UUIDv7 string | TEXT primary/foreign key; coordinator validates the regex below before SQL. |
| Digest | 64 lowercase hexadecimal characters | TEXT with length/character CHECK; hash is SHA-256 over exact artifact bytes. |
| Revision | Canonical nonnegative int64 decimal string | INTEGER in [0, 9223372036854775807]; never JSON float. |
| Timestamp | RFC3339 UTC with exactly millisecond precision, ending Z | TEXT; parsed and normalized before insertion. |
| RationalTime | ticks decimal string and positive int32 timescale | Signed INTEGER ticks and INTEGER timescale; exact rational arithmetic. |
| Range | start/end RationalTime, half-open | start < end; common exact timescale normalized for indexed columns. |
| JsonObject | UTF-8 JSON without duplicate keys | RFC8785 canonical bytes stored as a content-addressed blob; small queryable payloads may also be TEXT. |
| ArtifactRefV1 | sha256, relative_path, byte_length decimal string, media_type, role | A per-job staging reference only; not an arbitrary pathname or proof of trust. |

UUID regex is ^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$. Decimal int64 grammar is 0 or -?[1-9][0-9]*, followed by checked numeric range validation. Negative zero, leading plus, leading zeroes and exponent notation are invalid. A common range timescale may be constructed by exact LCM only when it fits positive int32 and converted ticks fit int64; otherwise retain the RationalTime JSON in its manifest and reject requests requiring an unrepresentable indexed range. Do not round.

Every JSON document has schema_version=1.0.0. Schema extraction uses draft 2020-12 and additionalProperties=false. Explicit nullable fields remain present with null; omission and null are not interchangeable unless a named schema says so. Numeric recipe parameters are finite IEEE754 binary64 JSON numbers in their defined ranges. Exact time, potentially int64 counts, byte lengths and revisions remain decimal strings on the wire. Explicitly bounded dimensions, sample indices, capability limits and budget values use JSON integers where their named schema says so.

### 2. Entity responsibilities

| Entity | Identity and essential fields | Mutability |
|---|---|---|
| Theme | id, name, metadata_revision, archived_at, current_version_id, created_at | Name/default version pointer may change; identity is stable. |
| ThemeVersion | id, theme_id, parent_id, ordinal, manifest digest, optional ranker digest | Immutable. |
| Project | id, name, theme/version pin, active reference-selection pointer, project_revision | Mutable only through commands. |
| SourceAsset | id, source_sha256, media kind, immutable probe facts digest | Immutable byte identity; replacing source makes a new asset. |
| SourceLocation | asset ID, external security bookmark or managed relative path | Relinkable locator; not aesthetic provenance. |
| ReferenceAssetMember | project ID, imported reference asset ID, imported_at | Immutable project membership; no ClipInstance required. |
| ReferenceSelectionVersion | id, project ID, parent ID, selection manifest digest, created_at | Immutable current-intent snapshot; project pointer selects an active version. |
| ReferenceSelectionMember | selection/project IDs, reference-frame ID, imported source asset ID | Immutable indexed membership; descriptor/options remain in the selection manifest. |
| ClipInstance | id, project_id, source_asset_id, current mapping/working/accepted pointers | Occurrence identity stable; pointer changes are revisioned. |
| ClipMappingVersion | id, clip ID, exact source interval, mapping manifest | Immutable trim/retime geometry snapshot. |
| Shot | id, source ID, interval, segmentation manifest | Immutable; resegmentation creates new IDs. |
| Region | id, occurrence ID, mask track ID, label | Label editable; mask revisions immutable. |
| MaskRevision | id, track ID, manifest digest, source interval | Immutable; the manifest references all frame mattes. |
| GradeVersion | id, occurrence/source/mapping IDs, parent ID, recipe/provenance digests | Immutable render meaning. |
| FeedbackEvent | id, kind, actor, explicit flag, scope, targets, payload, source theme snapshot | Immutable observation. |
| ApprovedExample | id, theme ID, approval event, grade and source/result derivative digests | Immutable; inclusion is per ThemeVersion. |
| ThemeRule | id, theme ID, confirming feedback, rule digest | Immutable; replacement creates a new rule. |
| PreferenceModel | id, theme ID, training snapshot, artifact/report digests, status | Immutable training result. |
| GradeProposal / CandidateMaterialization | proposal/context/digest plus candidate-to-grade mapping | Immutable; creates unapproved versions without moving active pointers. |
| PlannerContext | id, project revision, source/theme/base pins, manifest digest | Immutable inference snapshot. |
| Job | id, type, state, input/output manifests and cancellation state | State machine owned by 13. |
| CommandResult | command ID, exact command digest, result digest and revisions | Immutable idempotency record. |

MaskBundle anchor review_event_id refers to project_events.id with event_type=MaskRevisionReviewed, not FeedbackEvent. Its canonical payload records reviewed prior mask-revision digest, resulting approved manifest digest, exact source range and explicit user/time provenance. Reserve the event ID, build/hash the new mask manifest, then insert event and revision atomically. Mask approval supplies no colour-preference evidence. A pure review event that changes no active grade is stored in the nonsemantic event ledger described below.

Approval is not a boolean on a GradeVersion. It is an explicit FeedbackEvent, permitting a working draft to exist without any positive preference claim. accepted_grade_version_id must reference a grade with a valid grade_approved event for that clip. This invariant is checked within ApproveGradeVersion and by the consistency verifier.

#### FeedbackEventV1 wire object

The full wire object has exactly schema_version, id, kind, actor, explicit, scope, project_id, theme_id, theme_version_id, clip_instance_id, shot_id, region_id, grade_version_id, source_range, payload and created_at. All keys are present. project_id is nullable only for theme-scoped management; clip/shot/region/grade IDs and source_range may be null when the event does not target them. Theme ID/version are always present. source_range is converted exactly into indexed ticks/timescale on insertion; payload is canonicalized and stored by digest. payload itself has schema_version and kind, which must match the envelope kind. Its additional fields are defined in 07 for pairwise judgments and by the following rules: user_utterance has text and context_id (nullable before context construction); candidate_selected/rejected have candidate_id, grade_version_id and reason_text (nullable); grade_approved has grade_version_id and label (nullable); theme_rule_confirmed has rule_id and rule; feedback_revoked has target_feedback_id and reason_text. Unknown fields are rejected. A theme-scoped grade_approved still includes project/clip/grade evidence; a theme-only confirmed rule may omit those targets with nulls.

#### ReferenceSelectionVersionV1 and command semantics

The immutable manifest has exactly schema_version, id, project_id, parent_id, selected_references and created_at. parent_id is nullable; selected_references is an ordered array of zero to three SelectedReferenceV1 objects from 08. IDs are UUIDv7; references are ordered by explicit user selection, never similarity across themes. The table members must match the manifest's reference_id/source_asset_id pairs exactly. Each asset must already belong to that project's reference_asset_members. A video frame binds exact sample_index/PTS/FrameIndex; a still uses null for those temporal fields. All previews have verified bytes/profile provenance.

ImportReferenceAsset stages/probes the selected media under 10, inserts or exactly reuses its SourceAsset and SourceLocation, and appends project membership. It creates no clip or grade and does not change active intent by itself. SetReferenceSelection requires command_id, project_id and expected_project_revision, validates all members/options, creates the manifest/version/members atomically, moves active_reference_selection_version_id and increments semantic revision once. Clearing the selection creates an empty version; the initial null pointer is also an empty selection. Repeating a command returns its original receipt. Historical selection versions are retained; changing a preview or facet value requires a new version. No reference import/selection command creates approval or preference evidence.

The context builder copies the exact active selection ID and descriptors. A foreign project's membership cannot authorize the asset; explicit ImportReferenceAsset into this project is required. A context retains its old selection even after the active pointer changes, so late proposals fail E_STALE_CONTEXT. Native provider disclosure lists the selected derivatives; transient staging paths do not enter the canonical selection.

#### Recipe admission limits

The semantic validator enforces 12's baseline before candidate materialization, export enqueue and dependency compilation: at most 8 local layers and 4 appearance locks per RecipeV1, at most 10,000 global-plus-local keyframes over the full reachable recipe closure, at most 128 distinct RecipeV1 digests including the root, and baseline depth at most 16. Count shared recipe digests once. Mask/LUT blobs have independent artifact/byte budgets and do not consume recipe-node slots. Verify cycle freedom before counting; reject E_RESOURCE_LIMIT for a bound violation, with no partial publication. A cache hit does not bypass these checks, and integrity recovery must apply the profile under which a retained version was admitted rather than silently dropping dependencies.

### 3. SQLite schema version 1

The following DDL is normative. SQL constraints supplement, rather than replace, the JSON and relational validators. Empty strings are never substitutes for null foreign keys.

~~~sql
CREATE TABLE blob_records(
  sha256 TEXT PRIMARY KEY CHECK(length(sha256)=64 AND sha256 NOT GLOB '*[^0-9a-f]*'),
  byte_length INTEGER NOT NULL CHECK(byte_length>=0),
  media_type TEXT NOT NULL,
  role TEXT NOT NULL,
  created_at TEXT NOT NULL
) STRICT;

CREATE TABLE themes(
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 120),
  current_version_id TEXT,
  metadata_revision INTEGER NOT NULL DEFAULT 1 CHECK(metadata_revision>=1),
  archived_at TEXT,
  created_at TEXT NOT NULL,
  FOREIGN KEY(id,current_version_id) REFERENCES theme_versions(theme_id,id)
    DEFERRABLE INITIALLY DEFERRED
) STRICT;

CREATE TABLE theme_versions(
  id TEXT PRIMARY KEY,
  theme_id TEXT NOT NULL REFERENCES themes(id),
  parent_id TEXT,
  ordinal INTEGER NOT NULL CHECK(ordinal>=1),
  manifest_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  ranker_sha256 TEXT REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  UNIQUE(theme_id,id),
  UNIQUE(theme_id,ordinal),
  FOREIGN KEY(theme_id,parent_id) REFERENCES theme_versions(theme_id,id)
) STRICT;

CREATE TABLE projects(
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 160),
  theme_id TEXT NOT NULL,
  theme_version_id TEXT NOT NULL,
  active_reference_selection_version_id TEXT,
  project_revision INTEGER NOT NULL CHECK(project_revision>=0),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  FOREIGN KEY(theme_id,theme_version_id) REFERENCES theme_versions(theme_id,id),
  FOREIGN KEY(id,active_reference_selection_version_id)
    REFERENCES reference_selection_versions(project_id,id)
    DEFERRABLE INITIALLY DEFERRED
) STRICT;

CREATE TABLE source_assets(
  id TEXT PRIMARY KEY,
  source_sha256 TEXT NOT NULL CHECK(length(source_sha256)=64 AND source_sha256 NOT GLOB '*[^0-9a-f]*'),
  media_kind TEXT NOT NULL CHECK(media_kind IN ('still','video')),
  byte_length INTEGER NOT NULL CHECK(byte_length>=0),
  probe_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL
) STRICT;

CREATE TABLE source_locations(
  id TEXT PRIMARY KEY,
  source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
  locator_kind TEXT NOT NULL CHECK(locator_kind IN ('external_bookmark','managed')),
  bookmark BLOB,
  managed_relative_path TEXT,
  verified_sha256 TEXT NOT NULL,
  last_verified_at TEXT NOT NULL,
  CHECK((locator_kind='external_bookmark' AND bookmark IS NOT NULL AND managed_relative_path IS NULL)
     OR (locator_kind='managed' AND bookmark IS NULL AND managed_relative_path IS NOT NULL))
) STRICT;

CREATE TABLE reference_asset_members(
  project_id TEXT NOT NULL REFERENCES projects(id),
  source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
  imported_at TEXT NOT NULL,
  PRIMARY KEY(project_id,source_asset_id)
) STRICT;

CREATE TABLE reference_selection_versions(
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  parent_id TEXT,
  manifest_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  UNIQUE(project_id,id),
  FOREIGN KEY(project_id,parent_id)
    REFERENCES reference_selection_versions(project_id,id)
) STRICT;

CREATE TABLE reference_selection_members(
  selection_version_id TEXT NOT NULL,
  project_id TEXT NOT NULL,
  reference_id TEXT NOT NULL,
  source_asset_id TEXT NOT NULL,
  PRIMARY KEY(selection_version_id,reference_id),
  FOREIGN KEY(project_id,selection_version_id)
    REFERENCES reference_selection_versions(project_id,id),
  FOREIGN KEY(project_id,source_asset_id)
    REFERENCES reference_asset_members(project_id,source_asset_id)
) STRICT;

CREATE TABLE clip_instances(
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
  current_mapping_version_id TEXT,
  working_grade_version_id TEXT,
  accepted_grade_version_id TEXT,
  accepted_feedback_id TEXT,
  created_at TEXT NOT NULL,
  UNIQUE(project_id,id),
  FOREIGN KEY(id,current_mapping_version_id) REFERENCES clip_mapping_versions(clip_instance_id,id)
    DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY(id,working_grade_version_id) REFERENCES grade_versions(clip_instance_id,id)
    DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY(id,accepted_grade_version_id) REFERENCES grade_versions(clip_instance_id,id)
    DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY(accepted_feedback_id) REFERENCES feedback_events(id)
    DEFERRABLE INITIALLY DEFERRED,
  CHECK((accepted_grade_version_id IS NULL)=(accepted_feedback_id IS NULL))
) STRICT;

CREATE TABLE clip_mapping_versions(
  id TEXT PRIMARY KEY,
  clip_instance_id TEXT NOT NULL REFERENCES clip_instances(id),
  source_start_ticks INTEGER NOT NULL,
  source_end_ticks INTEGER NOT NULL,
  source_timescale INTEGER NOT NULL CHECK(source_timescale BETWEEN 1 AND 2147483647),
  mapping_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  UNIQUE(clip_instance_id,id),
  CHECK(source_start_ticks<source_end_ticks)
) STRICT;

CREATE TABLE shots(
  id TEXT PRIMARY KEY,
  source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
  start_ticks INTEGER NOT NULL,
  end_ticks INTEGER NOT NULL,
  timescale INTEGER NOT NULL CHECK(timescale BETWEEN 1 AND 2147483647),
  segmentation_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  CHECK(start_ticks<end_ticks)
) STRICT;

CREATE TABLE mask_tracks(
  id TEXT PRIMARY KEY,
  source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
  shot_id TEXT NOT NULL REFERENCES shots(id),
  created_at TEXT NOT NULL
) STRICT;

CREATE TABLE mask_revisions(
  id TEXT PRIMARY KEY,
  mask_track_id TEXT NOT NULL REFERENCES mask_tracks(id),
  manifest_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  start_ticks INTEGER NOT NULL,
  end_ticks INTEGER NOT NULL,
  timescale INTEGER NOT NULL CHECK(timescale BETWEEN 1 AND 2147483647),
  created_at TEXT NOT NULL,
  CHECK(start_ticks<end_ticks),
  UNIQUE(mask_track_id,id),
  UNIQUE(mask_track_id,manifest_sha256)
) STRICT;

CREATE TABLE regions(
  id TEXT PRIMARY KEY,
  clip_instance_id TEXT NOT NULL REFERENCES clip_instances(id),
  mask_track_id TEXT NOT NULL REFERENCES mask_tracks(id),
  label TEXT NOT NULL CHECK(length(label) BETWEEN 1 AND 120)
) STRICT;

CREATE TABLE grade_versions(
  id TEXT PRIMARY KEY,
  clip_instance_id TEXT NOT NULL REFERENCES clip_instances(id),
  source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
  clip_mapping_version_id TEXT NOT NULL,
  parent_id TEXT,
  theme_id TEXT NOT NULL,
  theme_version_id TEXT NOT NULL,
  recipe_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  provenance_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  technical_fingerprint TEXT NOT NULL CHECK(length(technical_fingerprint)=64),
  engine_version TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE(clip_instance_id,id),
  FOREIGN KEY(clip_instance_id,clip_mapping_version_id)
    REFERENCES clip_mapping_versions(clip_instance_id,id),
  FOREIGN KEY(clip_instance_id,parent_id) REFERENCES grade_versions(clip_instance_id,id),
  FOREIGN KEY(theme_id,theme_version_id) REFERENCES theme_versions(theme_id,id)
) STRICT;

CREATE TABLE feedback_events(
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL CHECK(kind IN (
    'user_utterance','candidate_selected','candidate_rejected','pairwise_judgment',
    'grade_approved','theme_rule_confirmed','feedback_revoked')),
  actor TEXT NOT NULL CHECK(actor IN ('user','planner','system')),
  explicit INTEGER NOT NULL CHECK(explicit IN (0,1)),
  scope TEXT NOT NULL CHECK(scope IN ('region','shot','project','theme')),
  project_id TEXT REFERENCES projects(id),
  theme_id TEXT NOT NULL,
  theme_version_id TEXT NOT NULL,
  clip_instance_id TEXT REFERENCES clip_instances(id),
  shot_id TEXT REFERENCES shots(id),
  region_id TEXT REFERENCES regions(id),
  grade_version_id TEXT REFERENCES grade_versions(id),
  start_ticks INTEGER,
  end_ticks INTEGER,
  timescale INTEGER,
  payload_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  UNIQUE(theme_id,id),
  FOREIGN KEY(theme_id,theme_version_id) REFERENCES theme_versions(theme_id,id),
  CHECK((start_ticks IS NULL AND end_ticks IS NULL AND timescale IS NULL)
     OR (start_ticks IS NOT NULL AND end_ticks IS NOT NULL
       AND timescale IS NOT NULL AND timescale BETWEEN 1 AND 2147483647 AND start_ticks<end_ticks)),
  CHECK(project_id IS NOT NULL OR scope='theme'),
  CHECK(scope!='region' OR (region_id IS NOT NULL AND clip_instance_id IS NOT NULL AND start_ticks IS NOT NULL)),
  CHECK(scope!='shot' OR (shot_id IS NOT NULL AND clip_instance_id IS NOT NULL AND start_ticks IS NOT NULL)),
  CHECK(scope NOT IN ('project','theme') OR (region_id IS NULL AND shot_id IS NULL))
) STRICT;

CREATE TABLE comparisons(
  feedback_event_id TEXT PRIMARY KEY REFERENCES feedback_events(id),
  left_grade_version_id TEXT NOT NULL REFERENCES grade_versions(id),
  right_grade_version_id TEXT NOT NULL REFERENCES grade_versions(id),
  choice TEXT NOT NULL CHECK(choice IN ('left','right','tie','neither')),
  comparison_domain TEXT NOT NULL CHECK(comparison_domain IN ('whole_frame','region')),
  technical_fingerprint TEXT NOT NULL,
  presentation_order_seed INTEGER NOT NULL,
  CHECK(left_grade_version_id<>right_grade_version_id)
) STRICT;

CREATE TABLE feedback_revocations(
  revocation_event_id TEXT PRIMARY KEY REFERENCES feedback_events(id),
  target_event_id TEXT NOT NULL REFERENCES feedback_events(id),
  CHECK(revocation_event_id<>target_event_id)
) STRICT;

CREATE TABLE approved_examples(
  id TEXT PRIMARY KEY,
  theme_id TEXT NOT NULL REFERENCES themes(id),
  approval_event_id TEXT NOT NULL UNIQUE,
  grade_version_id TEXT NOT NULL REFERENCES grade_versions(id),
  source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
  source_preview_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  result_preview_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  descriptor_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  UNIQUE(theme_id,id),
  FOREIGN KEY(theme_id,approval_event_id) REFERENCES feedback_events(theme_id,id)
) STRICT;

CREATE TABLE theme_example_members(
  theme_id TEXT NOT NULL,
  theme_version_id TEXT NOT NULL,
  approved_example_id TEXT NOT NULL,
  PRIMARY KEY(theme_version_id,approved_example_id),
  FOREIGN KEY(theme_id,theme_version_id) REFERENCES theme_versions(theme_id,id),
  FOREIGN KEY(theme_id,approved_example_id) REFERENCES approved_examples(theme_id,id)
) STRICT;

CREATE TABLE theme_feedback_members(
  theme_id TEXT NOT NULL,
  theme_version_id TEXT NOT NULL,
  feedback_event_id TEXT NOT NULL,
  PRIMARY KEY(theme_version_id,feedback_event_id),
  FOREIGN KEY(theme_id,theme_version_id) REFERENCES theme_versions(theme_id,id),
  FOREIGN KEY(theme_id,feedback_event_id) REFERENCES feedback_events(theme_id,id)
) STRICT;

CREATE TABLE theme_rules(
  id TEXT PRIMARY KEY,
  theme_id TEXT NOT NULL,
  confirmation_event_id TEXT NOT NULL,
  rule_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  UNIQUE(theme_id,id),
  FOREIGN KEY(theme_id,confirmation_event_id) REFERENCES feedback_events(theme_id,id)
) STRICT;

CREATE TABLE theme_rule_members(
  theme_id TEXT NOT NULL,
  theme_version_id TEXT NOT NULL,
  rule_id TEXT NOT NULL,
  PRIMARY KEY(theme_version_id,rule_id),
  FOREIGN KEY(theme_id,theme_version_id) REFERENCES theme_versions(theme_id,id),
  FOREIGN KEY(theme_id,rule_id) REFERENCES theme_rules(theme_id,id)
) STRICT;

CREATE TABLE preference_models(
  id TEXT PRIMARY KEY,
  theme_id TEXT NOT NULL,
  training_theme_version_id TEXT NOT NULL,
  algorithm_id TEXT NOT NULL,
  artifact_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  evaluation_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  result_status TEXT NOT NULL CHECK(result_status IN ('validated','rejected','insufficient_evidence')),
  seed INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY(theme_id,training_theme_version_id) REFERENCES theme_versions(theme_id,id)
) STRICT;

CREATE TABLE planner_contexts(
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  project_revision INTEGER NOT NULL CHECK(project_revision>=0),
  base_grade_version_id TEXT NOT NULL REFERENCES grade_versions(id),
  theme_id TEXT NOT NULL,
  theme_version_id TEXT NOT NULL,
  manifest_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  FOREIGN KEY(theme_id,theme_version_id) REFERENCES theme_versions(theme_id,id)
) STRICT;

CREATE TABLE grade_proposals(
  id TEXT PRIMARY KEY,
  context_id TEXT NOT NULL REFERENCES planner_contexts(id),
  project_id TEXT NOT NULL REFERENCES projects(id),
  manifest_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL
) STRICT;

CREATE TABLE proposal_candidates(
  proposal_id TEXT NOT NULL REFERENCES grade_proposals(id),
  candidate_id TEXT NOT NULL,
  grade_version_id TEXT NOT NULL UNIQUE REFERENCES grade_versions(id),
  PRIMARY KEY(proposal_id,candidate_id)
) STRICT;

CREATE TABLE jobs(
  id TEXT PRIMARY KEY,
  project_id TEXT REFERENCES projects(id),
  context_id TEXT REFERENCES planner_contexts(id),
  method TEXT NOT NULL,
  state TEXT NOT NULL,
  latest_attempt_id TEXT,
  input_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  output_sha256 TEXT REFERENCES blob_records(sha256),
  cancel_requested INTEGER NOT NULL DEFAULT 0 CHECK(cancel_requested IN (0,1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  FOREIGN KEY(latest_attempt_id) REFERENCES job_attempts(id) DEFERRABLE INITIALLY DEFERRED
) STRICT;

CREATE TABLE job_attempts(
  id TEXT PRIMARY KEY,
  job_id TEXT NOT NULL REFERENCES jobs(id),
  attempt_number INTEGER NOT NULL CHECK(attempt_number>=1),
  rpc_request_id TEXT,
  state TEXT NOT NULL,
  output_sha256 TEXT REFERENCES blob_records(sha256),
  error_sha256 TEXT REFERENCES blob_records(sha256),
  started_at TEXT,
  finished_at TEXT,
  UNIQUE(job_id,attempt_number)
) STRICT;

CREATE TABLE job_events(
  id TEXT PRIMARY KEY,
  job_id TEXT NOT NULL REFERENCES jobs(id),
  sequence_number INTEGER NOT NULL CHECK(sequence_number>=1),
  event_type TEXT NOT NULL,
  payload_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  UNIQUE(job_id,sequence_number)
) STRICT;

CREATE TABLE command_results(
  command_id TEXT PRIMARY KEY,
  command_sha256 TEXT NOT NULL,
  command_type TEXT NOT NULL,
  project_id TEXT REFERENCES projects(id),
  before_revision INTEGER CHECK(before_revision>=0),
  after_revision INTEGER,
  theme_id TEXT REFERENCES themes(id),
  before_theme_version_id TEXT REFERENCES theme_versions(id),
  after_theme_version_id TEXT REFERENCES theme_versions(id),
  result_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  committed_at TEXT NOT NULL,
  CHECK((project_id IS NOT NULL AND before_revision IS NOT NULL AND after_revision IS NOT NULL AND after_revision>=before_revision)
     OR (project_id IS NULL AND before_revision IS NULL AND after_revision IS NULL
       AND theme_id IS NOT NULL AND after_theme_version_id IS NOT NULL))
) STRICT;

CREATE TABLE project_events(
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  project_revision INTEGER NOT NULL CHECK(project_revision>=1),
  event_type TEXT NOT NULL,
  payload_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  semantic_change INTEGER NOT NULL CHECK(semantic_change IN (0,1))
) STRICT;

CREATE TABLE workflow_macros(
  id TEXT PRIMARY KEY,
  macro_type TEXT NOT NULL CHECK(macro_type='add_to_theme'),
  project_id TEXT REFERENCES projects(id),
  theme_id TEXT NOT NULL REFERENCES themes(id),
  source_grade_version_id TEXT REFERENCES grade_versions(id),
  state TEXT NOT NULL CHECK(state IN ('running','pending_adoption','pending_predecessor','succeeded','failed')),
  next_step INTEGER NOT NULL CHECK(next_step BETWEEN 1 AND 6),
  manifest_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
) STRICT;

CREATE TABLE workflow_macro_steps(
  macro_id TEXT NOT NULL REFERENCES workflow_macros(id),
  step_number INTEGER NOT NULL CHECK(step_number BETWEEN 1 AND 5),
  command_id TEXT NOT NULL UNIQUE REFERENCES command_results(command_id),
  result_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  PRIMARY KEY(macro_id,step_number)
) STRICT;

CREATE TABLE blob_edges(
  parent_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  child_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
  role TEXT NOT NULL,
  PRIMARY KEY(parent_sha256,child_sha256,role),
  CHECK(parent_sha256<>child_sha256)
) STRICT;

CREATE UNIQUE INDEX project_semantic_revision ON project_events(project_id,project_revision) WHERE semantic_change=1;
CREATE INDEX feedback_by_theme ON feedback_events(theme_id,created_at,id);
CREATE INDEX clips_by_project ON clip_instances(project_id,id);
CREATE INDEX grades_by_clip ON grade_versions(clip_instance_id,created_at,id);
CREATE INDEX shots_by_asset ON shots(source_asset_id,start_ticks,end_ticks);
CREATE INDEX contexts_by_project ON planner_contexts(project_id,project_revision);
CREATE INDEX jobs_by_state ON jobs(state,updated_at,id);
CREATE INDEX examples_by_theme ON approved_examples(theme_id,id);
CREATE TRIGGER job_attempts_terminal_no_update
BEFORE UPDATE ON job_attempts
WHEN OLD.state IN ('succeeded','failed','cancelled','interrupted','stale')
BEGIN SELECT RAISE(ABORT,'IMMUTABLE_TERMINAL_ATTEMPT'); END;
CREATE TRIGGER job_attempts_terminal_no_delete
BEFORE DELETE ON job_attempts
WHEN OLD.state IN ('succeeded','failed','cancelled','interrupted','stale')
BEGIN SELECT RAISE(ABORT,'IMMUTABLE_TERMINAL_ATTEMPT'); END;
PRAGMA user_version=1;
~~~

Job and attempt state values and transitions are validated from 13. Terminal attempt rows reject further UPDATE/DELETE through triggers whose WHEN condition matches succeeded, failed, cancelled, interrupted or stale; a retry creates a new attempt ID and updates jobs.latest_attempt_id. An interrupted old attempt is never rewritten to running. Ordinary job rows may change their latest-attempt pointer. Theme-only feedback/commands have project_id and project revisions null, and use an expected theme-version guard; project scopes still require project_id. CreateTheme has expected_theme_version_id=null and may have a null before_theme_version_id. Version activations require a nonnull expected predecessor. RenameTheme/ArchiveTheme instead require expected_theme_metadata_revision and CAS metadata_revision; they preserve the active version. Add-to-theme macros retain immutable per-step receipts and mutable progress in workflow_macros; no step rolls back earlier successful evidence. DuplicateTheme mode=rules_only creates fresh IDs and explicit copied-from provenance in one transaction; it copies no example/ranker/history memberships.  This DDL deliberately avoids a second independently maintained state enum. Relational checks which span tables are mandatory coordinator validators: a clip and grade share a source, mask tracks belong to the same source/shot, scope targets belong to the project, approvals are explicit user events, example membership is backed by theme-scoped approval, and baseline locks point to valid ancestors. All are covered by 19.

### 4. Immutable rows and query discipline

Install BEFORE UPDATE and BEFORE DELETE triggers for: theme_versions, source_assets, reference_asset_members, reference_selection_versions, reference_selection_members, clip_mapping_versions, shots, mask_tracks, mask_revisions, grade_versions, feedback_events, comparisons, feedback_revocations, approved_examples, theme_example_members, theme_feedback_members, theme_rules, theme_rule_members, preference_models, planner_contexts, grade_proposals, proposal_candidates, job_events, command_results, project_events, workflow_macro_steps and blob_edges.

The exact trigger template is:

~~~sql
CREATE TRIGGER grade_versions_no_update
BEFORE UPDATE ON grade_versions
BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
CREATE TRIGGER grade_versions_no_delete
BEFORE DELETE ON grade_versions
BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
~~~

Generate the same two triggers using each literal table name listed above. This is a deterministic migration step, not a runtime string assembled from user input. Physical purge operates through a separate, exclusive maintenance migration after an explicit project deletion/export-retention decision; normal commands never disable these triggers.

Query examples MUST join theme-version membership before ordering by distance. Loading all examples into Python then applying a theme predicate is prohibited. The worker receives only the approved example IDs/blobs in the frozen request.

### 5. Atomic artifact installation and commands

Canonical storage layout is objects/sha256/aa/bb/<64-character-digest>, where aa and bb are the first four hex characters. Extensions are absent. Type and length come from blob_records and validated manifests. Original media may remain external; its full SHA-256 and bookmark are retained. Relinking requires a full byte hash match, not a filename or modification-time match.

For every mutation:

1. Validate command schema and compute its canonical command digest.
2. Look up command_results. Identical command ID/digest returns its saved result; different digest returns E_CONFLICT/IDEMPOTENCY_MISMATCH.
3. Produce blobs in a coordinator-owned staging directory on the destination volume.
4. Verify lengths, hashes, media types, recipe invariants and all transitive references. Reject symlinks, absolute paths, traversal and files outside the authorized job root.
5. Flush each temporary file, atomically rename it into its digest path, and flush the destination directory. If a digest already exists, verify its size/hash and reuse it; do not overwrite conflicting bytes.
6. BEGIN IMMEDIATE, recheck expected_project_revision and base pins, insert blob_records and edges, insert immutable entities, update permitted pointers, increment an affected semantic project revision once, or preserve it for nonsemantic append-only writes; CAS the theme's current_version_id for a theme-only activation. Append required project_events with semantic_change=1 for a semantic increment or semantic_change=0 for append-only provenance such as mask review; append command_results for every command, then COMMIT.
7. Notify UI only after commit. Remove expendable staging files.

Installing blobs before metadata may leave harmless orphans after a crash. Committing metadata before durable files is forbidden because it would leave broken references. A full disk error before commit returns E_IO/DISK_FULL and leaves prior state active. A crash after commit but before acknowledgement is recovered through command idempotency. MaterializeProposalCandidates creates all candidate GradeVersions and mappings atomically, keeps active/accepted pointers unchanged and stores a receipt with equal before/after project revisions. ApplyGradeProposal activates an existing mapped grade; it does not allocate another grade. Non-user-utterance feedback, job/progress history, export enqueue/cancel and provenance writes also preserve semantic revision unless their command explicitly changes active state.

The saved command result records generated entity IDs. Retrying a timed-out command must not allocate a second GradeVersion or feedback event.

### 6. Recovery, integrity and garbage collection

At startup, run quick_check and foreign_key_check before enabling writes. Recover interrupted jobs according to 13; an inference result is not automatically applied after restart. Resume exports only if their context and partial-output contract remain valid.

The integrity verifier walks all current and historical retained recipe/theme manifests, checks registered blob edges, parses every recipe, validates ancestor DAGs and verifies the full hash of required blobs before use. A corrupt/missing object produces E_IO/ARTIFACT_CORRUPT or ARTIFACT_MISSING. Do not substitute the newest mask, profile or engine.

Garbage collection is mark-and-sweep. Roots include managed original media hashes, all retained immutable version manifests, all ReferenceSelectionVersion manifests and imported ReferenceAssetMember media identities, approved-example derivatives, feedback payloads, command results, active/recoverable job inputs and explicit bundle snapshots. Reference assets do not require a ClipInstance to remain retained. Every selection manifest has blob_edges to its preview, interpretation and FrameIndex artifacts; external original locators remain verified through SourceLocation. Follow blob_edges recursively. Preview-cache entries that have no durable root are evictable. Orphan staged/installed blobs younger than 24 hours are retained to avoid racing a writer. Garbage collection takes the serialized writer maintenance lock and never runs while a blob installation transaction is active.

Copying only the database file while WAL is active is not a valid backup. Use SQLite's online backup API from a consistent read snapshot, then copy the closure of its referenced blobs. Verify the snapshot and manifest before calling the backup complete.

### 7. Migration policy

Each migration has a monotonically increasing integer, source/target schema versions, migration script digest, required application version and verification queries. Migration 1 is the DDL above plus immutable triggers. Migrations run exclusively after a verified backup, inside a transaction when SQLite permits; an incompatible file transformation is staged first and committed only after all references are ready.

Unknown higher user_version opens read-only with an explanatory error, not an attempted downgrade. Unknown schema_version in a recipe prevents rendering that recipe until its compatible engine is available. Adding optional UI metadata may not alter recipe hashes. Changing parameter semantics, time mapping or profile mathematics requires the ADR/migration/replay procedure in 02.

Migration tests restore a prior database fixture, apply the migration, verify all hashes and old renders, interrupt at staging/commit boundaries, and verify recovery. The shipping app must retain required tg-color-1 rendering semantics or explicitly produce a reviewed new GradeVersion.

### 8. Portable project bundles

A ThemeGrade bundle is a directory or ZIP package with extension .themegrade. Its required entries are manifest.json, entities.json, objects/sha256/... and checksums.json. Do not export the live SQLite file. entities.json is a schema-validated collection of portable entity records without Keychain references, bookmarks, absolute paths or transient jobs. It includes reference asset memberships, retained selection versions/members and the active selection pointer, even if those assets have no ClipInstance; apply the same linked/include_sources policy to reference originals.

manifest.json contains bundle_id, schema_version, created_at, project_id, pinned theme/version, selected clip IDs, required engine versions, media_policy and sorted object digests. media_policy is linked or include_sources. For linked bundles, list missing external originals by asset ID, content digest, byte length and a user-visible base filename; importing asks for a locator matching the hash. For include_sources, include authorized original bytes with their hashes. The export UI states size and which media is included.

ZIP entry paths must be normalized relative POSIX paths, with no absolute prefixes, dot-dot segments, backslashes, duplicate entries, symlinks or case-colliding names. Limit declared uncompressed bytes to the user's explicit export/import limit, default 50 GiB, and reject implausible compression ratios over 1000:1. Import stages and validates all objects before creating a new local project transaction.

Existing immutable IDs are reused only when their full canonical records match. An ID collision with different bytes returns E_CONFLICT/BUNDLE_ID_COLLISION; do not silently overwrite or remap opaque references. A separate “Import as copy” command may deterministically generate a complete new ID map and rewrite every internal reference, then validate/hashes everything as a new project.

Bundle creation pins a read snapshot. Editing the project during export does not change the bundle's version. A bundle is considered available only after its complete manifest closure verifies and the final temporary path is atomically renamed.

### 9. ExportSnapshotV1 serialization

Document 10 owns media semantics and resolved encoding settings; 13 owns EnqueueExport. The snapshot itself is immutable canonical JSON in the content store and is the export job's input artifact. The following self-contained schema is normative for schemas/export-snapshot-v1.schema.json:

~~~json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "ExportSnapshotV1",
  "type": "object",
  "additionalProperties": false,
  "required": [
    "schema_version",
    "export_id",
    "project_id",
    "project_revision",
    "grade_bindings",
    "source_bindings",
    "timeline_mapping",
    "dependency_digests",
    "output_preset_id",
    "output_profile_id",
    "output_conversion_plan_digest",
    "encoding_settings_digest",
    "timing_mode",
    "frame_rate",
    "audio_policy",
    "handle_duration",
    "encoder_capability_id",
    "destination_token"
  ],
  "properties": {
    "schema_version": {
      "const": "1.0.0"
    },
    "export_id": {
      "$ref": "#/$defs/EntityId"
    },
    "project_id": {
      "$ref": "#/$defs/EntityId"
    },
    "project_revision": {
      "$ref": "#/$defs/Revision"
    },
    "grade_bindings": {
      "type": "array",
      "minItems": 1,
      "items": {
        "$ref": "#/$defs/GradeBinding"
      }
    },
    "source_bindings": {
      "type": "array",
      "minItems": 1,
      "items": {
        "$ref": "#/$defs/SourceBinding"
      }
    },
    "timeline_mapping": {
      "type": "array",
      "minItems": 1,
      "items": {
        "$ref": "#/$defs/TimelineBinding"
      }
    },
    "dependency_digests": {
      "type": "array",
      "minItems": 1,
      "uniqueItems": true,
      "items": {
        "$ref": "#/$defs/Digest"
      }
    },
    "output_preset_id": {
      "enum": [
        "still_png16_srgb",
        "still_jpeg_srgb",
        "master_prores422hq_709",
        "review_h264_709",
        "lut_cube_global",
        "editor_prores_replacements"
      ]
    },
    "output_profile_id": {
      "enum": [
        "srgb_display_v1",
        "rec709_bt1886_zero_black_v1"
      ]
    },
    "output_conversion_plan_digest": {
      "anyOf": [
        {
          "$ref": "#/$defs/Digest"
        },
        {
          "type": "null"
        }
      ]
    },
    "encoding_settings_digest": {
      "$ref": "#/$defs/Digest"
    },
    "timing_mode": {
      "enum": [
        "preserve_source_timing",
        "cfr_sample_hold"
      ]
    },
    "frame_rate": {
      "anyOf": [
        {
          "$ref": "#/$defs/FrameRate"
        },
        {
          "type": "null"
        }
      ]
    },
    "audio_policy": {
      "enum": [
        "preserve_programme",
        "omit"
      ]
    },
    "handle_duration": {
      "$ref": "#/$defs/RationalTime"
    },
    "encoder_capability_id": {
      "$ref": "#/$defs/EntityId"
    },
    "destination_token": {
      "$ref": "#/$defs/EntityId"
    }
  },
  "$defs": {
    "EntityId": {
      "type": "string",
      "pattern": "^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"
    },
    "Digest": {
      "type": "string",
      "pattern": "^[0-9a-f]{64}$"
    },
    "Revision": {
      "type": "string",
      "pattern": "^(0|[1-9][0-9]*)$"
    },
    "RationalTime": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "ticks",
        "timescale"
      ],
      "properties": {
        "ticks": {
          "type": "string",
          "pattern": "^(0|-?[1-9][0-9]*)$"
        },
        "timescale": {
          "type": "integer",
          "minimum": 1,
          "maximum": 2147483647
        }
      }
    },
    "FrameRate": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "numerator",
        "denominator"
      ],
      "properties": {
        "numerator": {
          "type": "integer",
          "minimum": 1,
          "maximum": 2147483647
        },
        "denominator": {
          "type": "integer",
          "minimum": 1,
          "maximum": 2147483647
        }
      }
    },
    "GradeBinding": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "clip_instance_id",
        "grade_version_id",
        "recipe_digest"
      ],
      "properties": {
        "clip_instance_id": {
          "$ref": "#/$defs/EntityId"
        },
        "grade_version_id": {
          "$ref": "#/$defs/EntityId"
        },
        "recipe_digest": {
          "$ref": "#/$defs/Digest"
        }
      }
    },
    "SourceBinding": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "source_asset_id",
        "source_digest",
        "interpretation_digest",
        "frame_index_digest"
      ],
      "properties": {
        "source_asset_id": {
          "$ref": "#/$defs/EntityId"
        },
        "source_digest": {
          "$ref": "#/$defs/Digest"
        },
        "interpretation_digest": {
          "$ref": "#/$defs/Digest"
        },
        "frame_index_digest": {
          "anyOf": [
            {
              "$ref": "#/$defs/Digest"
            },
            {
              "type": "null"
            }
          ]
        }
      }
    },
    "TimelineBinding": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "clip_instance_id",
        "clip_mapping_version_id",
        "mapping_digest"
      ],
      "properties": {
        "clip_instance_id": {
          "$ref": "#/$defs/EntityId"
        },
        "clip_mapping_version_id": {
          "$ref": "#/$defs/EntityId"
        },
        "mapping_digest": {
          "$ref": "#/$defs/Digest"
        }
      }
    }
  }
}
~~~

Additional semantic checks are mandatory. Revision/ticks must fit int64; handle_duration is nonnegative and zero for a finished master. Grade and timeline bindings are unique per clip occurrence, have identical clip sets, and resolve to the same immutable source/mapping/recipe provenance. timeline_mapping order is the intended timeline order; its immutable mapping blobs preserve exact positions, ranges and any supported gaps. Source bindings are unique per source asset and cover every bound clip. frame_index_digest is null only for a still. Frame rate is required for cfr_sample_hold, absent as null for a still, and cannot be inferred from floating-point duration.

dependency_digests is lexically sorted and complete for recipes, masks, LUTs, mapping/interpretation/FrameIndex artifacts, lock baselines, resolved encoding settings, capability records and any output conversion plan. External original media is additionally verified by source_bindings; its pathname is never canonical identity. Destination tokens are native-only, pre-authorized reservations and are not passed as filesystem paths chosen by a worker. Rendering later must not consult a mutable grade pointer, newly resolved encoder default or active selection.

encoding_settings_digest binds 10's tg-encoding-1 resolved manifest, including dimensions, padding/resizing, alpha/background, codec options, audio encoding, encoder identity and capability-record digest. Its output profile/preset/capability must agree with the snapshot. audio_policy=preserve_programme preserves the selected programme and timing; the preset determines whether the final encoding is PCM or AAC. It does not permit silent downmixing or resampling.

output_conversion_plan_digest is null only when each bound recipe's output profile matches the export profile. Otherwise it binds a manifest with exactly schema_version, conversion_id=tg-export-linear-profile-1, engine_version=tg-color-1, working_space_id=linear_rec709_d65, output_profile_id and clip_profiles. Each clip_profiles entry has clip_instance_id, recipe_digest and recipe_output_profile_id; it covers every bound clip in timeline order. Execute the saved recipe through its final clamped working-linear stage, then apply the explicitly selected export encoding once. Never relabel or double-encode previously encoded pixels. The plan changes export interpretation only and cannot rewrite saved GradeVersions.

### 10. Machine-readable artifacts to extract

The implementation must produce common-v1.schema.json, feedback-event-v1.schema.json, theme-version-v1.schema.json, approved-example-v1.schema.json, grade-version-v1.schema.json, artifact-ref-v1.schema.json, reference-selection-v1.schema.json, export-snapshot-v1.schema.json and bundle-manifest-v1.schema.json. Use the exact field/type tables here and semantic constraints in their owning documents. All foreign IDs have the common UUID regex; all digests have ^[0-9a-f]{64}$; all timestamps have a strict parser in addition to format.

09's SQL block must be extracted verbatim as migrations/0001.sql, followed by generated immutable triggers. 19 defines fixture generation and relational checks. A schema extractor must distinguish normative JSON schema/example blocks from illustrative transport text; never treat prose or an absent media file as executable data.

References: SQLite WAL and release guidance [S38, https://www.sqlite.org/wal.html]; canonical JSON [S40, https://www.rfc-editor.org/rfc/rfc8785]; UUIDv7 [S41, https://www.rfc-editor.org/rfc/rfc9562]; timestamps [S42, https://www.rfc-editor.org/rfc/rfc3339]; JSON Schema [S43, https://json-schema.org/draft/2020-12].

---

# Document 10

## ThemeGrade — Media Ingest, Decode, Export and Handoff

Version: 1.0.0-spec. Normative for the macOS 14+ Apple Silicon baseline. No encoder, decoder or performance result has been verified by writing this specification.

### 1. Service ownership and invariants

Native MediaService owns file access, probing, frame indexing, decode, orientation, audio handling and encoding. ExportCoordinator owns frozen export snapshots, preflight and atomic publication. Python analysis receives bounded authorized derivatives; it does not open arbitrary source paths, write the canonical database or encode the final deliverable.

The original file is immutable. Every derivative records the original digest and the transformations used to create it. A source file that changes after import is a different asset and causes E_STALE_CONTEXT for pending jobs. A source bookmark failing to resolve causes E_IO and a relink request; it never causes the app to select a same-named file automatically.

Codec recognition and colour-profile support are separate checks. A file can decode successfully while containing an unsupported colour interpretation. Conversely, known SDR colour tags do not establish that the codec or channel layout is supported.

### 2. Initial support matrix

“Required” means the implementation must ship and pass the fixture before that phase completes. It is not a claim that every file with that extension is valid.

| Media | Container / encoding | Phase and requirement | Additional constraints |
|---|---|---|---|
| Still | PNG, 8-bit or 16-bit RGB/RGBA | P1 required | Tagged sRGB; orientation normalized; no animation |
| Still | JPEG, 8-bit RGB | P1 required | Tagged sRGB, or explicit recorded sRGB declaration; no CMYK/YCCK |
| Still | TIFF, uncompressed or LZW, 8/16-bit RGB/RGBA | P1 required | Single image; tagged sRGB; no unusual extra channels |
| Video | MOV/MP4, H.264 8-bit 4:2:0 | P2 required | Progressive SDR Rec.709, explicit range/matrix handling |
| Video | MOV/MP4, HEVC Main/Main10 4:2:0 | P2 capability-gated | SDR only; successful local decode fixture and capability probe |
| Video | MOV, ProRes 422 / 422 HQ | P2 required | SDR Rec.709; decode precision retained |
| Audio | Embedded AAC-LC or PCM | P2 required | One mono/stereo programme; 44.1 or 48 kHz |
| Reference still | Same supported still formats | P1 required | Reference profile recorded separately from source |
| Reference video | Same supported video formats | P2 required | Explicit representative frame selection |
| LUT | Single .cube 3D table | P1 required | Exact domain, sizes and limits in 05 |

HEIC/HEIF, animated images, RAW, ProRes RAW, ProRes 4444/alpha video, MXF, interlaced sources, multiview media, embedded Dolby Vision, PQ, HLG, unknown Log and multichannel/surround audio are outside v1.0. A future validated adapter may add them without changing the renderer's existing profile meanings. The UI must distinguish “unsupported by ThemeGrade v1” from “invalid file.”

Required resource ceilings are 100 megapixels and 32768 pixels per dimension for stills; 4096 by 2160 or 2160 by 4096 and at most 60 nominal frames/s for video; 30 minutes per source video and 60 minutes per assembled export. Projects may contain larger media as unresolved references, but cannot claim it was successfully imported for rendering. These are conservative product limits, not platform codec limits. Raising them requires memory/duration tests and a capability revision.

### 3. Probe and import

The native probe returns an immutable ImportManifest with:

- Original byte length and SHA-256.
- Actual detected container and codec identifiers, not extension alone.
- Video dimensions, clean aperture, pixel aspect, orientation/mirror transform and sample bit depth.
- Primaries, transfer, matrix coefficients, full/video range, HDR metadata and ICC profile presence/digest.
- FrameIndex digest, presentation duration, nominal rate and variable-rate flag.
- Audio codec, rate, channels, layout, priming/padding and sample duration.
- Source timecode value/rate/drop-frame flag where present.
- Decoder capability/build identifiers and the selected interpretation profile.
- Recognized technical metadata, warnings and unsupported-feature codes.

The local [camera development experiment](../docs/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs) runs before this admission boundary. It records separate hashes for camera data, development parameters and the approved SDR rendition. The latter becomes the project input. A project bundle containing that input can reproduce the saved grade independently of the camera decoder. For a newly approved camera input, the import manifest also stores a bounded `camera_development` record with original, transform, decoder build and output identities and the technical settings. Bind it to that specific asset, media kind, dimensions and video index. Reject any mismatch before publication. Normal SDR and older imports omit the field. Do not reconstruct it by matching filenames or output hashes. The project includes neither the sensor original nor the technical cube. Keep those separately for redevelopment.

ImageIO can report a default sRGB profile for a JPEG with no colour declaration. Check EXIF colour space or an embedded ICC segment before accepting it as tagged. A pending declaration is specific to the bytes examined, the destination project, the selection and the intended role.

A user declaration of an untagged source profile MUST be explicit and stored with provenance. The app can say “this file lacks colour tags”; it cannot infer a trustworthy camera transform from its appearance. Changing a declaration creates a new interpretation/version and invalidates dependent previews, descriptors, fits and masks when their pixels change.

Inspect orientation and metadata before creating thumbnails. Do not apply a camera LUT automatically because a filename includes “Log.” Do not convert unsupported HDR to SDR by clamping its decoded values into [0,1].

### 4. Decode and range conversion

#### 4.1 Platform adapter

Use ImageIO for the supported still subset and AVFoundation/VideoToolbox for video, with capabilities queried on the actual machine. The adapter must expose its output colour interpretation. Any API that implicitly performs colour conversion must be configured and tested so that the conversion occurs exactly once.

The preferred core boundary is float32 straight RGBA. A decoder may retain 10/16-bit or float buffers until this boundary. Intermediate 8-bit conversion of a 10-bit source is forbidden. The original resolution and presentation index are authoritative; a proxy is not a final export source.

#### 4.2 Explicit YCbCr convention

For an 8-bit limited-range BT.709 sample:

~~~
Yp = (Ycode - 16) / 219
Cb = (Cbcode - 128) / 224
Cr = (Crcode - 128) / 224

Rp = Yp + 1.5748*Cr
Gp = Yp - 0.1873242729306488*Cb - 0.4681242729306488*Cr
Bp = Yp + 1.8556*Cb
~~~

For n-bit limited-range integer samples, multiply the code offsets and divisors by 2**(n-8). For full-range integer samples, use Yp=Ycode/(2**n-1), Cb=(Cbcode-2**(n-1))/(2**n-1) and Cr equivalently; the neutral chroma code is exactly 2**(n-1). These are encoded RGB values, not linear light. The profile conversion in 05 follows afterwards.

The adapter must honor declared chroma siting and subsampling. A platform converter is permitted, but its colour-bar and ramp tests must meet the conformance envelope. If chroma siting is unreported and the selected decoder cannot resolve it, accept only a separately tested codec-specific convention recorded in its capability profile.

For the M03 paired 8-bit bars, quantize each range independently to the nearest code from the same in-gamut BT.709 RGB′ target. Compare the interior of each constant-colour patch before creative grading or re-encoding. For the red, green and blue channels, use absolute chroma coefficient sums `k = [1.5748, 0.1873242729306488 + 0.4681242729306488, 1.8556]`. A single-range sample must agree with the target within half a Y′ code step plus `k` times half a chroma code step, with one float32 ULP at 1.0 for output rounding. For the full/limited pair the channel bound is:

~~~text
full_bound    = 0.5/255 + k*0.5/255 + 2^-23
limited_bound = 0.5/219 + k*0.5/224 + 2^-23
paired_bound  = full_bound + limited_bound
~~~

The paired bounds are approximately 0.01084715 for red, 0.00699238 for green and 0.01202452 for blue. The interior-patch tolerance covers source code quantization and float output rounding. Codec re-encoding, patch edges with chroma interpolation and perceptual review have their own checks.

Limited-range superwhites/undershoots may generate out-of-range RGB. The bounded SDR import clamp in 05 records them; it must not quietly present them as recovered HDR headroom. Missing matrix/range metadata requires either an explicit verified interpretation or E_COLOR_PROFILE_UNKNOWN.

#### 4.3 Proxy construction

Create proxies by decoding the original, normalizing orientation, converting into working-linear RGB and applying box-area resampling. Preserve source presentation timestamps in the proxy manifest. A proxy frame retains source_asset_id, sample_index, source PTS and source interpretation digest.

Preview proxies use a longest edge of 1280 by default; analysis proxies are smaller as specified by their algorithms. Proxy material may be encoded as lossless PNG or approved intra-frame media for responsiveness, but model inputs must record any additional compression. Final rendering always returns to the original decode path.

### 5. Audio and timing

Colour grading must not change audio content, sync or channel order. The native pipeline handles audio separately and never sends it to a colour model by default.

The first master exporter decodes supported audio to PCM and writes 24-bit PCM into MOV at the source programme's 44.1 or 48 kHz rate. It retains mono/stereo layout. It does not silently normalize loudness, resample or downmix.

For trimmed ranges, map the start/end times to audio sample boundaries using exact rational arithmetic and nearest-integer rounding, ties away from zero. The manifest records each rounding displacement; it may not exceed half an audio sample at each boundary. Retain decoded encoder-priming/padding information so AAC input does not introduce a start delay. Audio is trimmed once, not both in decode and mux.

A multi-clip native timeline requires a common audio rate. Mixed-rate programmes require an explicitly selected, validated resampling adapter; until that capability exists, return E_OUT_OF_SCOPE and offer video-only output or an editor handoff retaining the original audio. Video-only export is an explicit user choice, never an automatic loss of audio.

For a source-timing export, retain its presentation timestamps and durations. A CFR conversion is a distinct job mode, cfr_sample_hold, with a recorded rational output rate. At each destination frame start select the source sample containing the mapped time. It may duplicate/drop presentation samples; it performs no motion interpolation. Audio follows the timeline clock. The user must see that a timing conversion is being made.

### 6. ExportSnapshotV1

EnqueueExport freezes a snapshot, including these required semantic fields. 09 owns the machine schema and 13 the command envelope.

| Field | Requirement |
|---|---|
| export_id / project_id / project_revision | Preallocated IDs and frozen project revision |
| grade_bindings | Each clip occurrence, immutable GradeVersion ID and recipe digest |
| source_bindings | Asset ID, source digest, interpretation and FrameIndex digest |
| timeline_mapping | Exact ordered ranges/time maps; no live references |
| dependency_digests | All masks, LUTs, lock baselines and required artifacts |
| output_preset_id | One of the tested presets below |
| encoding_settings_digest | Required digest of resolved EncodingSettingsV1 below, including dimensions and all selected options |
| output_profile_id | Matches each rendered recipe or an explicitly versioned conversion plan |
| output_conversion_plan_digest | Null when no override is needed; otherwise the validated conversion manifest digest below |
| timing_mode / frame_rate | preserve_source_timing or cfr_sample_hold; rate required for CFR |
| audio_policy | preserve_programme or explicit omit; final PCM/AAC codec is resolved by the preset/settings |
| handle_duration | Exact nonnegative Time; zero for a finished master |
| encoder_capability_id | Pinned local capability/build record |
| destination_token | Native bookmark/reservation reference, never worker-selected path |

If a finished timeline contains recipes with different output encodings, render each to working-linear and apply one declared timeline export profile. This is an explicit export conversion plan, not a mutation of saved recipes. Every clip's original recipe and chosen output transform remain in the manifest.

The conversion manifest has exactly schema_version="1.0.0", conversion_id="tg-export-linear-profile-1", engine_version="tg-color-1", working_space_id="linear_rec709_d65", output_profile_id and clip_profiles. Each clip_profiles entry has clip_instance_id, recipe_digest and recipe_output_profile_id. Render each bound recipe to final clamped working-linear RGB, then apply the selected export encoding once. Do not re-encode already encoded bytes by changing labels. The coordinator validates and hashes this plan before enqueue.

A project change after enqueue does not affect the snapshot. The UI can continue editing while the exporter reproduces the frozen version.

### 7. Required export presets

| Preset ID | Format | Image / video policy | Audio |
|---|---|---|---|
| still_png16_srgb | PNG, 16-bit RGB/RGBA | sRGB profile embedded; orientation baked; no resizing by default | None |
| still_jpeg_srgb | JPEG, quality 0.95 using the pinned ImageIO adapter | sRGB; opaque input or explicit background | None |
| master_prores422hq_709 | MOV, ProRes 422 HQ | 10-bit 4:2:2 SDR709; original or declared output dimensions | 24-bit PCM, source rate/layout |
| review_h264_709 | MP4, H.264 High, 8-bit 4:2:0 | SDR709; even dimensions; default landscape box 1920 by 1080 or portrait box 1080 by 1920 | AAC-LC 192 kbit/s stereo or 96 kbit/s mono |
| lut_cube_global | .cube + manifest | Static global transform only, rules in 05 | None |
| editor_prores_replacements | MOV files + manifest / FCPXML | Per-occurrence graded ProRes 422 HQ with handles | Preserve supported embedded programme when requested |

For review_h264_709, target video bitrate is max(4,000,000,round(width*height*fps*0.12)) bits/s, where fps is used only for encoder-rate configuration, not durable timing. The encoder may vary actual bitrate; record it. Review files are not archival colour references.

For that preset's default size, use orientation-normalized source dimensions (w,h). Choose bounding box (1920,1080) when w>=h, otherwise (1080,1920). Let scale=min(1,box_width/w,box_height/h); round each scaled dimension to the nearest positive integer, ties upward, and preserve the resulting clean aperture. Apply the explicit even-padding policy when required. Thus a vertical 9:16 reel can export at 1080 by 1920 without a landscape crop; square footage fits inside 1080 by 1080. Show the resolved dimensions/resize/padding in preflight and freeze them in EncodingSettingsV1. The preset never invents a crop or upscales a small source.

JPEG output with transparency is rejected unless the user explicitly selects a background. Composite against that background in working-linear light before encoding. Image exports initially require srgb_display_v1. A recipe with Rec.709 output can create a separately recorded sRGB export conversion plan; relabelling its encoded bytes as sRGB is forbidden.

Video presets use Rec.709 primaries, BT.709 encoded-signal metadata and BT.709 matrix coefficients. The intended display interpretation remains the gamma-2.4 profile in 05. The exporter records this distinction in its manifest. Do not carry original Log/PQ/HLG tags onto an SDR render.

#### 7.1 Integer quantization and padding

Quantize full-range image channels as floor(clamp(value,0,1)*(2**n-1)+0.5). The baseline adds no random dither. Alpha uses the same rule. A future dither mode requires a versioned deterministic seed contract.

A 4:2:0/4:2:2 encoder may require even dimensions. Never silently crop. For review output, an explicit padding option repeats the last row/column to the next even dimension and records clean aperture. Master/export dimensions must be validated before queueing.

#### 7.2 Frozen EncodingSettingsV1

Every export freezes an encoding_settings_digest, even when all preset defaults are used. The canonical manifest has exactly:

~~~
schema_version: "1.0.0"
settings_version: "tg-encoding-1"
preset_id: the chosen output_preset_id
encoder_capability_id: UUIDv7, equal to the snapshot binding
capability_record_digest: SHA-256 of the immutable native capability/build record
media_kind: "still" | "video" | "lut"
container: "png" | "jpeg" | "mov" | "mp4" | "cube_bundle"
output_profile_id: accepted output profile
content_width, content_height: positive integers, or null for LUT
encoded_width, encoded_height: positive integers, or null for LUT
clean_aperture: {x:0,y:0,width:content_width,height:content_height}, or null
resize_mode: "none" | "box_area_linear"
padding_mode: "none" | "edge_to_even"
alpha_policy: "preserve" | "opaque"
background_linear_rgb: null or three finite values in [0,1]
image_quality: for JPEG, the quality chosen in Settings at enqueue, 0.50–1.00 in steps of 0.01 (default 0.95); otherwise null
video_settings: null or VideoEncodingV1
audio_settings: null or AudioEncodingV1
platform_encoder_settings: canonical JSON object of resolved platform settings
~~~

VideoEncodingV1 has exactly codec (prores422hq or h264_high), bit_depth (10 or 8 respectively), chroma_subsampling (422 or 420), average_bitrate_bps (null for ProRes, positive integer for H.264), expected_frame_rate (positive rational numerator/denominator) and gop_frames (1 for ProRes, ceil(2*expected_frame_rate) for H.264). The actual bitrate value is frozen, not recomputed from changed UI settings.

AudioEncodingV1 has exactly codec (pcm_s24le or aac_lc), sample_rate (44100 or 48000), channels (1 or 2), channel_layout (mono or stereo consistently), bitrate_bps (null for PCM; 96000 mono or 192000 stereo for AAC), source_priming_policy="trim_source_metadata" and sample_boundary_rounding="nearest_ties_away". audio_policy=preserve_programme means preserve the supported source programme/timing through the preset-selected encoding; it does not promise an unchanged compressed bitstream. omit requires audio_settings=null.

For a LUT, dimensions/aperture are null, video/audio settings and image_quality are null, resize/padding are none, alpha_policy is opaque, background is null and platform_encoder_settings is empty. Its LUT-specific settings remain in the LUT export manifest.

Platform settings are restricted to the selected encoder capability's allowlist of JSON primitives, arrays and objects. They contain actual resolved codec/profile, colour and rate-control settings, not a live API object or an instruction to choose defaults later. The pinned capability record defines their translation to native API keys.

V1 resizing only downsizes, preserving source aspect ratio within one output pixel of rounding. content dimensions identify the requested unpadded image; encoded dimensions reflect any explicit even-edge padding. Apply grading at source resolution, then exact box-area resampling to the final clamped working-linear image, then output encoding. For alpha-bearing stills, resample premultiplied linear colour and alpha, then unassociate with the 1e-8 zero-alpha rule. Background compositing, if explicitly chosen, occurs in linear light before output encoding. Upsizing and arbitrary crops are outside baseline export.

The coordinator rejects a settings manifest that contradicts the preset, dimensions, profile, audio policy or codec capability. These settings are immutable inputs to caching, replay and output validation. The capability_record_digest is included in the export dependency closure; resolving a mutable registry ID is not sufficient. The recorded capability ID and record digest must agree with the snapshot and actual selected encoder.

### 8. Handles, repeated clips and metadata

Handles are extra source material before and after an edited range. The default editor handoff requests one second on each side, clipped to available source media. The manifest records requested and supplied handles separately. A transition requiring more than available handles is a preflight error unless the user chooses a flattened transition fallback.

Render unique media for each timeline occurrence/grade combination. Identical source files appearing in two positions with different grades must not collide by filename. Use clip-instance ID plus short recipe digest in filenames. Asset IDs and media hashes drive matching; a basename alone is insufficient.

Preserve source timecode when representable, along with reel/camera/scene/take identifiers and original source references in the handoff manifest. Generated media receives correct codec, dimensions, sample rate and output colour metadata. Keep original metadata as provenance, not as false claims about the newly encoded file.

MOV timecode needs a proper timecode track and association, not a comment string. If the selected platform writer cannot preserve the source timecode semantics, the export must disclose the limitation and retain exact source mapping in the manifest; it cannot claim a timecode-preserving handoff.

### 9. Capability discovery and local validation

At first run and after OS/app changes, MediaService constructs a capability record. The record includes machine/OS build, encoder/decoder identifiers, supported formats, hardware/software path, bit depth, alpha handling, colour-tag behaviour and test results.

A platform “supports codec” query is necessary but insufficient. Each enabled exporter must complete a short encode → decode self-test containing colour bars, a neutral ramp, a known frame counter and an audio impulse. Failed features remain disabled. A tested software fallback is permitted, but performance changes must be visible and the chosen path recorded.

Apple's M2 Pro specifications include media acceleration, and AVAssetWriter supports media writing [sources below]. Those platform facts do not establish ThemeGrade throughput, precision or every codec/profile combination.

### 10. Preflight, atomic completion and recovery

Before rendering:

1. Revalidate source/dependency hashes and file access.
2. Validate recipe/profile/codec compatibility and all requested masks' approval state.
3. Validate complete frame coverage, timing, audio layout and handles.
4. Reserve a unique output destination and estimate required disk space.
5. Confirm no destination aliases a source, existing artifact or another active export.
6. Create a temporary sibling output and manifest under a job lease.

Check cancellation between frames, audio blocks and writes. Failure/cancellation leaves the original and any previous completed export unchanged. Partial output is never announced as complete.

After encoding, close and flush the container, reopen it, validate its manifest properties and decode the first, last and selected middle frames. Verify audio duration/sync and expected file count. Compute output hashes. Atomically move the complete files/manifest into the reserved destination, then commit the completed ExportRecord. A multi-file bundle is first completed in a temporary directory and published by directory rename on the same filesystem.

A crash before publication produces an interrupted job. Resume only when a codec/container-specific checkpoint has been validated against the identical snapshot; the initial implementation restarts encoded files. Existing independently completed replacement clips may be reused by hash if their snapshots match.

### 11. Acceptance fixtures and tolerances

| Gate | Required result |
|---|---|
| M01 tagged sRGB PNG identity | Decoded/re-encoded PNG16 differs by at most one output code value per channel |
| M02 limited-range neutral | 8-bit Y=16/Cb=Cr=128 maps to black; Y=235 maps to white before encoding |
| M03 range metadata | Independently quantized full/limited BT.709 bars meet the single-range and paired interior-patch bounds in §4.2 before encoding |
| M04 10-bit pipeline | Inspect pre-encoder working buffers for the 1024-step synthetic neutral ramp; no 8-bit intermediate is introduced. Lossy codec output need not retain 1024 distinct values |
| M05 orientation | Asymmetric numbered-corner fixture is upright and unmirrored in preview/export |
| M06 CFR duration | Frame count and PTS match the frozen timeline exactly |
| M07 VFR preservation | All expected presentation intervals preserved in source-timing mode |
| M08 PCM sync | Audio impulse offset differs by no more than one audio sample after documented trim rounding |
| M09 ProRes smooth patches | Mean absolute normalized encoded-channel error <=0.003; maximum <=0.02 on declared patch interiors |
| M10 unsupported HDR | PQ/HLG/Log fixture rejected before grading, with identified profile issue |
| M11 cancel/failure | No final output publication; previous completed output and source unchanged |
| M12 two occurrences | Same source, two grades → distinct correct replacement files and references |
| M13 disk exhaustion | E_IO/E_RESOURCE_LIMIT, no completed manifest or truncated final file |
| M14 handles | Requested/supplied handles exact; source-boundary truncation recorded |
| M15 audio unsupported | Multichannel fixture rejected or explicit video-only choice; no silent downmix |

M09 measures controlled smooth fixtures, excluding the two-pixel boundary of chroma patches. It is not a quality guarantee on all footage. The separate codec benchmark must report PSNR/SSIM and human review for the chosen representative clips; colour-engine float tests remain independent of lossy-codec tests.

### 12. Sources and scope of claims

- [Apple AVAssetWriter documentation](https://developer.apple.com/documentation/avfoundation/avassetwriter) supports the native media-writer route.
- [Apple TN2310: Timecode support](https://developer.apple.com/library/archive/technotes/tn2310/_index.html) explains timecode tracks through AVAssetWriter/Reader.
- [Apple TN3104: Recording ProRes](https://developer.apple.com/documentation/technotes/tn3104-recording-video-in-apple-prores) documents ProRes writer configuration.
- [Apple M2 Pro MacBook Pro specifications](https://support.apple.com/en-gb/111340) document the hardware family; runtime gates remain mandatory.
- [Apple custom LUT documentation, S33](https://support.apple.com/en-by/guide/final-cut-pro/ver24f966423/mac) establishes the initial LUT handoff route.

All support ceilings, presets, bitrates, tolerances and phase assignments above are proposed ThemeGrade product contracts. They must be implemented and measured before being described as shipped capabilities.

---

# Document 11

## ThemeGrade — Final Cut Pro and DaVinci Resolve Integration

Version: 1.0.0-spec. P1/P2 media exchange, P4 FCPXML, P5 native effects. Normative.

### 1. Product boundary

ThemeGrade remains a standalone application with its own projects, themes, immutable grades and renderer. Final Cut Pro is the first editing partner. DaVinci Resolve is a second integration target. Neither editor is required for manual grading, theme reuse or local export.

Interoperability is delivered in layers:

| Route | Available phase | What the user receives |
|---|---|---|
| Still/video export | P1/P2 | Normal rendered files the editor can import |
| Global .cube LUT | P1 | A colour transform with explicit input/output assumptions |
| Tested FCPXML return | P4 | A duplicate timeline referencing graded replacement clips |
| FCP FxPlug effect | P5 | ThemeGrade rendering inside a Final Cut clip effect |
| Resolve OFX effect | P5 | ThemeGrade rendering inside a Resolve effect node |
| Workflow panels / scripting | P5, capability-gated | Fewer manual handoff steps and bounded timeline context |

A LUT cannot express spatial masks or temporal tracking. XML interchange cannot turn an arbitrary ThemeGrade recipe into every native FCP/Resolve grading control. The later plugins preserve editability through the ThemeGrade renderer; they do not claim that its controls become equivalent native colour-wheel nodes.

### 2. Immediate file and LUT workflows

The first workflow is import original media → grade in ThemeGrade → export a ProRes master or per-clip copies → import into the editor. Original sources and ThemeGrade recipes remain available for revision. The grade is baked into these media copies; revising it requires rerendering from the original.

The global LUT workflow exports the complete eligible static global transform under 05. Its manifest states input/output profiles, intended placement, engine version and approximation error. Final Cut's Custom LUT effect accepts .cube files and allows input/output colour-space selection [S33]. The user must choose the matching settings.

A LUT must be applied exactly once. If it includes an input conversion, adding the same technical conversion before it is incorrect. ThemeGrade's initial export manifest explicitly declares that the sampled LUT includes conversion from its selected encoded input profile through the creative grade to its encoded output profile. It must not be advertised as an arbitrary camera LUT.

LUT export is not the route for a grade containing tracked faces, selective sky corrections, locks or animated controls. The app must explain which export route preserves those features and offer rendered media.

### 3. FCPXML capability negotiation

#### 3.1 Initial certified profile

The initial P4 adapter profile is fcpxml_1_10_cuts_v1. It reads/writes FCPXML version 1.10 only, as a .fcpxml document or the Info.fcpxml entry of a .fcpxmld bundle. This is an intentionally selected compatibility baseline, not a claim that 1.10 is the newest format.

The adapter capability record contains adapter_version, supported_read_versions, supported_write_versions, tested_host_name, tested_host_version/build, OS build, fixture_bundle_digest and last_passed_at. An installed host/build is supported only after the designated import/export conformance suite passes. Resolve's acceptance of a particular FCPXML version must be tested independently; successful FCP import does not establish Resolve compatibility.

When a received version is unsupported, preflight reports the detected version and the available adapter versions. It offers re-export from the editor using a tested version, or a rendered-media handoff. It MUST NOT edit the root version string and pretend the document was converted. A later schema adapter is a separate capability with its own fixtures.

#### 3.2 Safe and bounded parsing

Parse UTF-8 XML with external entities, remote resources and XInclude disabled. Validate against a bundled, reviewed Apple DTD for the declared version, then validate semantics. Apple explicitly notes that DTD validity does not guarantee successful import.

Reject XML larger than 64 MiB, nesting deeper than 64 levels, more than 100,000 elements, duplicate resource IDs, dangling references, cycles and paths escaping explicitly authorized media locations. A bundled file is resolved relative to its bundle under native file-access permissions. No parser is permitted to fetch media from an arbitrary web URL.

Keep the original XML bytes as an immutable artifact for provenance and preservation of supported unchanged data. Do not modify the user's existing FCP library bundle.

### 4. Certified FCPXML subset

The P4 initial profile handles one selected project and one sequence. Its primary picture storyline contains ordinary 1x asset-clip elements and gap elements. It supports a constant project frame rate, progressive video, square pixels, supported opaque SDR sources and the linked mono/stereo audio allowed by 10.

The importer recognizes:

- Resource format entries with explicit frameDuration, width, height and colour-space information.
- Resource asset entries with supported original-media media-rep references.
- library/event/project containers or a direct project representation permitted by the schema.
- sequence timing, duration and timecode format.
- spine asset-clip offset, start, duration, name, ref and enabled state.
- Basic markers and keywords as unchanged metadata.
- Unmodified connected audio-only asset clips with known resources and timing, preserved for return to FCP.

The app is not an audio mixer. Connected audio is retained in the XML and original media references; the standalone preview may play only the supported native programme. It must state the preview limitation and must not falsely claim a full audio mix export.

The first profile rejects, with exact element/clip details:

| Feature | Baseline fallback |
|---|---|
| Existing colour corrections, camera-LUT overrides or image effects | Export a clean duplicate timeline or pre-render the intended source appearance |
| Spatial transforms, cropping, stabilization or optical flow | Use a pre-rendered source variant with a new source identity |
| Variable speed, reverse, freeze or non-1x rate | Pre-render the segment and retain its source mapping as provenance |
| Multicam, compound clips, synchronized/nested sequences | Flatten the selected segment in the editor into supported media |
| Titles, generators and compositing layers in the graded range | Finish/add these in the editor after grading, or use an explicit flattened handoff |
| Transitions, including dissolves | Use a cut-only handoff or render the complete transition segment explicitly |
| Mixed frame rates or VFR in the picture sequence | Produce an explicitly approved CFR source derivative |
| Unsupported HDR or audio layouts | Convert through a validated adapter or keep the feature in the editor |

These fallbacks are user-visible choices; the importer must not silently strip unsupported elements. A future dissolve or transform profile may preserve those elements after dedicated tests. It is not part of fcpxml_1_10_cuts_v1.

### 5. Timecode and source mapping

FCPXML times are rational strings such as 1001/30000s. Parse them exactly and convert into the canonical Time type without float seconds. Emit reduced rational values with an s suffix; integer seconds may use the same rational form.

FCPXML source offsets and native presentation timestamps may use different origins. For the supported asset mapping:

~~~
native_source_time =
    native_asset_first_pts
    + (xml_clip_source_time - xml_asset_start)
~~~

The importer must verify this relation against decoded first/last frames and the source timecode metadata. Do not equate a one-hour source timecode with one hour of decoder PTS.

Timeline offsets are interpreted in their declared parent coordinate system and retained exactly when constructing the duplicate timeline. Never recalculate every offset from a guessed frame count. A preflight table shows clip occurrence, source asset, source range, timeline range, grade ID, proposed replacement and supplied handles.

Repeated uses of one asset receive separate clip_instance_id values. Replacements are keyed by occurrence plus grade and render range. If two occurrences share identical frozen inputs they may reuse a rendered artifact by digest, but this is an optimization after equivalence is established.

### 6. Returning graded replacements

The return operation follows these steps:

1. Freeze the imported source map, supported structure, grades and export settings.
2. Render per-occurrence ProRes replacements with approved ranges/handles.
3. Verify dimensions, duration, exact requested frame coverage, colour tags, audio policy and timecode.
4. Create new asset resources pointing to the replacements.
5. Preserve supported sequence offsets, clip order, names, markers and unchanged connected-audio references.
6. Update source starts/durations consistently with the replacement's timecode and retained handle range.
7. Name the new project using the original name plus “ThemeGrade” and the export version.
8. Write and validate a new XML/bundle and a human-readable handoff report.

The original project is never overwritten. The user imports the result as a new project and can compare first/middle/last frames and edit boundaries.

The default one-second handles in 10 are optional for a cut-only timeline and clipped to source availability. A local effect active at a cut must have approved tracking coverage for any requested graded handles. If its coverage is missing, preflight must offer zero handles for that clip or a separate tracking/review job. Do not stretch the last mask across unseen frames.

No existing FCP colour effect is silently kept over a baked ThemeGrade replacement. The initial profile requires clean source appearance to prevent double grading. If the user wants a pre-existing effect included, they supply a pre-rendered version and the manifest records that source's already-rendered appearance.

#### 6.1 Minimal document construction

The writer emits a legal FCPXML 1.10 document with resources, then the selected project structure. Resource assets use media-rep kind="original-media" with file URLs. Format references define dimensions and frame duration. Asset starts, clip source starts, offsets and durations are all explicit.

The writer must use a real XML serializer for escaping names and paths. File URLs are produced with native URL APIs. Spaces, Unicode, apostrophes and ampersands in clip names are fixture cases, not string-concatenation exceptions. The writer may preserve supported original XML subtrees, but every rewritten resource reference must be revalidated.

### 7. Portable editable grade bundle

P5 plugins consume a versioned .tggrade directory bundle. It contains:

- manifest.json with schema/engine versions, recipe digest and dependency manifest.
- recipe.json with canonical RecipeV1 bytes.
- Content-addressed LUT and mask manifests/planes.
- Any pinned appearance-lock baseline recipes and their dependencies.
- Source identity, expected dimensions/orientation and time-mapping information.
- Optional preview thumbnails, clearly non-authoritative.

The bundle contains no API key, raw prompt execution code, model requirement or live database connection. It must remain renderable offline. The source media may remain external because the host supplies frames, but identity and mapping must still be validated.

The plugin loads a pinned bundle version. A new standalone revision does not silently change an open editor project. Reload is an explicit action, and the host saves the new digest/state. Missing or changed dependencies invalidate the grade; a same-named file is not a replacement.

### 8. Final Cut Pro FxPlug adapter

Apple's FxPlug architecture provides custom image effects, including out-of-process rendering and Metal support [S31]. The P5 implementation uses a separate FxPlug 4 wrapper around ThemeGrade's portable rendering core. FCP packaging includes the required Motion template; the exact SDK/host requirements are recorded in the release capability profile.

The wrapper must:

- Convert host buffers to the defined straight-alpha/core representation.
- Declare and validate the host input colour interpretation and output contract.
- Map host time to source presentation time explicitly.
- Map host render regions and source coordinates, including pixel centres and orientation.
- Load compiled immutable recipes and frame-indexed mask dependencies.
- Expose documented controls or bundle selection through the inspector.
- Support host cancellation, concurrent requests and tiled rendering safely.
- Translate core errors to a visible host effect failure.

Editing a scalar control in the host creates a plugin-local recipe revision with the same operation semantics and bounds. It does not directly update the standalone database or teach the theme. When imported back into ThemeGrade, that state is a new proposed grade. The full array order, curve semantics and dependency hashes remain explicit.

No network request, model call, sequential tracking or training occurs inside the render callback. Analysis takes place in the standalone app or its bounded helper before a new bundle is published.

### 9. Resolve OFX adapter and scripting

Resolve supports third-party OpenFX effects on colour nodes [S35]. Its P5 wrapper is separate from FxPlug but calls the same C++ colour compiler/renderer. CPU and Metal paths target the macOS baseline. A future Windows/CUDA adapter is separately scoped.

The wrapper must negotiate supported buffer format, alpha, render scale, tile bounds, GPU device/queue and colour-space contract. OpenFX permits arbitrary frame requests and concurrency; sequential callback state is invalid [S34]. Every request resolves an exact source-time sample and immutable mask entry.

The app must define a documented node placement: the plugin receives the expected encoded or working-linear Rec.709 representation and returns the agreed representation. A colour-managed Resolve project must explicitly configure the transforms around this placement. The plugin must not guess whether Resolve already applied a camera conversion or output transform.

Resolve scripting is an optional convenience layer. It may use only functions verified in the installed Developer SDK and edition, with explicit capability tests. Applying supported LUT/CDL/DRX grades, importing media or queueing renders does not imply unrestricted access to all colour-node controls. A planner cannot submit arbitrary Python/Lua or assume unsupported node mutations will work.

A plugin's editable ThemeGrade control is not automatically a native Resolve primary correction. A .drx translation is not a required export format in v1.0.

### 10. Workflow extensions and user interaction

A Final Cut Workflow Extension is companion UI delivered inside a macOS container app; Apple describes it as an extension of the app's workflow [S32]. It is not a pixel-effect renderer.

The optional extension may display the selected range, synchronize a playhead, open the corresponding ThemeGrade project, expose handoff status and import a completed supported bundle. Its access is limited to the documented timeline interface. It must not claim to read every native effect parameter or mutate every timeline object.

Useful interaction is “Open this range in ThemeGrade,” review a result, then “Return graded copy.” It is not an agent clicking through arbitrary hidden editor state. Every return still has a preflight report and a new project/version.

### 11. Shared-engine consistency and failure

The same creative recipe can differ visually if a host changes input/output conversion, LUT interpolation, effect order, alpha handling or display management. Integration tests therefore separate:

1. Numeric core conformance on controlled buffers.
2. Host-adapter conversion/mapping conformance.
3. Encoded-media export and display behaviour.

The core CPU/Metal bound in 05 remains authoritative. A host bridge on controlled float buffers must remain within max absolute channel error 5e-5 against the standalone reference. Codec tests use 10. A screenshot comparison on an unknown display is not proof of numerical identity.

Missing mask coverage, unknown time mapping or a profile mismatch fails final rendering. An interactive preview may show an explicit error overlay; it must never quietly render a different grade or present an identity fallback as the approved look. A user can explicitly bypass the effect through the host's ordinary effect controls.

### 12. Integration acceptance suite

| ID | Fixture | Required result |
|---|---|---|
| I01 | Supported 1.10 cut/gap timeline | Import, grade, return and reimport with exact order/ranges |
| I02 | Unsupported root version | Actionable version mismatch; no fake version-string conversion |
| I03 | Duplicate resource ID / dangling ref | E_SCHEMA before media rendering |
| I04 | External XML entity / network reference | Rejected; no network access |
| I05 | Same source used twice, different grades | Correct independent replacements |
| I06 | Source timecode starts at one hour | Correct decoded source mapping; no one-hour seek error |
| I07 | Unicode filenames and XML-special names | Lossless names and valid URLs |
| I08 | Missing local-mask handles | Preflight choice; no fabricated tracking |
| I09 | Existing colour effect | Unsupported-feature report; no double-graded return |
| I10 | Resolve XML target untested | Media/LUT route offered; XML compatibility not claimed |
| I11 | FxPlug arbitrary time/tile order | Same requested output within host gate |
| I12 | OFX concurrent frames and cancellation | No shared-state race, leaked resource or incomplete final output |
| I13 | Missing bundle dependency | Visible failure; pinned digest not silently replaced |
| I14 | Host input conversion intentionally doubled | Mismatch fixture fails comparison and integration preflight |
| I15 | New standalone theme version | Existing editor project keeps pinned grade until explicit reload |

Record host app versions/builds and include an exported fixture project from each tested host. DTD validation alone cannot close the integration milestone.

### 13. Primary documentation

- [FCPXML description and limitations, S30](https://developer.apple.com/documentation/professional-video-applications/describing-final-cut-pro-items-in-fcpxml.md).
- [Apple FCPXML document type definition](https://developer.apple.com/documentation/professional-video-applications/document-type-definition).
- [Apple FCPXML bundle reference](https://developer.apple.com/documentation/professional-video-applications/fcpxml-bundle-reference).
- [FxPlug, S31](https://developer.apple.com/documentation/professional-video-applications/fxplug.md).
- [FxPlug setup and Motion-template requirement](https://developer.apple.com/documentation/professional-video-applications/setting-up-for-fxplug-development.md).
- [Workflow extensions, S32](https://developer.apple.com/documentation/professional-video-applications/workflow-extensions.md).
- [OpenFX rendering contract, S34](https://openfx.readthedocs.io/en/latest/Reference/ofxRendering.html).
- [Resolve colour/effect integration, S35](https://www.blackmagicdesign.com/products/davinciresolve/color).

OpenTimelineIO may help with internal edit descriptions, but its current documentation lists different adapters for older FCP XML and FCPXML. Using OTIO is not a substitute for this explicit tested subset or a claim that all grades/effects translate.

---

# Document 12

## ThemeGrade — Rendering, Resource Budgets and Performance Validation

Version: 1.0.0-spec. Normative architecture; all numerical performance targets are proposed and unmeasured.

### 1. Performance contract

The application must respond to editing, preserve numerical meaning and finish exports without requiring model inference. Performance work cannot change the colour equations, silently lower source precision, skip a mask or replace an approved grade with a faster approximation.

The user's M2 Pro Mac is the primary interactive development target. The exact core count, memory capacity, macOS build and storage must be recorded before benchmarking. “M2 Pro” alone is not a complete test configuration. The RTX 2070 Super is an optional analysis/research machine; CUDA is not a requirement for the Mac product.

Separate four workloads:

1. UI and proxy preview.
2. One-time analysis, fitting and tracking.
3. Full-resolution rendering and encoding.
4. Optional external-model requests or preference training.

Report these separately. A fast colour kernel does not establish fast decode or export, and a model's published GPU latency does not establish ThemeGrade performance.

### 2. Rendering interfaces and scheduling

The C ABI in 04 exposes compiled immutable recipes and caller-owned frame views. CPU/GPU handles must not cross ownership boundaries without a documented lifetime. Each render invocation receives a source sample, an immutable recipe, mask/LUT dependencies, requested region and cancellation token.

The native coordinator owns all durable state. Renderers and analysis workers return outputs; they do not mutate SQLite. Compiled recipes are read-only and may be shared. Scratch buffers and GPU command state belong to an invocation or a bounded pool.

Priority follows 13: visible preview, requested export, selected-clip analysis, explicit tracking, batch analysis, optional training/cache work. A new viewport request coalesces older queued requests for that viewport. An already running old request may finish for cache reuse, but its generation number prevents it from replacing a newer displayed result.

The initial limits are one active video export, at most two decode streams, one heavy Python job and at most three in-flight render frames. These limits are configuration values captured in reports; changing them does not justify an unbounded queue. A second export waits in the queue. Starting playback may pause background analysis at a frame/chunk boundary.

### 3. CPU reference and accelerated core

#### 3.1 CPU reference

P0 requires the float64-intermediate CPU implementation described in 05. It is the semantic reference for deterministic fixtures. It is not required to meet real-time 4K goals.

A production CPU SIMD path may use float32 but must pass the CPU/accelerated tolerance. It is a distinct backend, not a redefinition of the reference. Disable transformations that change operation order or violate signed-intermediate, threshold and clamp semantics. Exceptions must never escape the C ABI.

#### 3.2 Metal backend

Metal executes the same ordered operations. The implementation should fuse global pointwise operations where this preserves the conformance bound. Curve/LUT arrays are immutable buffers or textures bound by the compiled recipe. A finite prebuilt shader library is sufficient; the planner never generates shader source.

The baseline uses explicit bilinear mask interpolation and trilinear LUT interpolation with arithmetic matching 05/06. Hardware texture interpolation is an optional optimization only after it passes the numerical gates; hardware filtering precision must not be assumed equivalent.

At full resolution, global grading is pointwise and needs no image-neighbour halo. Masks are addressed in full source-normalized coordinates even for a partial tile. A tile boundary must not shift sampling or change colour values. Decode/chroma conversion and proxy resampling have their own neighbourhood requirements in MediaService.

GPU work must be associated with the correct Metal device/command queue. A plugin may use a host-supplied queue only under that host API's documented ownership contract. Never globally synchronize unrelated host GPU work as a convenience.

#### 3.3 Precision and identity

Full-resolution creative processing uses float32 or the reference's float64 intermediates. Half-float storage or computation is not baseline: it may exceed the 2e-5 numerical gate and requires separate evidence.

Operation-default bypasses are permitted only if they preserve signed intermediates. In particular, an identity local layer must not clamp negative channels produced by global saturation. Final SDR clamping remains at the specified pipeline boundary.

### 4. Proxy previews and full-resolution inspection

The default preview longest edge is 1280. The UI marks a proxy preview and offers 100% source inspection. A proxy is created by linear-light resampling before grading; because grading is nonlinear, this is not pixel-identical to grading at full resolution and then resizing. The app must not use a proxy screenshot to validate final pixels.

A paused 100% inspection requests a full-resolution source region with the exact same recipe. Render an adequate decode region, apply colour and sample masks in source coordinates, then crop the requested view. The UI may initially show a cached proxy while this completes, but must identify that state.

Compare panes must use the same source sample, preview resolution, profile and display transform. Before/after comparison may not show one view with a different tone-mapping or ICC configuration.

Preview output uses the requested view_profile_id; the OS display transform follows exactly once. Export uses the frozen output profile. The cache cannot mix the two.

### 5. Caches and immutable dependencies

A render-cache key is the canonical digest of:

- Source media digest and source presentation sample/time.
- Decode interpretation and conversion version.
- Engine/backend numerical mode.
- Complete recipe digest.
- Mask, LUT and appearance-lock dependency digests.
- Output dimensions, region and source-coordinate transform.
- Render purpose and view/output profile.
- Display configuration digest when the cached object is display-dependent.

A preview cache hit is invalid when any item differs. Frame index alone is insufficient because two source files both have frame zero. A source path alone is insufficient because the file may change.

Separate cache classes:

| Class | Lifetime and eviction |
|---|---|
| Decoded original/proxy frames | LRU, memory budgeted; keyed by source interpretation |
| Compiled recipes and GPU LUTs | LRU; immutable and cheap to reconstruct |
| Rendered previews | LRU/disk optional; never final export input |
| Analysis derivatives | Job/cache lifetime unless promoted to a saved dependency |
| Approved masks and lock dependencies | Durable content-addressed artifacts, not disposable caches |
| Model weights | Separate managed installation with explicit disk budget |

Evicting a cache must never delete the only mask revision needed to reproduce an accepted grade. The coordinator promotes referenced artifacts before committing the version. Garbage collection respects active jobs and exported bundle leases.

Disk previews are capped at 10 GiB by default and the user can clear them. Durable source/mask/project artifacts are accounted separately. Free-space monitoring must reserve room for active export estimates and stop optional cache generation before the filesystem is exhausted.

### 6. Memory budgets and admission

On the initial Apple Silicon profile:

- Native app soft resident budget: min(4 GiB, 25% of physical memory).
- GPU allocation soft budget: min(2 GiB, 12.5% of physical memory), counted within unified-memory accounting rather than blindly counted twice.
- Baseline analysis-worker soft budget: min(2 GiB, 15% of physical memory).
- Job staging defaults: 4 GiB total, at most 512 MiB per derivative, as defined in 13.
- In-flight frame pool: at most three full working frames per active rendering pipeline, with a global admission limit enforced by the scheduler.

A 3840 by 2160 RGBA float32 frame occupies 132,710,400 bytes, approximately 126.56 MiB, before alignment. Two such buffers occupy about 253.13 MiB. These arithmetic sizes are planning evidence; actual process/GPU accounting must be measured.

The app must not decode an entire long video into RAM. Use streaming samples, bounded frame pools and incremental output. A mask job can write bounded immutable chunks, then publish a manifest. A plane larger than the per-derivative budget is rejected or split under an explicitly versioned chunk format.

The baseline render-capability profile permits at most 8 local layers, 4 appearance locks, 10,000 aggregate control keyframes and 128 distinct recipe dependencies across the transitive recipe closure, including the root. Shared recipes are counted once; keyframes include global and all local tracks. Mask/LUT blobs are separately subject to byte/artifact budgets. Baseline-recursion depth remains 16. Exceeding these limits fails E_RESOURCE_LIMIT before expensive work. The planner's available capabilities must expose these limits so it cannot propose an unrenderable addition.

Under memory pressure, first evict unused previews/decodes, pause optional analysis and reduce preview resolution. Do not silently reduce final export precision, mask fidelity or accepted model semantics. If the frozen job cannot fit, fail or request a different declared execution profile.

An optional model may require more memory than the baseline worker budget. It is enabled only through an explicit model capability/resource profile. “The user has an M2 Pro” is not evidence that arbitrary VLM weights will fit.

### 7. Latency and throughput targets

All numbers below are unmeasured targets for a baseline M2 Pro with at least 16 GiB memory and local SSD. They are not marketing claims. Record the exact machine configuration when testing.

| Measurement | Proposed target | Interpretation |
|---|---|---|
| Native command acknowledgement, no media I/O | p95 <=100 ms | UI responsiveness gate |
| Warm global-only proxy update, 1280×720 | p95 <=100 ms end-to-end | Slider change to presented matching preview |
| Warm Metal global kernel, 1280×720 | p95 <=16.7 ms | Kernel-only target, excludes decode/display |
| Warm Metal four-local-layer kernel, 1280×720 | p95 <=33.3 ms | Includes mask sampling, excludes analysis |
| Cached seek/display | p95 <=100 ms | Already decoded/rendered target frame |
| Uncached seek in tested short-GOP 1080p source | p95 <=500 ms | Codec-specific target, not all files |
| Global-only 4K/24 ProRes export | <=1.5× clip duration | End-to-end aspirational export target |
| Four-layer 4K/24 ProRes export | <=3× clip duration | End-to-end aspirational export target |
| Native cancel acknowledgement | <=2 s | Cooperative cancellation gate |
| Stopped output progression after cancellation | <=10 s | Safe frame/chunk boundary; no final publication |

Failure of a throughput target is not permission to change the grade. Before release, publish measured supported profiles and actual throughput ranges. Correctness, bounded memory, clear progress and reliable cancellation are release gates even if a slower measured export profile is retained. A missed interactive target requires reducing the advertised preview workload or implementation work, rather than describing an unmeasured target as achieved.

Analysis timings are reported separately: source probe/index, cut detection, up-to-260-evaluation reference fit, tracking per source second and optional model response. Do not blend cloud/network latency into a local kernel benchmark.

### 8. Benchmark fixtures and procedure

#### 8.1 Synthetic reproducible cases

Use opaque linear RGB at source pixel (i,j):

~~~
R = i / max(W-1,1)
G = j / max(H-1,1)
B = ((i + 2*j) mod 257) / 256
A = 1
~~~

Encode the source using the chosen profile. Test 1280×720, 1920×1080, 3840×2160 and 2160×3840. Retain a separate asymmetric orientation marker so an accidental transpose cannot pass.

Required workloads:

- PFM-01: all identity operations, no LUT or masks.
- PFM-02: ev=1, warmth=0.5, tint=-0.25, contrast=1.25, curve y=[0.02,0.18,0.52,0.85,0.98], shadow_rgb=[0.03,0,0.04], highlight_rgb=[0.02,0.01,0], saturation=1.25.
- PFM-03: PFM-02 plus a validated 33-grid LUT.
- PFM-04: four local layers with independent moving masks, opacity 0.75 and nonidentity exposure/saturation.
- PFM-05: same with eight layers, the declared maximum.
- PFM-06: two nonoverlapping locks with different pinned baselines.
- PFM-07: random-order and concurrent frame/ROI requests on the same immutable recipe.
- PFM-08: complete MOV export with frame counter and audio impulses.
- PFM-09: long stream of 10,000 frames to test memory plateau and cancellation.

For deterministic mask motion, move an axis-aligned rectangle by sample_index modulo the allowed image width; exact coverage is calculated on the mask raster and serialized as the normal mask artifact. Benchmarking does not need an optical-flow model to supply synthetic masks.

#### 8.2 Measurement protocol

Record app/core commit, compiler options, dependency lockfile digest, recipe/artifact digests, OS build, machine model, CPU/GPU core count, memory, display resolution, power source and storage filesystem/device.

For kernel microbenchmarks, perform 20 warm-up frames followed by 200 timed frames, repeated five times. Measure GPU elapsed time using completed command-buffer timing, not merely CPU enqueue duration. Record median, p95, p99 and maximum; disclose the percentile definition.

For end-to-end interaction tests, timestamp user/draft event, decode availability, render start/end, display submission and completed presentation where measurable. Use 100 repeated deterministic changes after warm-up. Define a completed preview as the correct generation actually presented, not any cached image appearing.

For exports, run at least three complete repetitions of a 60-second 4K/24 fixture and a portrait 1080p fixture. Report first-run and warmed-run results separately. Do not describe a cold-cache test unless the cache-reset procedure is actually controlled. Reboot/OS filesystem-cache effects must be disclosed rather than guessed.

A sustained 15-minute workload assesses thermal behaviour. Record power/thermal state and performance drift. Do not cherry-pick only the first cool run. Run once with the companion editor open to characterize the user's likely memory competition, reporting it as a separate scenario.

#### 8.3 Real-footage evidence

After authorization and data availability, add ordinary daylight, mixed indoor lighting, night footage, skin/foliage, fast motion and occlusion clips. Record camera profile, resolution, codec and provenance. Do not distribute private footage in the benchmark bundle. Synthetic success establishes engineering correctness, not aesthetic quality or tracking reliability.

### 9. Checkpoints and recovery

A render checkpoint identifies the immutable ExportSnapshot, completed replacement clips or lossless intermediate chunks, and their verified digests. It does not identify a half-written final MOV as complete.

The initial implementation restarts an interrupted encoded file. It may reuse independently completed per-clip replacements only if every input/profile/recipe/codec binding matches. A new recipe creates a different job snapshot; it cannot resume into old pixels.

An analysis checkpoint binds source/FrameIndex digests, algorithm/version, completed chunk range and anchors. Resume validates all bindings. The coordinator records the attempt; workers never mark themselves durably succeeded.

If Metal fails, a verified CPU backend can render the same frozen recipe with changed performance disclosed. It cannot reinterpret masks, drop LUTs or bypass locks. If no conforming fallback exists, fail the job and keep previous exports intact.

### 10. Concurrency, determinism and numerical tests

For one backend/build, render the same frames in ascending, descending and interleaved order, including repeated requests. Completed outputs must be byte-identical for the same full cache key. Test that rendering two projects concurrently cannot exchange recipes, masks, texture bindings or display profiles.

CPU reference/Metal comparisons use the 2e-5 maximum absolute normalized-channel gate in 05. Host adapters use the separate 5e-5 gate in 11. Codec exports use the media-specific tests in 10. Passing one of these does not waive the others.

Randomized stress-test request ordering uses a recorded test seed, but the renderer itself contains no randomness in tg-color-1. A test harness seed must not be confused with a creative image-generation seed.

Use runtime sanitizers for CPU buffer lifetime/stride checks and GPU validation during development. These are targeted tests for real cross-process/plugin buffers, not optional benchmark decoration. Run memory-plateau tests with repeated project load/close and mask cache churn to detect retained GPU resources.

### 11. Required benchmark report

Each report includes:

1. Exact hardware/software/capability profile.
2. Input manifest and operation workload IDs.
3. Cold/warm methodology and repeats.
4. Component and end-to-end timing distributions.
5. Peak resident/allocated GPU memory and staging/disk use.
6. Numerical conformance and any failed samples.
7. Cancellation/recovery behaviour.
8. Missing measurements, unsupported configurations and changes since the previous report.

The report must use “not measured” when evidence is absent. The release notes may claim a workload was measured only after the report and fixtures exist. Research papers and Apple's hardware specifications justify architectural choices, not substitute performance measurements.

### 12. References

[Apple M2 Pro MacBook Pro specifications](https://support.apple.com/en-gb/111340) document media hardware. [FxPlug documentation, S31](https://developer.apple.com/documentation/professional-video-applications/fxplug.md) and [OpenFX rendering, S34](https://openfx.readthedocs.io/en/latest/Reference/ofxRendering.html) establish host rendering constraints. The scheduling rules, memory budgets, synthetic workloads and targets in this document are ThemeGrade design decisions and are evaluated under [15_EVALUATION_AND_BENCHMARKS.md](#document-15).

---

# Document 13

## ThemeGrade — Commands, IPC and Job Protocol

Version: 1.0.0-spec. Normative protocol profile `themegrade-rpc/1.0`; domain payload schemas use `schema_version: "1.0.0"`. Read [08_AGENT_AND_MODEL_CONTRACTS.md](#document-08) for planner semantics and [09_DATA_MODEL_AND_STORAGE.md](#document-09) for durable transactions.

### 1. Boundaries

There are two APIs. The **native command API** changes application state through ProjectCoordinator. The **analysis RPC API** computes results from frozen inputs. They are deliberately separate. Returning a successful worker result never means that a grade was applied, approved, exported or learned.

The standalone application is the only v1 client. There is no public HTTP server, browser automation endpoint, user-script execution API or remote-control listener. A future third-party API needs its own authentication and capability specification.

### 2. Native command envelope

Every mutation has this envelope. UUID examples are format fixtures, not existing project records.

~~~json
{
  "schema_version": "1.0.0",
  "command_id": "0195ca00-0000-7000-8000-000000000301",
  "command_type": "ApplyGradeProposal",
  "project_id": "0195ca00-0000-7000-8000-000000000001",
  "expected_project_revision": "7",
  "payload": {
    "clip_instance_id": "0195ca00-0000-7000-8000-000000000030",
    "base_grade_version_id": "0195ca00-0000-7000-8000-000000000101",
    "proposal_id": "0195ca00-0000-7000-8000-000000000201",
    "selected_candidate_id": "0195ca00-0000-7000-8000-000000000203"
  }
}
~~~

IDs are UUIDv7; revision is a nonnegative int64 decimal string on the wire. Native integers may remain int64. Schema validation rejects unknown fields, duplicate keys, out-of-range numbers and invalid UTF-8. Canonical command digest uses RFC8785 JSON over the full envelope excluding no semantic field.

For initial `CreateProject`, project_id is preallocated, expected revision is `"0"`, and absence is required. Success creates revision `"1"`. Theme-only management commands use a nullable project_id and nullable project revision, plus an expected theme-version guard in their payload. CreateTheme permits a null predecessor and requires the new ID to be absent. Rename/archive use the separate expected_theme_metadata_revision guard. They must not borrow an unrelated project's revision for concurrency control.

#### Command catalogue

| Command | Required payload | Durable effect |
|---|---|---|
| CreateProject | name, theme_id, theme_version_id | Project with exact theme pin and revision 1 |
| ImportAsset | reserved source/clip IDs, verified import manifest, bookmark reference, declared profile | Immutable source metadata, clip mapping, identity grade |
| ImportReferenceAsset | reserved source asset ID, verified import manifest, bookmark reference, declared profile | Reference source without a ClipInstance; no approval/theme membership |
| SetReferenceSelection | reference selection version/manifest, selected assets/frames, facets and strength | New immutable active-reference selection and project pointer; semantic revision increments |
| RelinkAsset | source_asset_id, new bookmark, verified matching SHA-256 | Access reference only; changed bytes require a new asset |
| UpdateClipMapping | clip_instance_id, expected mapping version, new trim/mapping | New mapping version; dependent proposals invalidated |
| CommitManualGrade | clip_instance_id, base_grade_version_id, complete validated recipe | New unapproved grade and working pointer |
| MaterializeProposalCandidates | clip_instance_id, base_grade_version_id, proposal_id, validated context digest | All validated immutable candidate GradeVersions and candidate-to-grade mapping; no pointer or semantic revision change |
| ApplyGradeProposal | clip_instance_id, base_grade_version_id, proposal_id, selected_candidate_id | Activate the selected materialized unapproved GradeVersion after all context checks |
| SelectGradeVersion | clip_instance_id, target_grade_version_id, reason undo/redo/restore | Working pointer change; history remains immutable |
| ApproveGradeVersion | clip_instance_id, grade_version_id, feedback_scope, optional label | Explicit approval event; theme eligibility only for theme scope |
| RecordFeedback | exact FeedbackEventV1 from 07/09 | Immutable event; does not automatically activate a theme |
| RevokeFeedback | target_feedback_id, reason, expected_theme_version_id | Revocation event; future theme versions exclude evidence |
| CreateTheme | reserved theme_id, name, initial rules | Initial immutable theme version and active pointer |
| RenameTheme | theme_id, expected_theme_metadata_revision, new name | Theme display metadata only; increment metadata revision |
| RenameProject | project_id, expected_project_revision, new name | Project display name only; non-semantic event, project revision unchanged |
| ArchiveTheme | theme_id, expected_theme_metadata_revision, archived boolean | Hide/show in new-project picker; existing pins and dependencies remain usable |
| DuplicateTheme | source_theme_version_id, reserved new theme_id, new name, duplicate_mode=rules_only | New independent theme with fresh explicitly confirmed copied-rule events and origin provenance; no comparison history, examples or ranker copied |
| CreateThemeDraft | theme_id, expected_theme_version_id, evidence selection | Draft candidate manifest; no project regrading |
| ActivateThemeVersion | theme_id, expected active version, candidate version ID, validation report digest | Active theme pointer changes atomically |
| PinProjectThemeVersion | theme_id, new theme_version_id | Project pin update; accepted grade pixels remain unchanged |
| CreateMaskRevision | clip_instance_id, base mask revision, validated artifact manifest | Immutable mask revision, no automatic grade rewrite |
| UnlockAppearance | clip_instance_id, base_grade_version_id, lock IDs | Explicit new recipe without selected locks |
| EnqueueExport | ExportSnapshotV1, destination bookmark reference | Frozen job and output destination reservation |
| CancelJob | job_id | Cancellation intent; never deletion of a finished output |
| DeleteProject | project_id, deletion mode retain_sources/delete_managed_copies | Tombstone and reference changes; managed-copy deletion separately explicit |

Names are internal APIs, not product labels. Fields nested in domain objects are defined in the owner document. Add a new command type for new semantics; do not overload RecordFeedback to perform unrelated mutations.

#### Transaction sequence and receipt

For every command: validate structure; look up command_id; compare canonical digest; read revisions; validate references/permissions; stage required immutable blobs; begin transaction; recheck revisions; write entities/events/pointers and receipt; increment each affected semantic revision exactly once when required; commit; publish UI notification. Never await a provider or long computation while holding a SQLite write transaction.

`project_revision` is a semantic editing-context revision, not a count of every database write. Active source/mapping/profile/theme-pin changes, working/approved grade-pointer changes, current instruction or selected-reference/options changes and lock changes increment it. RecordFeedback with kind=user_utterance increments it because a new active instruction supersedes the earlier planning context. Other feedback events are append-only evidence and do not increment it until a separate command changes active state. ImportReferenceAsset alone, candidate materialization, job/progress/provenance writes, export enqueue and cancellation do not increment it. Theme-only writes use their expected theme-version guard. A receipt may therefore have identical before/after project revisions. There is still exactly one transaction/idempotency result for every mutation.

MaterializeProposalCandidates validates the whole frozen proposal, creates all candidate GradeVersions in one transaction and records candidate_id-to-grade_version_id bindings. None is approved or selected. Comparisons refer to these actual immutable versions, including the candidate the user never applies. Materializing one proposal does not stale its siblings. ApplyGradeProposal activates the chosen materialized version after the same source/base/mapping/project-pin guards pass; it does not create another copy or rerun inference. A genuine subsequent edit or new instruction still makes the proposal stale. Pairwise evidence logging alone does not.

The UI action Add to theme is a disclosed command sequence: record eligible evidence, CreateThemeDraft, deterministic validation, ActivateThemeVersion, then PinProjectThemeVersion for the current project using the latest valid receipt guards. It affects future proposals and never regrades accepted versions. If concurrency prevents activation/pinning, retain the evidence and show Pending theme update with a retry using the current context. Optional ranker training runs separately and can produce a later validated version; it does not block ordinary example/rule memory. Archive is not deletion. Duplicate rules is an explicit user action that creates new same-theme evidence IDs and does not create an implicit cross-theme retrieval route.

The receipt has `command_id`, `command_digest`, `status="committed"`, project ID/revisions where applicable, affected entity IDs, committed_at and result blob digest. An exact replay returns the original receipt without incrementing revision. A reused command ID with changed canonical payload returns E_CONFLICT/IDEMPOTENCY_MISMATCH. A retry after an uncertain transport outcome first resolves its original command ID.

### 3. RPC framing and connection lifecycle

Use JSON-RPC 2.0 request/response objects over private subprocess stdin/stdout. The production helper bridges the same bytes; it does not reinterpret domain payloads. Each message is framed as ASCII `Content-Length: N`, CRLF, CRLF, then exactly N bytes of UTF-8 JSON. N counts bytes, not characters. Optional Content-Type may only declare application/json and UTF-8. No other transport header changes semantics.

The maximum header length is 8192 bytes; maximum JSON body is 8 MiB. Reject duplicate Content-Length, negative/nondecimal lengths, oversized messages and invalid encoding. A truncated message on EOF fails the connection. No JSON-RPC batches are supported in this profile. A request ID is a UUIDv7 string; null and numeric IDs are rejected. The parser must handle split headers, split bodies and multiple messages in one read.

stdout carries protocol bytes only. Human logs go to stderr and are bounded/redacted. The native host retains at most 20 MiB of rolling worker diagnostics. Logging an image, secret, full prompt or source pathname is disabled by default.

Connection startup sends worker.hello with protocol version, app build, supported schema versions, operation version and capability limit. The worker replies with worker build, Python runtime, protocol/schema support, adapter capabilities and maximum message bytes. Deadline: 5 seconds. An incompatible major protocol/schema version returns E_VERSION and disables that worker; it does not silently downgrade colour semantics.

Only `worker.progress` and `worker.log` notifications may originate from the worker. Notifications cannot request a command. The reader remains active while work executes so cancel messages are processed. The baseline executes one heavy Python job at a time, with a separate control reader and cooperative cancellation tokens.

### 4. JobScopeV1 and authorized artifacts

All computational methods except hello/cancel have `params={schema_version,scope,payload}`. Scope is frozen before dispatch:

| Field | Wire type | Rule |
|---|---|---|
| job_id, attempt_id, context_id | UUIDv7 | Required for every computation; attempt_id changes on retry while the logical job_id remains fixed |
| project_id, project_revision | UUIDv7 / decimal string, nullable | Required for project jobs; null for standalone theme training |
| source_asset_id, source_sha256, clip_instance_id | UUIDv7 / SHA-256 / UUIDv7, nullable | Required for media/clip jobs; null for theme-wide training/ranking only when an explicit manifest supplies sources |
| clip_mapping_version_id | UUIDv7, nullable | Required when source/timeline mapping matters |
| base_grade_version_id | UUIDv7, nullable | Required for proposal, quality and grade-dependent work |
| theme_id, theme_version_id | UUIDv7, nullable | Required for retrieval/planning/ranking/training; null only for theme-independent analysis |
| source_range | RationalTime half-open range, nullable | Required for timed source work; still images use null |

All keys are present; nullable is not interchangeable with an empty string. A method-specific validator enforces the table above. Probe may use reserved asset/clip IDs before publication. No worker-selected ID can replace scope IDs.

Artifacts use this wire shape:

~~~json
{
  "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "relative_path": "inputs/frame_000001.png",
  "byte_length": "16384",
  "media_type": "image/png",
  "role": "preview"
}
~~~

This example hash/length is illustrative, not a claim of a real file. Allowed roles are `source`, `preview`, `reference`, `mask`, `descriptor`, `manifest`, `proposal`, `metrics`, `model`. Each job's capability manifest defines exact readable files and writable output subtree. `relative_path` is a POSIX relative path; reject empty components, `.`/`..`, absolute paths, NUL, drive prefixes and symlinks escaping the root. Resolve/open with no-follow checks, validate actual byte length and SHA-256, and enforce the role/media-type pair before use.

Individual staged files are limited to the job's declared byte budget, initially 512 MiB per derivative; long tracking tasks use bounded chunks. Default total job staging budget is 4 GiB, configurable before job creation. These are application resource limits, not codec limits. A larger original file stays in native MediaService; the worker receives required derivatives. Output may refer only to a file produced under the assigned output subtree. Canonical blob-store paths never appear in worker requests.

### 5. Computational method catalogue

| Method | Required payload and return contract | Default deadline |
|---|---|---|
| analysis.probe | Native probe manifest plus selected derivative metadata; return normalized supported-profile/media assessment, diagnostics and schema version. Native metadata remains authoritative. | 30 s |
| analysis.shots | Ordered proxy-frame manifest and source PTS; return boundary candidates, scores and parameter/version record from 06. | 600 s |
| analysis.describe | Declared-profile representative images; return deterministic descriptor vectors, frame statistics and quality flags from 07. | 120 s |
| reference.fit | Source/reference descriptors and images, allowed facets, base recipe, fit bounds; return bounded candidate edits, fit residuals and diagnostics from 05/07. | 60 s |
| planner.propose | PlanningContextV1 plus recorded/local adapter ID; return GradeProposalV1 from 08. Cloud calls use the native adapter instead. | 60 s |
| mask.track | Proxy chunk manifest, seed/correction masks, source range, tracker configuration; return immutable mask manifest, confidence/review spans and provenance from 06. | 600 s per chunk |
| preference.train | Frozen same-theme evidence manifest, feature schema version, split manifest and training config; return model artifact, held-out report and eligibility result from 07. | 120 s |
| preference.rank | Frozen same-theme model/feature manifest and candidate IDs; return ordered IDs, raw scores and supported evidence/confidence status; never apply a candidate. | 5 s |
| quality.evaluate | Source/result manifests, recipe and requested metric suite; return metric report and review spans from 15. | 300 s |
| worker.cancel | job_id, attempt_id and cancellation reason; return acknowledged boolean and already_terminal boolean. | 2 s acknowledgement |

Deadlines are design defaults, not performance promises. A job-specific deadline may be increased before dispatch within user resource settings. Retrying a timed-out job creates an attempt record under the same logical job with a new RPC ID. It must retain identical frozen inputs unless a new job/context is explicitly created.

### 6. Request, result and error examples

~~~json
{
  "jsonrpc": "2.0",
  "id": "0195ca00-0000-7000-8000-000000000401",
  "method": "worker.cancel",
  "params": {
    "schema_version": "1.0.0",
    "job_id": "0195ca00-0000-7000-8000-000000000402",
    "attempt_id": "0195ca00-0000-7000-8000-000000000405",
    "reason": "user_requested"
  }
}
~~~

~~~json
{
  "jsonrpc": "2.0",
  "id": "0195ca00-0000-7000-8000-000000000401",
  "result": {
    "schema_version": "1.0.0",
    "acknowledged": true,
    "already_terminal": false
  }
}
~~~

~~~json
{
  "jsonrpc": "2.0",
  "id": "0195ca00-0000-7000-8000-000000000403",
  "error": {
    "code": -32003,
    "message": "The project changed after this job started.",
    "data": {
      "code": "E_STALE_CONTEXT",
      "subcode": "PROJECT_REVISION_CHANGED",
      "retryable": false,
      "user_action": "recalculate",
      "job_id": "0195ca00-0000-7000-8000-000000000402"
    }
  }
}
~~~

Standard JSON-RPC codes retain their meanings: -32700 parse error, -32600 invalid request, -32601 unknown method, -32602 invalid parameters, -32603 internal protocol failure. Application error numeric mapping is fixed below. Native command failures use the same string codes without requiring a JSON-RPC envelope.

| Numeric | Domain code | Typical handling |
|---|---|---|
| -32001 | E_SCHEMA | Show validation failure; no partial apply |
| -32002 | E_VERSION | Require compatible runtime/schema; retain saved project |
| -32003 | E_STALE_CONTEXT | Offer recalculation from current snapshot |
| -32004 | E_CONFLICT | Resolve revision/idempotency conflict explicitly |
| -32005 | E_UNSUPPORTED_MEDIA | Show unsupported feature/profile/codec detail |
| -32006 | E_COLOR_PROFILE_UNKNOWN | Ask for a verified profile declaration or supported conversion |
| -32007 | E_OUT_OF_SCOPE | Reject cross-theme/source/region capability violation |
| -32008 | E_LOCK_CONFLICT | Keep existing lock; offer an explicit user unlock or revision |
| -32009 | E_PROVIDER_UNAVAILABLE | Keep manual/local tools available |
| -32010 | E_RATE_LIMIT | Bounded provider retry under request budget |
| -32011 | E_MODEL_UNAVAILABLE | Keep model capability disabled; no silent model switch |
| -32012 | E_RESOURCE_LIMIT | Lower preview size/chunking or explicitly increase budget |
| -32013 | E_IO | Relink, free space or retry appropriate operation |
| -32014 | E_CANCELLED | End attempt; retain committed state |
| -32015 | E_INTERNAL | Record redacted diagnostic; isolate failed job |

Subcodes provide detail without changing this vocabulary. A user-facing message must name the affected operation and next useful action. It must not expose stack traces, credentials, signed URLs or private file paths by default.

### 7. Durable job lifecycle

`Job.state` is exactly `queued`, `running`, `cancel_requested`, `succeeded`, `failed`, `cancelled`, `interrupted`, or `stale`. Terminal states are succeeded/failed/cancelled/interrupted/stale. A retry creates a new attempt; the original attempt remains terminal. The logical job can point at its latest attempt, but history is never rewritten to erase failure.

```mermaid
stateDiagram-v2
  [*] --> queued
  queued --> running
  queued --> cancelled
  running --> succeeded
  running --> failed
  running --> stale
  running --> interrupted
  running --> cancel_requested
  cancel_requested --> cancelled
  cancel_requested --> interrupted
```

Completion and cancellation serialize at the coordinator. If success has already committed, CancelJob returns an already-terminal receipt. If cancellation intent committed first, a late worker success is discarded and cannot become succeeded or mutate state. A successful analysis result with changed source/mapping/theme/project guards becomes stale. Theme-wide training compares its expected theme/evidence snapshot instead of an unrelated project revision.

An application crash changes unfinished attempts to interrupted during recovery. Do not mark an interrupted video export complete because its temporary file exists. Resume is permitted only from a validated checkpoint with the same ExportSnapshot and codec/container support; otherwise restart the export to a fresh temporary destination.

### 8. Progress, priorities and backpressure

worker.progress includes job_id, attempt_id, monotonically increasing event_sequence, stage, completed_units, total_units or null, and a human label. Unit counts are nonnegative integer strings. Notifications are limited to 10 Hz per job, coalescing intermediate values. Progress is monotonic within a stage; the UI never invents an overall percentage from elapsed wall time. A multi-stage job may expose fixed stage weights only when those weights are part of its declared plan.

Priority order: visible interactive preview; requested export; selected-clip analysis; explicit tracking; batch analysis; optional training/cache generation. Export and preview share a bounded renderer budget, not unlimited GPU queues. Starting playback may pause low-priority analysis at a frame/chunk boundary. Training never blocks native rendering.

Default concurrency is one heavy Python computation, one active video export, at most two decode streams and a bounded preview queue retaining the newest request per viewport. Limits are configuration values captured in performance reports. Every queue has a finite length; excess speculative requests are coalesced or rejected with a useful busy state.

### 9. Cancellation, timeouts and cleanup

Cooperative cancellation is checked between algorithm iterations, frames and file writes. worker.cancel acknowledges receipt within two seconds under normal operation; this is an acceptance target. If the worker fails to acknowledge, the host can terminate it after a further eight-second grace period. Any other active work is marked interrupted before restart. Killing a process does not publish its partial artifacts.

Per-job staging directories carry leases. Completion publication verifies file hashes and schemas, atomically copies/promotes durable dependencies, commits references, then releases the lease. Failed/cancelled staging is removed after diagnostics are captured. On startup, orphan temporary directories without a live lease or resumable job are eligible for cleanup. Never clean up by deleting arbitrary paths returned by a worker.

### 10. Required protocol tests

Test fragmented UTF-8 bodies, multiple frames per read, invalid lengths, duplicate headers, unknown methods, unknown schema versions, oversized responses, out-of-order responses, duplicate responses, worker stdout contamination, crash mid-message and hung cancellation. Test that every stale/cancelled result leaves the active grade/theme unchanged. Test that native cloud and recorded/local planner results pass the same normalized proposal validator.

The golden wire examples are stored with the fixtures in [19_REFERENCE_FIXTURES.md](#document-19). Source protocol references are S39 JSON-RPC 2.0, S40 RFC8785, S41 UUIDv7, S42 timestamps and S43 JSON Schema in [20_RESEARCH_AND_SOURCE_REGISTER.md](#document-20). Framing, limits, method names and lifecycle policies are ThemeGrade-specific design decisions.

---

# Document 14

## ThemeGrade — Quality Plan and Acceptance Test Catalogue

Version: 1.0.0-spec. This document specifies tests to implement. It does not report an application test run. Spec-pack integrity checks are reported separately in the delivered validation report. Numerical expectations live in 05/06/10; deterministic fixture generation lives in [19_REFERENCE_FIXTURES.md](#document-19).

### 1. Quality strategy

Test the contracts that could destroy reproducibility, misinterpret colour, change a theme incorrectly or lose media timing. A rendered image looking plausible is insufficient. Conversely, passing mathematical tests does not demonstrate that a creator likes the look. Engineering correctness and perceptual evaluation have separate gates.

Use independent analytic values for basic operations, generated state fixtures for transactions, real encode/decode tests for media, and held-out human comparisons for aesthetic usefulness. Avoid tests that only repeat the implementation's own formula without an independent expectation. Retain failure artifacts with source/recipe/profile/version manifests so a coding agent can reproduce the defect.

### 2. Test layers and runners

| Layer | Runner / environment | Required output |
|---|---|---|
| Contract/schema | Python jsonschema plus Swift/C++ decoders on the same fixtures | Per-fixture pass/fail, rejected path/code, schema version |
| Colour core | C++ test executable, CPU reference; macOS Metal parity suite | Numeric max/percentile error, first failing coordinate, diagnostic counts |
| Native persistence | Swift tests against temporary bundled SQLite database | Transaction outcomes, revisions, retained references, integrity check |
| Worker | pytest against recorded artifacts and generated inputs | Deterministic results, cancellation and resource-limit evidence |
| Media | Native encode/decode harness on macOS | PTS/audio/profile/container report and decoded sample checks |
| UI | Native accessibility/UI automation plus focused manual review | Scenario result, accessibility failures, reproducible screenshot/video on failure |
| Host integration | Installed supported FCP/Resolve versions | Host/version/OS matrix and round-trip report |
| Performance | Pinned fixture command on named hardware | p50/p95, memory, cold/warm state, repetitions, configuration |
| Perceptual | Protocol in 15 with authorized footage/users | Task-level judgments, denominators, uncertainty and failure catalogue |

The repository exposes the commands listed in 04. CI on a non-Mac system may run portable schemas/CPU/worker tests, but must report Mac/Metal/host suites as unrun. A green portable build is not an app release gate. Tests requiring unavailable optional provider credentials use recorded transport fixtures and clearly label live-provider coverage as skipped.

### 3. Colour and replay tests

| ID | Test | Required result / oracle | Phase |
|---|---|---|---|
| T-COLOR-01 | Known sRGB/Rec.709 profiles, transfer thresholds, unknown/PQ/HLG/Log input | Exact declared conversion; unsupported profile rejected before grading; C01–C04 gates in 05 | P0 |
| T-COLOR-02 | Six operations, parameter limits, curve monotonicity, identity, clipping | All applicable C-series analytic values in 05, including signed intermediates; CPU max encoded error ≤2e-6; invalid recipe rejected | P0 |
| T-COLOR-03 | Identity/nonidentity LUT, red-fastest order, endpoints, invalid domain/count | Normative trilinear result; bounded parser; no silent tetrahedral substitute | P1 |
| T-COLOR-04 | Ordered local layers, opacity 0/1, feather, inactive ranges, negative intermediate | Analytic blend and layer-order values; identity local layer does not alter prior transform | P3 |
| T-COLOR-05 | Straight/premultiplied/zero alpha, nonfinite input, over-range input | Alpha float32 exact; defined unassociation/zero handling; diagnostics and errors as 05 | P0/P1 |
| T-COLOR-06 | CPU versus Metal on ramps, saturated colours, curves, masks and LUTs | Max channel error ≤2e-5; no invalid samples | P1/P3 |
| T-COLOR-07 | Preview sRGB view and pinned export profile | Same final linear image; no double transform; explicit difference only in view/output conversion | P1/P2 |
| T-COLOR-08 | Full-RGB baseline appearance lock and overlapping/conflicting locks | Mask=1 reproduces pinned baseline within 05 tolerance; feather exact; incompatible overlap rejected | P3 |
| T-COLOR-09 | Random frame order, concurrent requests, tiles and different cache warmness | Same backend bytes for identical request; tile/full agreement within backend tolerance | P2/P5 |
| T-COLOR-10 | Recipe engine version unavailable or changed | Old semantics retained or operation rejected with version error; no silent reinterpretation | P0/P4 |
| T-REPRO-01 | Save, close, reopen, clear rebuildable caches, render approved grade offline | Same recipe/dependency hashes and same-backend output; no model call | P1/P2 |
| T-REPRO-02 | Reproduce from exported portable project bundle on supported second setup | All dependencies resolve; numerical parity within declared backend/media limits | P4 |

Do not compare lossy H.264/ProRes bytes to a float golden image. Compare pre-encode colour separately, then use the codec-specific gates in 10. Do not treat an OS screenshot as a colour-managed export oracle.

### 4. Data, scope and learning tests

| ID | Test | Required result | Phase |
|---|---|---|---|
| T-DATA-01 | Import/grade/export/cancel/relink over read-only and writable sources | Original source SHA-256 unchanged; no output aliases source | P0–P2 |
| T-DATA-02 | Commit grade, materialized candidate siblings, approval, example and receipt with injected failure at each write boundary | Atomic visible result or unchanged prior state; all sibling IDs durable without pointer/approval/revision change; no dangling reference | P0/P1 |
| T-DATA-03 | Theme defaults/pins, metadata races, archive continuity and rules-only duplication | Existing pins/accepted recipes unchanged; metadata guard enforced; duplicate has fresh evidence IDs and no copied history/ranker/examples | P1 |
| T-DATA-04 | Canonical JSON across languages, Unicode, decimal/negative-zero rules, hash coverage | Shared valid fixtures hash identically; semantic changes alter recipe digest; invalid values rejected | P0 |
| T-DATA-05 | Crash between staging, publication, SQL commit and export completion | Recover to committed state; orphan cleanup preserves live dependencies | P2/P4 |
| T-DATA-06 | Forward migration, failure rollback, opening newer unknown schema | Backup verified; failure preserves usable project; unknown schema not rewritten | P0/P4 |
| T-DATA-07 | Bundle export/import, missing blob, cache cleanup and active-job lease | Required artifacts retained/verified; missing dependency reported; no accidental source deletion | P2/P4; artifact/cache subcases P1 |
| T-DATA-08 | Evidence revocation and rebuilding a theme version | New version excludes revoked evidence; old version/provenance remains explicit | P1/P3 |
| T-LEARN-01 | Identical-looking sources and examples in themes A/B | Every retrieval/ranking/training manifest contains only the selected theme; foreign count=0 | P1/P3 |
| T-LEARN-02 | Select/save/export/approval scopes and Add-to-theme macro failure/retry | Only explicit eligible theme action enters evidence; full macro yields intended active project pin; partial failure retains evidence and pending state without duplicate steps | P1 |
| T-LEARN-03 | Left/right/tie/neither, changed correction fingerprint, same source in another occurrence | Exact eligibility/targets in 07; neither never creates a winner; retries do not duplicate labels | P1/P3 |
| T-LEARN-04 | Exact previous-grade replay versus adaptation to brighter/darker new source | Replay unchanged; adaptation produces a new recipe/provenance and never overwrites accepted example | P1/P2 |
| T-LEARN-05 | Descriptor, distances, tie ordering, zero-chroma case, empty theme | Deterministic values and retrieval order; no cross-theme fallback | P1 |
| T-LEARN-06 | Ranker insufficient evidence, converged fit, failed gate and active-model comparison | All eligibility/validation gates in 07 enforced; inactive model cannot reorder production candidates | P3 |
| T-LEARN-07 | Evidence arrives during training; active version changes before completion | Frozen training manifest unchanged; stale completion cannot activate | P3 |
| T-LEARN-08 | Candidate deduplication, constraints, ambiguous pairs and user skip | At most three visible candidates; no invalid comparison; skip is no preference | P3 |

Learning tests use unique sources/session groups. Repeated video frames may test temporal code but do not increase the statistical number of training examples. A deterministic ranker pass is engineering evidence, not proof of aesthetic improvement.

### 5. Protocol and model tests

| ID | Test | Required result | Phase |
|---|---|---|---|
| T-IPC-01 | Fragmented/multiple messages, UTF-8 byte lengths, EOF, oversized/duplicate headers | Correct parsing or bounded typed failure; no desynchronised application command | P0 |
| T-IPC-02 | Unknown methods, schemas, fields, edit paths, IDs, unauthorized mask/theme/blob | Rejected by structural and semantic validation; current grade unchanged | P0/P2 |
| T-IPC-03 | Exact command retry, changed payload same ID, concurrent expected revisions | One committed mutation; same receipt for exact retry; conflict otherwise | P0 |
| T-IPC-04 | Source/grade/theme/mapping/project changes while proposal runs | E_STALE_CONTEXT; no automatic merge/apply | P2 |
| T-IPC-05 | Cancel before run, during computation, at completion race and after terminal state | Lifecycle in 13; late results cannot apply; terminal output never deleted by cancel | P0/P2 |
| T-IPC-06 | Worker crash, malformed output, restart and hung cancellation | Jobs interrupted/failed correctly; manual rendering remains usable | P2 |
| T-IPC-07 | Queue flood, progress flood, memory limit and deadline | Bounded queues/logs/staging; coalesced progress; useful busy/error state | P2/P4 |
| T-MODEL-01 | Recorded planner path | Visible mock label and provenance; exact proposal validator; no network | P0/P1 |
| T-MODEL-02 | Real adapter transport with fixture HTTP replies, authentication/rate limit/truncation | Bounded retry, one valid tool call, no silent model switch, previous grade retained | P2 |
| T-MODEL-03 | Configured provider capability probe and real image request | Resolved model/API identity recorded; schema/vision capability demonstrated; no grading-quality claim from probe | P2 optional |
| T-MODEL-04 | Malicious text in reference/metadata/model output | Cannot run code, change scope, unlock appearance, approve a grade or fetch arbitrary URLs | P2 |

Native cloud and worker-based recorded/local planners must produce the same normalized contract. Test refusal and no_change as legitimate outcomes rather than forcing a grade from every response.

### 6. Video, media and editor tests

| ID | Test | Required result | Phase |
|---|---|---|---|
| T-VIDEO-01 | Hard cuts, fades, flash frames, tiny shots and manual boundary correction | Algorithm-specific expected boundaries/review flags from 06; no forced continuity across cuts | P2 |
| T-VIDEO-02 | Half-open ranges, repeated sources, exact rational retime/keyframe boundary | Correct source sample and interpolation; no floating-time drift | P2 |
| T-VIDEO-03 | Static and moving clips under one fixed grade | No independent per-frame creative changes; frame-order invariant | P2 |
| T-VIDEO-04 | Shot compensation, hold-keyframe compilation and intentional exposure change | V16/V17 owner fixtures pass; outside-scope rendered frames unchanged; no automatic per-frame adaptation or erased intentional transition | P2/P3 |
| T-VIDEO-05 | Manual masks, flow tracking, occlusion/re-entry and correction anchors | Mask coordinates/time exact; uncertainty/review spans surfaced; failure does not extrapolate silently | P3 |
| T-VIDEO-06 | Approved versus unreviewed mask revisions; lock through motion/crop | Final export enforces review state; selected pinned mask used; baseline preserved | P3 |
| T-MEDIA-01 | Required codecs and profile/range/matrix combinations | Supported import succeeds; unsupported interpretation fails visibly | P1/P2 |
| T-MEDIA-02 | CFR/VFR frame index, trim and declared conversion | Exact PTS/duration/frame mapping for selected mode | P2 |
| T-MEDIA-03 | PCM/AAC source, trim, priming, mono/stereo and mixed unsupported layout | Master impulse offset ≤1 audio sample after declared rounding; no silent downmix/loss | P2 |
| T-MEDIA-04 | Rotated/mirrored numbered corners and 10-bit ramp | Orientation correct; no accidental 8-bit intermediate | P1/P2 |
| T-MEDIA-05 | PNG16, ProRes/H.264 output, tags and post-export decode | Gates M01–M10 in 10; profile manifest correct; codec-specific error reported | P1/P2 |
| T-MEDIA-06 | Cancel, disk full, encoder failure and crash at publication | No partial file labelled complete; existing output/source unchanged | P2/P4 |
| T-MEDIA-07 | Missing source, stale bookmark, same-name different file | Explicit relink; content mismatch rejected | P1 |
| T-MEDIA-08 | Dimension/duration/format/resource limits | Clear unsupported/resource error before unbounded allocation | P1/P2 |
| T-INTEG-01 | Global LUT approximation and nonrepresentable recipe | Smallest passing size; max error ≤0.005 and p99 ≤0.0015; masks/time/locks cannot disappear silently | P1 |
| T-INTEG-02 | Supported FCPXML subset with trims/repeated source/audio | Duplicate timeline has correct rendered bindings and original edit timing | P4 |
| T-INTEG-03 | Unsupported FCPXML features, missing links and unsupported version | Import/export report names unsupported elements; no guessed flattening | P4 |
| T-INTEG-04 | FxPlug/OFX random-order, tiled, proxy and concurrent rendering | Shared recipe/core parity under explicit host mapping; no model/tracker in render callback | P5 |

Host tests record actual installed versions. A hand-written XML fixture passing a parser is not evidence that Final Cut opened the returned project correctly. Manual host verification is a required gate for the supported version matrix.

Document 10's M11 cancellation and M13 disk exhaustion are covered by T-MEDIA-06; M12 repeated occurrences and M14 handle boundaries by T-INTEG-02 plus T-MEDIA-05; M15 unsupported audio by T-MEDIA-03. All owner fixtures remain required even when grouped under one catalogue test ID.

#### Future lighting and camera tests

Keep T-COLOR-01 and T-VIDEO-01 through T-VIDEO-06 as regression checks for the current engine. Repeat them with future extensions disabled. A saved v1 project must produce the same grade after an upgrade. Test unsupported formats on both the source and reference import paths.

Under TG-077, compare fixed, adapted and unmodified playback using the same creative settings for the first two. Record measured exposure bias, temporal variation, coverage and false corrections for the [controlled ramp and moving scenes](../docs/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes). Compare intentional lighting changes and pinned areas directly with the fixed grade. Include a dropped track and a return after an occlusion.

For each [camera pairing](../docs/match-look-stage-plans.md#stage-11--qualify-mixed-sources-and-references), record the camera/profile, input role, conversion and decoder versions, chosen reference rendering, independent chart results, rejected cases and decoded export. Verify that replacing a decoder or changing development settings invalidates dependent proposals and caches. Run timing and audio checks whenever the source is a video. Keep unsupported combinations unavailable.

### 7. UX, performance and packaging tests

| ID | Test | Required result | Phase |
|---|---|---|---|
| T-UI-01 | Import → compare → revise → approve → reopen → export | Workflow in 03 completes with clear active/approved state | P1/P2 |
| T-UI-02 | Scope selector, theme learning review, rollback/revocation | User can inspect exactly what is remembered and why; no surprise promotion | P1/P3 |
| T-UI-03 | Keyboard, VoiceOver labels, focus order, reduced motion and non-colour cues | Core grading flow operable; errors/status not encoded by colour alone | P1/P4 |
| T-UI-04 | Busy/stale/error states and offline provider failure | Last valid preview retained/labeled; next action clear; manual tools usable | P2 |
| T-PERF-01 | Interactive preview under target Mac workload | Measured latency/frame/memory targets from 12; report unachieved targets explicitly | P1/P2 |
| T-PERF-02 | Full-resolution export and analysis concurrency | Bounded memory/queues; throughput and thermal conditions recorded | P2/P3 |
| T-SEC-01 | Credential canaries and request/bundle/log disclosure | No secret leakage; only selected derivatives/context transmitted | P2/P4 |
| T-SEC-02 | Job path traversal/symlinks and unauthorized blobs | Rejected without opening/deleting unrelated files | P0/P4 |
| T-SEC-03 | Imported bundle traversal, duplicates, excessive expansion | Bounded safe extraction; no active partial import | P4 |
| T-SEC-04 | XML entities, metadata instructions and model command injection | No external retrieval/execution or expanded capability | P2/P4 |
| T-SEC-05 | Offline use and sandboxed helper network/filesystem probes | Manual workflow offline; shipped helper cannot access prohibited resources | P4 |
| T-SEC-06 | Source/managed-copy deletion boundaries and diagnostics export | Explicit intended deletion only; source unaffected by cache cleanup | P4 |
| T-PACK-01 | Clean Mac install/open with no Python or developer tools | Bundled runtime works; no unexpected download | P4 |
| T-PACK-02 | Signing/notarization/entitlement verification | Actual distribution meets declared packaging contract | P4 |
| T-PACK-03 | App update/migration/rollback and dependency manifest | Old project usable; versions/SBOM/capabilities accurate | P4 |

### 8. CI selection and failure handling

Every change runs schema checks and the affected module tests. Changes to profiles, operations, recipe hashing or time mapping also run the complete CPU replay suite. Changes to masks/Metal run parity and out-of-order/tile tests. Changes to exports run media timing/audio/profile fixtures. Changes to learning run isolation, eligibility and fixed-split evaluation. Do not rerun expensive live-provider or host suites on unrelated prose changes.

Before a phase release, run the complete phase gate once on a clean build plus required real-host/manual checks. A failure gets a minimal reproduction manifest, expected/actual result and owner. Fix the cause, rerun the affected test and any concrete risk-based regression set. Do not accumulate broad optional testing after the release criteria are satisfied.

### 9. Completion records

Each test record contains test ID, status, code/build commit, device/OS, dependency lock digest, schema/engine versions, fixture manifest digest, command, start/end time and artifact paths. Status is pass, fail or skipped_with_reason. A required skipped test fails its release gate. Optional capability tests can be skipped only while that capability remains visibly disabled.

The phase report links every user requirement to its implementation and evidence through [24_TRACEABILITY_MATRIX.md](#document-24). No test plan entry should be reported as a test result merely because it is written here.

---

# Document 15

## ThemeGrade — Evaluation, Benchmarks and Evidence Gates

Version: 1.0.0-spec. Date: 2026-11-25. All datasets, experiments and thresholds below are proposed unless explicitly identified as published external material. No ThemeGrade implementation, benchmark result or collected user dataset exists merely because this specification describes one.

### 1. Questions the evaluation must answer

Engineering correctness, perceived usefulness and research contribution are different questions. A correct renderer can produce an unwanted aesthetic; a preferred screenshot can hide unstable video; a lower revision count can reflect a better reference rather than learning. Reports must keep those distinctions explicit.

The evaluation asks:

1. Can a saved recipe reproduce the intended pixels and timing across supported backends?
2. Can users reach an acceptable grade with less effort than specified baselines?
3. Does theme memory improve results on genuinely unseen source shots and recording sessions?
4. Does preference ranking add value beyond storing and retrieving good examples?
5. Do local edits respect region, time and appearance constraints during motion?
6. Can finished media survive the supported standalone/editor round trip without silent losses?

No success condition requires claiming novelty or outperforming all commercial software. Competitor capabilities overlap the proposal, including reusable styles and agent-controlled grading [S01–S04]. Any external product comparison must record the actual installed version, workflow and settings rather than infer quality from marketing.

### 2. Benchmark families and baseline controls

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

### 3. Data collection plan

#### 3.1 Engineering fixtures: generated locally

P0 should generate known colour patches, neutral ramps, saturated ramps, smooth gradients, alpha boundaries and over/under-range values in the precise supported profiles from document 05. Generate small video sequences with deterministic timestamps, moving geometric masks, hard cuts, repeated frames, orientation metadata and synchronised audio impulses. Source generators, seeds and output hashes belong in the repository; these fixtures are not cinematic footage or a substitute for perceptual evaluation.

Each fixture declares its analytic target. A mask fixture can have an exact raster ground truth; a colour fixture can have an exact transfer-function result. A synthetic “skin-like” swatch must be labelled synthetic and cannot establish performance on real faces or skin tones.

#### 3.2 Personal pilot: proposed, not already available

Collect approximately 24 short source shots from at least six separate recording sessions, with at least three intended themes. Include daylight, interiors, night lighting, faces, sky/foliage, mixed illumination, camera movement and objects crossing a local mask. Existing user footage may be used only when supplied or deliberately selected. Record the actual camera/profile instead of assuming a particular iPhone or camera mode.

The pilot is for identifying failure modes and estimating study variance. It cannot support a population-wide superiority claim. Keep original media, editable recipes, feedback scopes and recording-session identifiers. Before/after exports alone are insufficient for verifying the operations used or theme-learning provenance.

#### 3.3 External material

PPSD contains photographic pairwise preferences and is relevant to preference evaluation [S12]. MIT–Adobe FiveK and PPR10K are relevant to still-image retouching; their image and annotation permissions must be checked before ingestion or redistribution [S52–S53]. They do not establish video temporal performance. A paper's availability is not permission to bundle its dataset.

Any broader creator study is a separate collection step. An exploratory target of 8–12 participants and a manageable number of counterbalanced short tasks per participant is a planning estimate, not a power calculation. Use the pilot's variance, attrition and task durations to set the final sample size and minimum meaningful effect before confirming a comparative study.

### 4. Splits and leakage prevention

The primary split unit is the **recording session**, with source-shot and source-asset grouping nested inside it. All frames, proxies, crops, alternate encodes, repeated timeline occurrences and grades derived from one source belong to one split. A sequence's adjacent frames cannot appear in training and test as nominally different examples.

Assign sessions to development, validation and held-out test partitions before fitting rules, reference selectors or rankers. Every theme has disjoint training/test source groups. A source reused to evaluate several themes retains the same partition everywhere. Freeze split manifests with content hashes. Keep a test set locked while choosing hyperparameters and performance thresholds.

Evaluate two different generalisation questions separately:

- **Known user, unseen footage:** preference history belongs to the same user/theme, but test recording sessions are unseen.
- **New user adaptation:** any shared learned feature model is fixed; participant-specific feedback is restricted to a declared adaptation set and budget. Test preferences are not fed back until evaluation is complete.

Do not merge feedback across themes. A cross-theme retrieval leak is an engineering failure even if the resulting image is preferred. If training data provenance of an external model is unknown, disclose possible benchmark exposure and avoid describing that experiment as contamination-free.

### 5. Recorded experiment contract

Each run stores experiment ID, schema version, code commit, engine version, model/weight hashes, provider/model identifier where applicable, prompt/template version, seed, split manifest digest, theme version, reference IDs, candidate IDs, source profiles, display pipeline, device/OS and timestamps. Also record warm/cold state, proxy/full resolution, concurrency, thermal/power conditions and failure reasons.

A human comparison record includes participant pseudonym, task ID, source group, theme, left/right candidate IDs, randomised ordering, response `left|right|tie|neither`, elapsed active time and optional reason. The evaluation dataset is not an automatic theme-learning source. Importing a judgment into a product theme requires the same user-scoped eligibility contract as other feedback.

An export record includes the requested and actual codec, profile tags, audio route, source/output duration, frame/PTS checks, unsupported elements and completion status. No failed task or excluded clip disappears from the denominator without a recorded reason.

#### 5.1 Preparing paired Match Look exports

Use the packaged `tools/themegrade smoke-reference` workflow with the same four media files for both runs, adding `--enhanced` only for the enhanced run. For an individually specified source and reference, use the [single-case exporter](../docs/match-look-stage-plans.md#prepare-a-single-customer-case). Each run writes a directory for every pairing, with `evidence.json`, `recipe.json` and `matched.png` or `matched.mov`. A study manifest links these directories and the original source and reference files. Declare the protocol before preparing held-out cases.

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

For a case with editable follow-up enabled, use the [assigned native starter](../docs/match-look-stage-plans.md#prepare-an-editable-follow-up) only after the first-pass response. Its receipt binds the first-pass judgment, candidate, project checksum and edit budget. The starter remains outside the first-pass review folder.

For the [native Mac reviewer](../docs/match-look-review.md), pack with a roster and run `prepare-reviewer` to produce the individual assignment folder. Share only that participant's folder. The viewer requires playback of the source and both candidates for every rated video, or a recorded skip. Keep synthetic rehearsals separate. Use `preference_scope: per_route` in each applicable medium's conditions before packing to evaluate directions independently. Counts, coverage and uncertainty must pass within each declared direction. A pooled improvement cannot qualify a direction or a specific camera profile. Keep the private signing key and candidate mapping outside the assignment.

For a fixed roster, add `--roster roster.json` when packing, with a saved seed and unique pseudonyms. The packer creates an ordered trial list and a response template per reviewer. Each candidate appears on each side equally often per case with an even roster, and the two counts differ by one with an odd roster. Trial order varies reproducibly from the same seed, frozen case IDs and reviewer pseudonym. Use the `presentations` index in the private audit to locate a reviewer's folder. Provide only that folder and the shared `review/media` assets, with paths resolved relative to `review/`. The scorer checks the frozen presentation digest and assigned side IDs when the response is returned. Record any protocol deviations alongside the exclusion log.

```json
{"seed": "prospective-review-order", "participant_ids": ["reviewer-01", "reviewer-02"]}
```

The scorer verifies the hashes of the review manifest and every packaged asset before reading observations. A version 2 review manifest also commits to the private analysis settings and candidate mapping. It summarizes preference, usability, participation and edit follow-up separately for photos and clips, including `neither` and unusable counts per declared `scene_type`. Synthetic and human responses go into separate score files.

The optional `preference_analysis` plan freezes a two-way percentile bootstrap. Each draw resamples participants independently of the media clusters and weights an observation by both multiplicities. For a creator holdout, all recording sessions from that creator belong to the same cluster. For a source-group holdout, each recorded creator/session pair forms a cluster. Each draw computes the existing conditional preference share with ties worth half and `neither` counted separately. The scorer records contributing cases, people and clusters and retains the count of empty draws. It withholds the interval when either dimension has fewer than two clusters or the empty fraction exceeds the declared maximum. [Owen's two-way bootstrap](https://projecteuclid.org/journals/annals-of-applied-statistics/volume-1/issue-2/The-pigeonhole-bootstrap/10.1214/07-AOAS122.pdf#page=1)

A nondegenerate interval can satisfy the numeric preference criterion when its lower endpoint reaches the declared useful share and actual held-out human observations meet the predeclared case, participant and media-cluster targets. Synthetic and development scores leave the criterion unmeasured. Review the study design, missing and unusable results, and the media-reproduction evidence before making a customer acceptance claim. Keep the media plan, packed review and prospective thresholds with the eventual report.

### 6. Workflow and preference metrics

#### 6.1 Acceptance and effort

Let `N_started` be all valid tasks a user started under a fixed budget; `N_approved` the tasks with an explicit `grade_approved` before that budget expired. **Task acceptance rate** is `N_approved / N_started`. Saving, exporting or leaving the session is not approval. Report crashes, abandonment and timeout rates separately.

**Revision count** counts applied grade changes after the initial complete proposal and before first explicit approval. Browsing candidates without applying is a separate count. Report median and interquartile range among completed tasks, alongside completion rates. A low revision count with many abandonments is not an improvement.

**Time to acceptable grade** uses monotonic elapsed time from a usable imported source to first approval. Report both wall time and active interaction time, with analysis/render wait time separated. Treat unfinished tasks as right-censored or report restricted time-to-completion at the predeclared budget; do not set them to zero or quietly discard them.

**Correction burden** is the count of user corrections, manual parameter edits and mask repairs per completed task, reported separately rather than summed with arbitrary weights. Record the number of user-visible clarification questions. A system that obtains quality by requiring much more interaction should not be described as equally automatic.

#### 6.2 Pairwise preference

For a comparison of method A with B, let `W_A`, `W_B`, `T` and `N` be A wins, B wins, ties and neither responses. Report all four counts. The conditional preference share is:

`P_A = (W_A + 0.5*T) / (W_A + W_B + T)`.

Also report `neither_rate = N / (W_A + W_B + T + N)`. The preference share is undefined when its denominator is zero. Randomise left/right order, hide method names and use identical presentation conditions. On videos, play the complete evaluation segment rather than selecting the best frame.

For ranker prediction, use held-out pairwise log loss and Brier score only on outcomes supported by the ranker's probability model. If the model predicts only a binary winner, report binary metrics on decisive comparisons and separate tie/neither coverage. Do not encode “neither” as a random winner.

#### 6.3 Observed regret and repeat violations

True aesthetic regret against an unknown globally optimal grade is not observable. Use **candidate-set regret** only when a blinded evaluation ranks a fixed finite candidate set: `regret = best observed utility in set − utility of selected candidate`. Define the utility scale in advance; report the candidate-set size and evaluation noise. This is not regret against all possible grades.

For a confirmed rule r, define eligible opportunities as subsequent held-out shots independently annotated as satisfying r's applicability conditions. **Repeat violation rate** is `number of eligible outputs violating r / number of eligible outputs`. Report per-rule values and a macro-average across rules, plus opportunity counts. Do not count irrelevant shots as successful adherence. Compare violations before and after confirmation on matched task types; do not train on the test assessments.

Theme isolation is exact: count foreign-theme active evidence members and foreign-theme model artifacts/weights used in retrieval, ranking and training. Required value is zero. Explicit rules-only duplication creates fresh target-theme rules and confirmation events; their audit-only `copied_from` references may name the source theme and are excluded from this active-membership count. Such provenance never grants eligibility to source-theme examples, comparisons or model weights. Theme-version pinning is exact: accepted project versions must not change after unrelated learning actions.

### 7. Pixel fidelity and local-edit metrics

#### 7.1 Renderer correctness

Document 05 owns numerical tests. The current design gates are CPU analytic maximum absolute normalised-channel error at most `2e-6` and CPU/Metal error at most `2e-5` on the specified deterministic float fixtures. These are proposed implementation gates, not achieved measurements. Run them before encoding; lossy video needs separate tolerances and cannot be required to be bit-identical.

Report profile-tag validation, NaN/Inf counts, unsupported-range handling and monotonic neutral-ramp behaviour where the operation promises monotonicity. A clipped reference does not justify a renderer silently clipping additional source detail. Measure **newly clipped pixel fraction** as the fraction of pixels newly reaching the defined clipping boundary after the grade, with the boundary and source exclusion defined in document 05. This is a diagnostic, not a universal aesthetic error: some intended looks deliberately clip.

PSNR, SSIM and perceptual-distance metrics against a professional grade can measure agreement with that target, but do not establish that another valid grade is unattractive. Use them only for paired reconstruction tasks with a legitimate aligned target and report the target provenance.

#### 7.2 Masks

For a predicted binary mask P and annotated mask G, IoU is `|P∩G|/|P∪G|`; report per-frame values averaged within each clip, then macro-average clips. Frames where both masks are empty are excluded from IoU and reported as correct-empty cases. Empty ground truth with nonempty prediction contributes a false-positive-area measure. Do not let long easy clips dominate by treating every frame as an independent sample.

Report boundary F-score with the boundary tolerance declared in source pixels or as a fixed fraction of image diagonal. Maintain the same tolerance across methods after resolution normalisation. Evaluate both clean motion and occlusion/re-entry. Track-loss events per minute count a target becoming untracked while visibly present, with manual review of ambiguous cases.

To measure local-edit leakage, render global-only output `Yg` and output with the local edit `Yl`. Let G be the annotated target and D(G) a fixed declared dilation accounting for edge feathering. **Outside-change mean** is the mean absolute normalised-channel difference `|Yl−Yg|` outside D(G). Report outside area and inside-change magnitude separately. A ratio may be reported only when inside change is nonzero; it must not hide large absolute leakage behind a stronger intended edit.

V1 appearance-lock tests compare all three protected RGB channels against the pinned baseline inside the fully covered mask, with the documented feather blending at boundaries. Mean chroma or exposure diagnostics may supplement that exact contract; they do not replace it. A future property-specific lock requires its own metric and contract. A generic full-image perceptual score cannot prove that a jacket retained its appearance.

### 8. Temporal quality without motion confounding

Flicker is unintended temporal change, not every difference between adjacent frames. Camera motion, object motion, auto-exposure, lighting changes, cuts, occlusion and rolling shutter can produce legitimate differences. Measure the source and output together.

For adjacent valid frames, estimate source-derived flow and a confidence/visibility mask V. Exclude cuts and unreliable/occluded pixels. Let `D_t = Y_t − X_t` in a declared common linear or perceptual representation. A diagnostic for changing edits is:

`edit_temporal_residual = mean over V of |D_(t+1) − warp(D_t)|`.

Report the corresponding source and output warped residuals separately. This diagnostic is not invariant to every legitimate content-dependent transform; a nonlinear fixed grade can change residual magnitudes. Compare against B1/B2 on the same scene, include known exposure-change sequences, and inspect videos. Do not subtract the source residual and call a negative result proof of perfect stability.

For static controlled patches, report temporal standard deviation of luminance/chroma after excluding intentional envelopes. For moving faces or objects, inspect tracked-region statistics while recording tracking confidence and visibility. Smoothness across a hard cut is not desired; cut boundaries are evaluated for correct reset and continuity of the intended scene style, not forced pixel similarity.

Human temporal assessment asks independently about flicker, mask-edge crawling, colour pumping, lost tracking and overall suitability. Present full short clips at their source cadence. Freeze-frame preference and temporal scores are reported separately. At least one evaluation set must include real moving footage; repeating still images does not meet that requirement.

### 9. Performance, resource use and interoperability

Measure decode, analysis, mask preparation, grading kernel, display upload and encode separately. Report end-to-end preview latency at p50/p95, export throughput, dropped preview frames, peak resident memory, GPU memory where measurable, disk cache size and optional model-request cost. Report both cold and warmed runs and the number of repeats. Never substitute a paper's GPU benchmark for measured M2 Pro performance.

No LLM call or tracker advancement may occur inside a renderer callback. Instrument that invariant. Random frame-order rendering and concurrent requests must produce results within the configured numerical tolerances. Cancellation must stop eventual application even when work cannot be interrupted instantly.

Standalone export checks exact intended timing, source-to-output frame mapping, synchronised audio impulses, orientation and colour tags. FCPXML tests cover only the supported subset from document 11. Include repeated source occurrences with different grades, trims, approved supported retimes, missing media and explicitly rejected unsupported elements. Compare the returned rendered media to standalone output before attributing host-display differences to the renderer.

### 10. Statistical design and reporting

Predeclare the primary endpoint, baseline comparison, minimum effect worth adopting, task budget and exclusion criteria. Use paired comparisons when the same participant/source can be evaluated fairly, but counterbalance method order to reduce learning and fatigue effects. Do not show the participant the same task repeatedly without accounting for carry-over.

Estimate uncertainty at the participant and recording-session level, using a hierarchical bootstrap or an appropriate mixed-effects model. Thousands of pixels or frames do not create thousands of independent users. For a small pilot, show individual trajectories and descriptive intervals rather than an overconfident significance claim. Treat secondary metrics and multiple ablations as exploratory unless multiplicity handling was predeclared.

Publish failures, coverage, missing cases and all baseline settings. Separate “preferred in this pilot”, “met the numerical gate” and “generalises to new users”. A null result for ranking may justify shipping memory/retrieval first. A local-edit benefit that disappears after controlling for manual mask repair is not an autonomous-tracking improvement.

### 11. Phase gates and report deliverables

| Phase | Required evidence |
|---|---|
| P0 | Schema/recipe replay, deterministic CPU fixtures, strict unknown-profile rejection and immutable-source checks. |
| P1 | Still grading/replay, reference-fit baseline, explicit approval versus learning, zero cross-theme evidence leakage. |
| P2 | Real video timing/audio preservation; source-aware temporal diagnostics; stale/cancelled job correctness; optional model failures do not break manual work. |
| P3 | Region/time constraint tests, tracking failure review, B3/B4 ablation and preference uncertainty; no unsupported claim of automatic improvement. |
| P4 | Tested FCP round trip subset, host/version matrix, export recovery and complete limitations report. |

Each report includes an executive result, tested versions/hardware, dataset/split manifest, methods, metrics with denominators, uncertainty, failures, visual examples selected by a declared rule and a reproducible run command. Include a machine-readable row per task and a short human-readable failure catalogue. Label every unmet gate and every unrun experiment. The first report is allowed to conclude that a proposed learned component is not yet useful.

---

# Document 16

## ThemeGrade — Dependency-Ordered Implementation Backlog

Version: 1.0.0-spec. This is a coding backlog, not a delivery-date estimate. Each row is an independently reviewable work package; split it further if the implementation cannot be completed and verified in one focused change. P0–P4 define v1.0. P5 and R are separately gated. All tasks start as **not implemented**.

[27_STAGE_PLANS.md](#document-27) groups these tasks into demonstrable slices. Its slice names label evidence checkpoints. The dependency column below determines whether a task can start. [28_SETTINGS_CATALOGUE.md](#document-28) identifies setting owners and their first stage.

### 1. Working rules and definition of done

Use [02_SCOPE_AND_DECISIONS.md](#document-02) as the contract ledger. Every task must produce actual source/configuration/fixtures in the repository, run the relevant tests, and record limitations. Documentation alone does not complete an implementation task. A mock is permitted only where explicitly named and visibly labelled.

A task is done when its deliverable compiles/runs in the applicable environment, its acceptance evidence passes, new contracts are represented in schemas/fixtures, failure paths leave the prior valid state intact, and the task log records the code commit and test result. Do not mark an unavailable Mac/host test passed because portable unit tests passed. Do not begin by writing an entire UI around simulated behaviour.

Dependencies in the tables are task IDs. If multiple IDs are listed, all are required unless an optional dependency is stated. Source numbers refer to the corresponding Markdown document. Test IDs are defined in 14. A phase-gate task consolidates evidence; it does not authorize skipping unfinished required tasks.

### 2. P0 — executable foundations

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

### 3. P1 — usable standalone still grading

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

### 4. P2 — video, language and reliable exports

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

### 5. P3 — local control and evidence-based personalization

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

### 6. P4 — Final Cut exchange and v1 release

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

### 7. P5 and research work packages

| Task | Deliverable | Depends on | Gate |
|---|---|---|---|
| TG-072 | FxPlug wrapper, shared recipe parameters, host time/profile/mask artifact bridge and plugin persistence. | TG-071 | T-INTEG-04 on named FCP/FxPlug versions. |
| TG-073 | OFX wrapper with supported Resolve host contexts, threading/tile/random-order handling and recipe persistence. | TG-071 | T-INTEG-04 on named Resolve/OFX versions. |
| TG-074 | Optional FCP Workflow Extension for selection/handoff convenience; no duplicate colour engine or render-time agent. | TG-072 | Actual workflow capability test; extension cannot be claimed as an effect renderer. |
| TG-075 | Cross-host conformance/packaging matrix and disabled-unsupported-host behaviour. | TG-072,TG-073 | CPU/Metal/host tolerance and project-save/reopen evidence. |
| TG-076 | P5 release and editable-host limitations report. | TG-075 | G-P5; standalone remains usable without host plugins. |
| TG-077 | Research separately versioned within-shot lighting correction, Log and RAW photo/video inputs, wide gamut and HDR. | TG-071 | [Match Look 7–11](#document-27) and 25 capability checklist. Require lighting, profile, decoder, metadata, replay and export fixtures for each applicable route. Gate HDR delivery separately. |
| TG-078 | Grain/halation effect mathematics, deterministic seed/time mapping and spatial render implementation. | TG-071 | New engine version; tile/random-order/temporal/representability tests. |
| TG-079 | Learned reference or local VLM adapter with verified checkpoint/license/runtime and baseline comparison. | TG-056,TG-071 | Registry, held-out quality, hardware and no-content-change requirements. |
| TG-080 | Windows shell/media/GPU/packaging feasibility with portable bundle exchange. | TG-071 | Independent platform spec and actual runtime test; no Mac-parity claim by assumption. |

### 8. Parallel implementation lanes

After TG-002 freezes contracts, the CPU/render work (TG-003–005) can proceed alongside the content store (TG-006). TG-006 unblocks both SQLite (TG-007) and worker transport (TG-009). Durable jobs and recorded candidate handling then join the applicable coordinator and transport work. The native replay path joins renderer and coordinator proof. In P1, theme bootstrap can run alongside preview work and joins history at approval/feedback. In P2, audio can progress after import while context and playback work rely on the source index. In P3, early ranker work and mask/render work can progress independently until the combined evaluation. Use each task's explicit dependencies at every join.

Do not parallelize incompatible edits to the same schema or operation semantics. The contract owner proposes a change once, updates fixtures, then consumers adapt. Keep a short integration log of changed schema/engine versions and dependent tasks.

### 9. Implementation task record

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

---

# Document 17

## ThemeGrade — Coding-Agent Handoff

Planning revision 1.1.0. This is the canonical handoff for the specification and its native implementation.

### Current checkpoint

**12 December 2026 · current development build.** Work on branch `next-stages` in the `colourGrade` folder. `main` is the published branch. Fast-forward `main` from `next-stages` before pushing. The `.worktrees/colourGrade-p0-p4` worktree was removed on 13 December 2026. The packaged apps named below under `.build/` were deleted with it, so rebuild from the named commit when one is needed. Its text logs and reports are archived as described in [development evidence](../docs/development-evidence.md). The ad hoc tracking build in `dist/ThemeGrade.app` uses a modified `f66f16a` tree. Read the [latest verification results](../docs/development-evidence.md#lighting-and-camera-stages-16-to-22), [stage plans](#document-27) and [release gates](../docs/tg-071-release-readiness.md#gate-status-and-remaining-acceptance).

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

The native P2 build is maintained on `p0-p2` and runs from `dist/ThemeGrade.app`. P3 and P4 development used `p0-p4` in the former `.worktrees/colourGrade-p0-p4` worktree. The earlier `4aed82a` package at `.build/p4-mac-development-verified/ThemeGrade.app` verified still safety, offline replay, XPC worker recovery and VFR export. The `cb496fc` app established capability and Diagnostics agreement. The `a912bef` package is the exact G-P0 checkpoint. The primary `colourGrade` checkout owns the Git repository and earlier P2 evidence. Paths starting with `.worktrees/` are relative to that primary checkout. `docs/spec` points to the numbered specification directory.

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
| Next work | Prioritise A1 publication and live jobs. In parallel, collect rights-cleared moving footage and briefs for Match Look and review retained skin, brand and background detail after decoding the exports. T-UI-03 VoiceOver and system Reduce Motion remain open. The remaining P2 media and TG-068 presentation/performance checks are recorded in the linked [release audit](../docs/tg-071-release-readiness.md). Native CPU fallback, keyboard split, linked-source validation and the separate managed-copy review passed locally. The app only admits physical retirement for eligible still copies in fresh schema-3 libraries. Confirmed retirement is verified in synthetic coordinator tests. G-P3 needs authorized moving footage and held-out human judgments. The 54-requirement audit in `docs/tg-071-release-readiness.md` tracks the remaining desktop, privacy, portability and distribution gates. Live Final Cut work remains deferred. |

For replay and grading checks, inspect `apps/macos/ThemeGrade/Sources/StillWorkflowVerification.swift` and `VideoWorkflowVerification.swift`, then `tools/themegrade`. Read sections P1/P2 in 27 and G-P1/G-P2 in 23 for required evidence. For video export use `VideoExport.swift`, `ExportSnapshot.swift`, `packages/ThemeGradeMedia/Sources/VideoEncoder.swift` and `packages/ThemeGradePersistence/Sources/ExportRecovery.swift`. The repeated export logs are `.build/evidence/p2-60s-uhd.log` and `.build/evidence/p2-60s-portrait.log`.

For appearance locks, start with 05 section 5, 06 sections 7 and 8, and TG-051 in 16. Read `LocalGrades.swift` and `AppearanceLocks.swift` in persistence, `ColorRenderer.swift` in core, and `AppearanceLockFrameRenderer.swift` and `VideoAppearanceLockControls.swift` in the app. The combined packaged proof is under `.build/evidence/p4-workflow/` in `p0-p4`. Renderer timings are under `.build/evidence/p4-spatial/`. Earlier focused lock, helper and diagnostics checks are under `.build/evidence/p4-lock-analysis/`. For database migration consult `docs/tg-067-migration-recovery.md`, `LibraryMigration.swift` and the packaged archived replay. For sandboxed bundled analysis, see `apps/macos/AnalysisHost` and `packages/ThemeGradePlanning/Sources/BundledAnalysisHost.swift`. For tracked review, see 06 sections 4 and 5 and `docs/tg-048-native-publication.md`. For the host check, see 11 sections 5 and 6, `apps/macos/ThemeGrade/Sources/FCPEditorExportVerification.swift`, `FCPReturnWorkspace.swift` and `packages/ThemeGradePersistence/Sources/FCPXMLExportJob.swift`. Keep desktop checks in the existing main app window and use headless smokes for other builds.

### 1. What to give a coding agent

Resume from the checkpoint above and verify Git, the packaged app and its evidence. The original specification files and source register are available through `docs/spec/`. The implementation prompt below records the original starting sequence for a fresh checkout.

The first implementation does not need the user's camera, private footage, API key, Final Cut installation or a downloaded research model. It does need an appropriate development environment to build the Mac UI; portable core/worker/contract work can proceed elsewhere. Actual Mac/Metal/FCP gates must run on a Mac before being marked complete.

### 2. Copy-and-paste implementation prompt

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

### 3. Reading order by implementation task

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

### 4. First vertical slice in exact order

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

### 5. Required repository commands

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

### 6. Concrete defaults and what can be decided locally

The core stack, schemas, colour math, operation order, time representation, scope rules, feedback kinds, job lifecycle and export strategy are already decided. They are not questions to send back to the user at the start of coding. The user can later choose a provider/model and supply real footage for evaluation.

The coding agent may choose Swift type names, internal view decomposition, test-framework wrappers, UI spacing and efficient buffer allocation, provided the observable contracts stay intact. It may simplify a nonessential animation or postpone a cosmetic panel without changing phase acceptance.

The agent must not silently choose a different colour space, invert a different transfer function, replace full-RGB locks with a soft prompt, treat “selected” as “liked,” mix themes in an index, remove unsupported operations on import, or call a model during rendering. Those change product meaning and require a versioned decision.

### 7. Handling a non-Mac development host

A Linux/Windows coding environment can implement and run portable C++ CPU rendering, Python analysis, JSON contracts, SQL fixtures and bundle logic. It cannot validate SwiftUI/AVFoundation/Metal/FxPlug behaviour by inspection. Keep native interfaces real and buildable; report platform tests as pending and provide exact commands to run on the Mac.

Do not substitute a browser demo for the native application without an explicit scope change. A browser prototype could illustrate the workflow but would not satisfy the native media/export/plugin requirements. The user's M2 Pro is a target for later actual measurements; no benchmark should be inferred from its name. The RTX machine is optional research capacity, not a required service.

### 8. Handoff report after each coding session

Report the most important outcome first, followed by implemented task IDs, changes affecting behaviour, actual test evidence, known limitations and the next dependency-unblocked tasks. Link the real files/build artifacts. Include failures and unrun gates. A good checkpoint says “P1 still import/replay works; these numerical and persistence tests pass; video export has not been implemented,” rather than “the AI colourist is ready.”

If a future implementation needs a signing identity, provider credentials or actual editor access, finish all safe code/fixture work first and request only the specific missing input at that gate. Do not ask for those inputs before the deterministic first build is useful.

---

# Document 18

## ThemeGrade — Engineering Risks and Decision Triggers

Version: 1.0.0-spec. These are implementation risks to resolve with evidence, not claims that a prototype has already passed. Owners refer to repository responsibilities rather than people. Severity describes impact if the fault reaches a user; probability is deliberately not invented before implementation.

### 1. Release-blocking risks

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

### 2. Product-quality and delivery risks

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

### 3. Decisions requiring a new ADR

Create a new decision entry before changing the working colour space, profile semantics, operation order, recipe hash coverage, timebase representation, evidence eligibility, theme isolation, plugin portability format or source mutation policy. State the current problem, options, chosen behaviour, migration impact and fixture changes. A library version update that preserves semantics may be a lockfile change; an update that changes numerical results requires replay analysis.

An implementation may simplify UI arrangement, choose internal filenames or improve performance without an ADR when contracts and outcomes remain unchanged. Avoid asking the user to decide routine implementation details already covered by the specification.

### 4. Stop/go rules

Stop release when a source can be overwritten by a grading operation, a cancelled/stale result can apply, cross-theme evidence leaks, a protected region changes beyond its defined tolerance, a supported export loses timing/audio, or a schema migration can destroy the only valid project copy. These are correctness failures.

Keep an optional capability disabled when its benefit or runtime is unproven. Examples: learned ranker, cloud adapter, a particular tracking model, FCPXML feature outside the tested subset, or a new camera transform. A disabled optional capability must not block supported manual grading/replay.

Do not stop P0/P1 because the user has not supplied a camera profile, a large training corpus or provider credentials. Generated SDR fixtures and a labelled recorded planner are sufficient to implement and validate the initial foundation.

### 5. Risk review cadence

At each phase gate, update this register with status (`open`, `mitigated`, `accepted limitation`, `closed`), owner, evidence path and next action. A risk is mitigated by a test/report or a shipped constraint, not by a statement that a component “should handle it.” Preserve dated decisions so later coding agents can understand why a limitation exists.

The test IDs above are defined in [14_QUALITY_AND_TEST_PLAN.md](#document-14). Research uncertainties are documented separately in [20_RESEARCH_AND_SOURCE_REGISTER.md](#document-20); neither a vendor claim nor a paper benchmark proves this implementation works.

---

# Document 19

## ThemeGrade — Reference Fixtures and Executable Acceptance Cases

Version: 1.0.0-spec. This document supplies deterministic fixture-generation instructions, analytic expectations and state-machine cases. It does not pretend that real camera footage, model weights, reference film stills or completed render outputs are included in the specification pack.

### 1. Fixture classes and ownership

Fixtures are divided into three classes:

- Synthetic engineering inputs generated by the complete standard-library script below. They test parsing, arithmetic, versioning, isolation and rendering mathematics.
- Recorded planner responses with is_mock=true. They test application orchestration, never model intelligence.
- An authorized real-media evaluation corpus acquired later under 18. It is required for perceptual, temporal tracking and speed claims, but is not a dependency for implementing P0/P1.

05 owns colour mathematics and all C-series numerical expectations. 06 owns V-series time/mask expectations. This file owns central TG-F identifiers, portable input generation, execution steps and expected state changes. 13 owns native commands, RPC errors and job state transitions.

The fixture runner MUST report pass, fail or skipped_with_reason for each case. A skipped P0/P1 required fixture fails the corresponding release gate. A missing real VLM credential skips only the optional live-provider case; it must not turn a recorded response into an apparent live test.

### 2. Deterministic generator

Extract the following Python block verbatim as tools/generate_fixture_inputs.py. Run with Python 3.11 or the repository's pinned compatible runtime:

~~~text
python tools/generate_fixture_inputs.py --out build/fixtures
~~~

The generated RGB float file is an engine-level input, not an advertised product import format. Its four RGBf32 triples occupy 48 bytes. Before calling tg_render, the test loader expands each triple to RGBAf32 with alpha=1, creating a 64-byte four-pixel buffer, and supplies the checked FrameDescriptor plus source/clip identity, working_space_id=linear_rec709_d65, declared profile provenance and exact source time required by 04/05. For the still fixture the source time is ticks 0 at timescale 1. Never pass the 48-byte RGB blob as a 64-byte RGBA buffer. The PNG is a valid generated image for decoder tests. All referenced digests are computed from actual generated bytes. No artificial “a repeated 64 times” digest claims to identify a real file.

~~~python
import argparse
import hashlib
import json
import math
import pathlib
import struct
import zlib

def uid(n):
    return "0195ca00-0000-7000-8000-" + format(n, "012x")

def fixture_json(value):
    # Deliberately limited RFC8785-compatible fixture subset:
    # ASCII keys, finite numbers in fixed-point range, no integral floats.
    # Production code must use the reviewed general canonicalizer.
    def normalize(x):
        if isinstance(x, float):
            if not math.isfinite(x):
                raise ValueError("nonfinite fixture value")
            if x == 0 or x.is_integer():
                return int(x)
            if abs(x) < 0.000001 or abs(x) >= 1e21:
                raise ValueError("fixture subset excludes exponent numbers")
            return x
        if isinstance(x, list):
            return [normalize(v) for v in x]
        if isinstance(x, dict):
            if any(not isinstance(k, str) or not k.isascii() for k in x):
                raise ValueError("fixture keys must be ASCII")
            return {k: normalize(v) for k, v in x.items()}
        return x
    return json.dumps(normalize(value), ensure_ascii=False,
                      sort_keys=True, separators=(",", ":"),
                      allow_nan=False).encode("utf-8")

def png_chunk(tag, data):
    return (struct.pack(">I", len(data)) + tag + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff))

def make_rgb_png(width, height, pixels):
    assert len(pixels) == width * height * 3
    rows = b"".join(b"\x00" + pixels[y*width*3:(y+1)*width*3]
                    for y in range(height))
    return (b"\x89PNG\r\n\x1a\n"
            + png_chunk(b"IHDR", struct.pack(">IIBBBBB",
                                             width, height, 8, 2, 0, 0, 0))
            + png_chunk(b"sRGB", b"\x00")
            + png_chunk(b"IDAT", zlib.compress(rows, level=9))
            + png_chunk(b"IEND", b""))

def identity_ops():
    return [
        {"op_id": "exposure", "params": {"ev": 0}},
        {"op_id": "balance", "params": {"warmth": 0, "tint": 0}},
        {"op_id": "contrast", "params": {"amount": 1}},
        {"op_id": "curve", "params": {"y": [0, 0.25, 0.5, 0.75, 1]}},
        {"op_id": "split_tone",
         "params": {"shadow_rgb": [0, 0, 0], "highlight_rgb": [0, 0, 0]}},
        {"op_id": "saturation", "params": {"amount": 1}}
    ]

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    root = pathlib.Path(args.out).resolve()
    root.mkdir(parents=True, exist_ok=True)
    artifacts = []

    def add(data, media_type, role):
        digest = hashlib.sha256(data).hexdigest()
        rel = "objects/sha256/" + digest[:2] + "/" + digest[2:4] + "/" + digest
        target = root / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists() and target.read_bytes() != data:
            raise RuntimeError("digest collision or corrupt fixture")
        target.write_bytes(data)
        ref = {"sha256": digest, "relative_path": rel,
               "byte_length": str(len(data)), "media_type": media_type,
               "role": role}
        artifacts.append(ref)
        return ref

    # Byte-valued source image and a distinct source; exact hashes distinguish A/B sources.
    png_a = make_rgb_png(2, 2, bytes([99,99,99,137,137,137,
                                    188,188,188,225,225,225]))
    png_b = make_rgb_png(2, 2, bytes([100,99,99,137,137,137,
                                    188,188,188,225,225,225]))
    source_a = add(png_a, "image/png", "source")
    source_b = add(png_b, "image/png", "source")
    rgb = add(struct.pack("<12f", *([0.125,0.125,0.125] * 4)),
              "application/x-themegrade-rgbf32le", "source")
    mask = add(struct.pack("<4H", 65535,0,32768,65535),
               "application/x-themegrade-mask-u16le", "mask")
    confidence = add(struct.pack("<4H", 65535,65535,65535,65535),
                     "application/x-themegrade-confidence-u16le", "mask")

    recipe = {
        "schema_version": "1.0.0", "engine_version": "tg-color-1",
        "source_asset_id": uid(0x20), "clip_instance_id": uid(0x30),
        "input_profile_id": "srgb_display_v1",
        "working_space_id": "linear_rec709_d65",
        "output_profile_id": "srgb_display_v1",
        "global_ops": identity_ops(), "global_keyframes": [],
        "global_lut": None, "local_layers": [], "appearance_locks": []
    }
    identity = add(fixture_json(recipe), "application/json", "manifest")
    exposed_recipe = json.loads(fixture_json(recipe))
    exposed_recipe["global_ops"][0]["params"]["ev"] = 1
    exposed = add(fixture_json(exposed_recipe), "application/json", "manifest")

    mock = {
        "schema_version": "1.0.0", "proposal_id": uid(0x201),
        "context_id": uid(0x202), "expected_project_revision": "7",
        "base_grade_version_id": uid(0x101),
        "theme_id": uid(0x10), "theme_version_id": uid(0x11),
        "source_asset_id": uid(0x20), "clip_instance_id": uid(0x30),
        "status": "proposed",
        "candidates": [{
            "candidate_id": uid(0x203), "label": "Gentler contrast",
            "edits": [{"edit_type": "set_global_parameter",
                       "path": "/global_ops/2/params/amount",
                       "value": 0.9, "purpose": "aesthetic"}],
            "rationale": {"summary": "Reduce contrast.",
                          "evidence_ids": [uid(0x204)],
                          "edit_paths": ["/global_ops/2/params/amount"]}}],
        "needs_input": None,
        "planner_identity": {"adapter_id": "recorded_mock_v1",
                            "model_id": "recorded-fixture-contrast-001",
                            "is_mock": True}
    }
    mock_ref = add(fixture_json(mock), "application/json", "proposal")

    manifest = {
        "schema_version": "1.0.0",
        "generator_id": "tg-fixture-generator-1", "seed": 1729,
        "ids": {"project": uid(1), "theme_a": uid(0x10),
                "theme_a_v1": uid(0x11), "theme_b": uid(0x12),
                "theme_b_v1": uid(0x13), "source_a": uid(0x20),
                "source_b": uid(0x21), "clip_a": uid(0x30),
                "identity_grade": uid(0x101),
                "exposure_grade": uid(0x102)},
        "artifacts": artifacts,
        "named_inputs": {"source_a": source_a, "source_b": source_b,
                         "linear_rgb": rgb, "mask": mask,
                         "confidence": confidence,
                         "identity_recipe": identity,
                         "exposure_recipe": exposed,
                         "recorded_proposal": mock_ref},
        "render_vectors": [
            {"id": "C01", "linear_input": [0.125,0.125,0.125],
             "ev": 0, "expected_linear": [0.125,0.125,0.125]},
            {"id": "C02", "linear_input": [0.125,0.125,0.125],
             "ev": 1, "expected_linear": [0.25,0.25,0.25]},
            {"id": "C03", "linear_input": [0.25,0.25,0.25],
             "expected_srgb": [0.5370987304831942] * 3},
            {"id": "C04", "linear_input": [0.25,0.25,0.25],
             "expected_bt1886": [0.5612310241546865] * 3}
        ]
    }
    (root / "fixture-inputs.json").write_bytes(fixture_json(manifest))
    (root / "README.txt").write_text(
        "Synthetic inputs only. No renderer or AI result has been executed.\n",
        encoding="utf-8")
    for ref in artifacts:
        data = (root / ref["relative_path"]).read_bytes()
        assert hashlib.sha256(data).hexdigest() == ref["sha256"]
        assert str(len(data)) == ref["byte_length"]
    print(json.dumps({"artifact_count": len(artifacts),
                      "manifest": str(root / "fixture-inputs.json")}))

if __name__ == "__main__":
    main()
~~~

A generator run establishes only that fixture inputs and hashes exist. Passing the application tests requires the harness described below. The PNG's 8-bit encoded values are not treated as exact linear 0.125 samples; C01–C04 use the float buffer with explicit working-linear provenance. This prevents a false test caused by PNG quantization.

### 3. Baseline test state S0

The harness creates an isolated application data directory and builds S0 through native commands wherever the behaviour under test allows it:

1. Create themes A and B, each with an empty immutable version.
2. Create project P pinned to A/version 1.
3. Import generated source A as one still occurrence. Native decoding verifies the PNG, known sRGB declaration and actual content hash.
4. Create the still's synthetic shot and mapping interval [0,1) at timescale 1.
5. Save the identity recipe as immutable G0; accepted pointer remains null.
6. Capture the returned project revision as R. No test assumes that a particular number of setup commands produces revision 7.

The example RecordedPlanner document uses revision 7 as a format fixture. Before a stateful mock test, the harness creates a new frozen context using current R, reserves candidate IDs and generates an otherwise identical recorded response. This is labelled fixture instantiation, not rewriting the provenance of a previous real response.

Storage tests may seed a small database directly to isolate SQL constraints. Such snapshots are clearly marked test-only and cannot be imported as user projects. Every stateful fixture gets its own temporary directory and database; no fixture depends on a previous fixture's execution order.

### 4. Core serialization, colour and state fixtures

| ID / phase | Setup and exact action | Required result |
|---|---|---|
| TG-F001 / P0 | Validate a UUID with version nibble 4, an uppercase UUID, a 63-character digest and a digest containing g. | E_SCHEMA for each; no database command starts. Valid generated UUIDv7 IDs pass. |
| TG-F002 / P0 | Parse ticks “01”, “-0”, “+1”, “1e3”, “9223372036854775808”, and timescale 0. | E_SCHEMA; no rounding or float conversion. |
| TG-F003 / P0 | Compare 1/2 with 2/4 and select samples [0,1/2), [1/2,1). | Equality exact; t=1/2 selects the second sample; t=1 is outside. Serialized normalized 2/4 becomes ticks “1”, timescale 2. |
| TG-F004 / P0 | Run C01–C04 on CPU; output profile switches between the two declared profiles. | Match constants above within absolute encoded error 2e-6. Source/input provenance mismatch is rejected. |
| TG-F005 / P0 | Replace curve ordinates with [0,0.5,0.4,0.75,1], delete saturation or reorder contrast/exposure. | E_SCHEMA and no published output for every variant. |
| TG-F006 / P0 | Execute UPDATE and DELETE against an existing grade_versions row. | SQLite abort IMMUTABLE_ENTITY. Row and recipe digest unchanged. |
| TG-F007 / P1 | Select a candidate, save project, then export. | No grade_approved event, no approved example and no positive pairwise training observation. |
| TG-F008 / P1 | Approve G0 with scope=shot. | Accepted pointer and explicit approval event committed atomically; no theme-example membership added. |
| TG-F009 / P1 | Approve G0 with scope=theme, then CreateThemeDraft selecting that evidence. | ApprovedExample links original and result; draft version contains its ID. Project pin and theme default remain unchanged until their explicit commands. |
| TG-F010 / P1 | Materialize a valid proposal, then apply its chosen mapped candidate against R and G0 twice using the identical apply command ID. | No additional GradeVersion during apply, one semantic revision increment, same saved receipt on retry. |
| TG-F011 / P1 | Reuse that command ID after changing candidate value from 0.9 to 1.1. | E_CONFLICT/IDEMPOTENCY_MISMATCH; no second grade. |
| TG-F012 / P1 | Create a context at R; commit a manual edit; apply the old proposal. | E_STALE_CONTEXT; active grade is the manual edit and project revision does not advance for the rejected apply. |

Each fixture asserts row counts, affected IDs, before/after pointers and project revision, not merely an error message. The test runner must inspect results after closing and reopening the database where persistence is relevant.

### 5. Theme isolation and reproducible learning fixtures

TG-F013 creates two source descriptors and approved examples, one in A and one in B. Arrange B's descriptor to have distance zero from the query and A's to have distance 0.1. Query A/version 1. Expected: only A's example can be returned. Instrument the repository boundary so the worker receives no B example, raw descriptor or preference record. A post-filter of a globally ranked list fails the fixture even if its visible output happens to be A.

TG-F014 requests a B approved_example_id through an A PlanningContext. Expected: E_OUT_OF_SCOPE/THEME_MISMATCH before rendering. Direct insertion into theme_example_members with mismatched theme_id must fail the composite foreign key.

TG-F015 records “less yellow” as region scope over a face mask, then creates a new unapproved shot in the same theme. Expected: the region instruction remains in its own context; no active theme rule exists. A separate explicit theme_rule_confirmed event followed by draft construction is required to make a persistent rule.

TG-F016 approves G0 under theme version A1, creates A2 with an additional confirmed rule, activates A2 and pins a new project to it. Replay G0. Expected: recipe digest, mask revisions, engine version, output profile and backend render bytes remain those of G0. Existing project pins and accepted grade pointers remain unchanged until explicit user commands.

TG-F017 builds pairwise events over two candidate grades of the same generated PNG. A left choice at scope=theme is eligible when technical fingerprint, local layers, masks, locks and sample times are equal. Change source hash to generated source B: training eligibility becomes false with DIFFERENT_SOURCE. Change scope to shot: false with NON_THEME_SCOPE. Change technical exposure: false with DIFFERENT_TECHNICAL_CORRECTION. Change only aesthetic saturation: remains eligible. These rejection reasons are diagnostics, not new top-level API error codes.

TG-F018 creates left, right, tie and neither judgments. Expected targets are 1, 0 and 0.5; weights are 1, 1 and 0.5. Neither contributes zero ranker training rows and retains two rejection observations. A candidate_selected event contributes zero rows. Reversing presentation order swaps left/right IDs and produces the same pair preference after normalization.

TG-F019 records a comparison twice via the same command ID. Expected one event. Then records contradictory choices for the same immutable pair under two different explicit commands. Both remain auditable, but training excludes the unresolved pair. Revoking one event in a new theme version restores eligibility for the surviving event; the old theme's evidence manifest remains unchanged.

TG-F020 provides only two source groups. preference.train returns insufficient_evidence with counts and an inactive artifact/report; retrieval continues normally. The UI must not display “model calibrated” merely because training returned successfully.

TG-F021 constructs 32 deterministic comparison feature rows over eight unique source groups, using the fixed algorithm and seed in 07. Rows are generated as follows: for group g=0..7 and comparison j=0..3, source context is [1,(g+1)/10,0.5,0]; left candidate a=[0.5,0.1,0.5,0.9,(j+1)/5,0,0,0], right candidate equals left except saturation coordinate is (4-j)/5. The preferred label chooses lower saturation; equal cases are ties. A test-only direct feature manifest avoids claiming these artificial rows are human feedback. Expected: repeat training gives weights equal within 1e-8, identical source-group split and identical event ordering. Whether it passes activation is determined by the explicit gates, not hardcoded as a guaranteed success. The active-model tests separately inject a deterministic validation report to test accept/reject branching.

TG-F022 supplies validation reports at boundary values: accuracy 0.59 fails; accuracy 0.60 passes that gate; log-loss improvement 0.019 fails; 0.020 passes that gate. A passing numerical report with a failed protected fixture still cannot activate. With an incumbent model, better log loss but lower decisive accuracy fails. Report forgery from a model reply is rejected: only the trusted evaluation job's content-addressed result is admissible.

### 6. Appearance locks, masks and time ranges

TG-F023 uses an analytic current working-linear pixel C=[0.4,0.4,0.4] and pinned baseline B=[0.1,0.1,0.1]. For mask=1 the output is B exactly before encoding; for mask=0 the output is C. With mask integer 32768, coverage is 32768/65535 and each channel must equal (1-coverage)*0.4+coverage*0.1 within 2e-6 after the appropriate comparison conversion. Do not substitute 0.5 for that UNORM16 value.

TG-F024 uses two active masks with the same baseline digest: union is per-pixel maximum. Change one baseline digest while both masks exceed 1e-6 at a pixel. Expected E_LOCK_CONFLICT and no approved/exported result. Reordering locks cannot change the error.

TG-F025 asks the planner to remove an existing lock through a fabricated remove_appearance_lock edit. Expected E_SCHEMA/UNKNOWN_EDIT_TYPE. An authorized UnlockAppearance native command creates a new immutable grade; it does not mutate the baseline.

TG-F026 binds a local adjustment to source range [1/2,1). At t=1/2 it applies; at t=1 it does not. Render requests in order 3,0,2,1 and 0,1,2,3 must produce the same per-frame bytes on one backend. No sequential tracker advancement occurs during rendering.

TG-F027 uses the generated top-left mask sample and verifies orientation. The mask has coverage 1 at top-left, 0 at top-right, 32768/65535 at bottom-left and 1 at bottom-right. A vertical flip must fail. A mask from a different source asset, source hash, orientation digest or frame-index digest fails E_SCHEMA before compositing.

TG-F028 creates a MaskBundle with review_state=needs_review and requests final export. Expected export blocked with review intervals. Approving the exact revision/interval creates a new immutable approved manifest and digest, reusing mask plane blobs. Merely accepting one preview frame does not approve all samples. The mask review_event_id points to a native ProjectEvent; it creates no grade_approved or preference-training event.

For integration mask fixtures, instantiate the complete MaskBundle schema from 06. The generated plane bytes are real inputs; the harness must also generate and hash a real FrameIndex and orientation manifest. Do not insert fabricated digests into an otherwise “approved” bundle. Use manual creation_method and model_weights_digest=null; no model checkpoint is required.

TG-F045 covers signed intermediate RGB. Source [0.2,0.1,0.05] with global saturation=2 produces pre-clamp [0.28235,0.08235,-0.01765]. Applying an identity local layer at mask=1 must preserve those intermediate values; it must not clip the blue channel before the final gamut stage. The final output clamps only where 05 specifies. Separately, encode_srgb(-0.01) equals -0.1292, and identity-curve processing followed by sRGB decode returns -0.01 within the CPU gate. This is C16/C17 coverage and is required before enabling local layers.

TG-F046 materializes two candidates A/B from one frozen context. Expected: two immutable unapproved GradeVersions and a durable mapping; working/accepted pointers and semantic revision remain unchanged. The second candidate is not stale merely because the first materialized. Record a same-source pairwise judgment: both foreign keys exist and semantic revision remains unchanged. Apply B under the original frozen guards: its existing version becomes the working grade, with exactly one revision increment and no third version. A genuine manual edit inserted before apply must instead produce E_STALE_CONTEXT. Repeating the materialization command returns the original mapping.

TG-F047 renames theme A with its current metadata_revision, then retries a rename with the old metadata revision. The first increments metadata_revision once; the second is E_CONFLICT. Project semantic revision and all recipe/theme-version digests remain unchanged. Archiving A removes it from the ordinary picker while pinned replay still works.

TG-F048 duplicates A/version1 using mode=rules_only. Expected new theme/rule/confirmation-event IDs, copied_from provenance, zero approved examples, zero comparisons and no preference model in B. New B feedback cannot modify A. Unsupported copy modes return E_SCHEMA; a source version outside the explicit request cannot be substituted.

TG-F049 runs Add to theme with no trained ranker. Evidence, draft and valid theme activation succeed; the current project pin changes only at the final step. Interrupt after activation, then resume with the same macro ID: earlier steps are not duplicated. Insert a genuine manual edit before the pin: the macro reports pending_adoption, retains saved evidence/version, and leaves the project's changed grade/pin alone. Changing the active theme predecessor instead produces pending_predecessor; no silent rule merge occurs.

TG-F050 exercises the baseline resource admission boundary. Generate valid recipes/ancestor DAGs with exactly 8 local layers per recipe, 4 locks per recipe, 10,000 aggregate global/local keyframes, 128 distinct reachable RecipeV1 digests including the root, and baseline depth 16. Each exact-limit case passes the resource validator when its other invariants hold. In separate cases exceed exactly one bound by one: expected E_RESOURCE_LIMIT before preview compilation, candidate materialization or export enqueue. Shared baseline recipes count once; repeated references to one digest cannot exhaust the node budget. Mask/LUT manifests do not consume recipe-node slots. Zero-opacity layers still count. Use distinct valid UUIDs and generated canonical recipes to obtain distinct real hashes; no fabricated digest is accepted as a dependency. These are admission tests, not performance benchmarks.

TG-F051 tests 05 C18–C20 against a nonidentity base: exposure 0.4, warmth 0.1, tint -0.05, contrast 1.1, curve [0,0.2,0.5,0.8,1], zero split tones and saturation 0.8. With allowed_facets=[palette], only warmth/tint may change; ev, contrast, every curve ordinate, split tones, saturation and LUT identity must compare exactly equal to base. Assert each searched control lies inside the base-centered feasible intervals in 05. With any supported facets and strength=0, the returned OpsV1 is exactly the base and changed_paths is empty. skin_treatment returns E_OUT_OF_SCOPE and no candidate. Adding a local layer or lock also blocks the global fitter rather than losing that dependency. A curve-only fit returns a complete y array with unselected indices unchanged. Run on generated source/reference images; do not require a fit to improve an arbitrary image pair. For video, apply changed paths through 06's range compiler and verify the original values outside the chosen half-open range.

TG-F052 imports generated source B as a new manual reference into S0. ImportReferenceAsset creates source/project membership and a valid interpretation/preview, but no ClipInstance, GradeVersion, grade_approved event or ApprovedExample. SetReferenceSelection creates an immutable version with one selected frame, its options and source/profile digests, moves the project pointer, and increments semantic revision exactly once. The next recorded planning context contains that selected reference even with zero approved examples, labelled origin=manual_reference. It neither fabricates an approval nor retrieves another theme's history. In a transport fixture with eight source frames, three selected references and three optional source/result pairs, include the eleven mandatory images and only the first complete pair, for thirteen total; record the other pairs as omitted. Clearing references creates a new empty version while preserving the prior selection. A proposal produced under the older selection fails E_STALE_CONTEXT after the change. Retry selection with the same command returns the original version/receipt. A foreign project's asset membership alone fails E_OUT_OF_SCOPE until an explicit import grants membership in this project. GC and a bundle round trip retain reference media identities, all retained selection manifests and their derivatives despite zero ClipInstances for that reference asset.

TG-F053 freezes an ExportSnapshot with two generated clip bindings, one srgb_display_v1 recipe and one rec709_bt1886_zero_black_v1 recipe, exporting Rec.709. Missing output_conversion_plan_digest fails semantic validation; a plan omitting one clip or binding the wrong recipe also fails. A valid generated tg-export-linear-profile-1 plan and tg-encoding-1 settings manifest are in dependency_digests, which is sorted and duplicate-free. Each clip renders through final clamped working-linear before the common encoding: a linear 0.25 neutral pixel becomes approximately 0.5612310241546865 in every clip, within the CPU encoded tolerance. Do not apply a second transfer function to the sRGB-encoded value. Changing active grades, selected references or encoder defaults after enqueue cannot change the frozen snapshot or its resolved dimensions/audio settings. cfr_sample_hold with null frame_rate is E_SCHEMA. A mismatched preset/profile/capability in encoding settings is E_SCHEMA. This analytic/schema fixture establishes frozen-state and conversion semantics; an actual codec export still requires 10's media gates.

### 7. Artifact, crash and migration cases

| ID | Injected condition | Expected durable result |
|---|---|---|
| TG-F029 | Worker ArtifactRef has ../, absolute path, symlink escape, wrong length or wrong hash. | E_OUT_OF_SCOPE for path escape; E_IO for corrupted bytes. No canonical installation. |
| TG-F030 | Terminate app after blob installation but before SQLite BEGIN. | Previous state intact; unreferenced object is safely collectible after grace period. |
| TG-F031 | Terminate during transaction before COMMIT. | SQLite recovery exposes either the complete prior state or a committed transaction, never a half-linked version. |
| TG-F032 | Commit succeeded, UI acknowledgement lost, then retry same command. | Original receipt returned; no duplicate feedback or revision. |
| TG-F033 | Disk full during staging or final export write. | E_IO/DISK_FULL; previous project and finished exports intact; no completed output entry for partial file. |
| TG-F034 | Corrupt one recipe or mask blob after saving. | Hash failure; no fallback to newer version or silently different mask. |
| TG-F035 | Open database with a higher unknown user_version. | Read-only/error path; no downgrade writes. |
| TG-F036 | Import ZIP with duplicate entry, traversal or same UUID/different entity bytes. | Rejected before project creation; ID collision is E_CONFLICT/BUNDLE_ID_COLLISION. |
| TG-F037 | Export linked bundle, move original and import. | Relink by complete source hash; same filename/different bytes rejected. |
| TG-F038 | WAL-active backup while another project commit occurs. | Restored snapshot is coherent and its blob closure validates; no direct raw-file copy. |

Crash injection hooks are test-only explicit phase names in the coordinator transaction adapter. They must not ship as user-accessible controls. Tests inspect a fresh process/database connection after interruption rather than reading an in-memory success flag.

### 8. Planner and IPC cases

TG-F039 fragments the Content-Length header and a multibyte UTF-8 JSON body across every possible split position for a short message. Exactly one valid RPC message must result. Duplicate Content-Length, wrong byte counts, batches, numeric request IDs and stdout log contamination must fail according to 13.

TG-F040 returns a valid proposal for the wrong context, source, clip or theme. Each fails its corresponding guard and cannot create a working grade. Changed project revision returns E_STALE_CONTEXT; a foreign target returns E_OUT_OF_SCOPE.

TG-F041 cancels a running job before its success reply arrives. A late result cannot transition the attempt to succeeded or mutate grade/theme state. If success had already committed before cancellation, the response reports already_terminal and leaves the completed output present.

TG-F042 kills the worker mid-message. The attempt becomes interrupted, not succeeded. Retry has a new attempt_id and RPC ID with the same frozen input digest. Terminal attempt history is immutable.

TG-F043 runs RecordedPlanner and checks the entire application, logs and exported diagnostic report identify is_mock=true. A recorded response must not satisfy the live-provider acceptance checklist.

TG-F044 is optional live-provider transport validation. With an explicitly configured key/model, send the synthetic PNG and require one valid no_change/tool response under the capability probe. Record actual provider/model/API version and latency. Passing this fixture does not establish grading quality. No credential means skipped_with_reason=NOT_CONFIGURED, while manual/P1 tests continue.

### 9. Machine-readable case format and runner behaviour

Extract case metadata to fixtures/cases.json. Each entry contains id, phase, description, setup_id, required_capabilities, steps and assertions. setup_id is S0, renderer_unit or isolated_storage. A step contains action_type (native_command, worker_request, render, sql_mutation, crash_injection or inspect), a versioned payload and named capture keys. Assertions are equals, absent, count_equals, numeric_abs_error, digest_equals, error_code, revision_delta or row_unchanged. A capture reference is an object with exactly capture and path, resolved by the runner before invoking the application; it is never accepted on the application's wire.

Example:

~~~json
{
  "schema_version": "1.0.0",
  "id": "TG-F003",
  "phase": "P0",
  "description": "Half-open exact source-time boundary",
  "setup_id": "renderer_unit",
  "required_capabilities": ["rational_time_v1"],
  "steps": [
    {
      "action_type": "inspect",
      "payload": {
        "operation": "select_sample",
        "samples": [
          {"sample_index": 0, "pts": {"ticks": "0", "timescale": 1},
           "duration": {"ticks": "1", "timescale": 2}},
          {"sample_index": 1, "pts": {"ticks": "1", "timescale": 2},
           "duration": {"ticks": "1", "timescale": 2}}
        ],
        "requested_time": {"ticks": "1", "timescale": 2}
      },
      "capture": "selected_sample"
    }
  ],
  "assertions": [
    {"kind": "equals", "capture": "selected_sample", "path": "/sample_index", "expected": 1}
  ]
}
~~~

The application implementation must include the runner bindings and generated case JSON before a phase is marked complete. The descriptions above specify concrete operations and results; a test cannot pass merely because the generator emitted a file. Report the application commit, build configuration, engine/provider versions, device, fixture manifest digest, individual outcomes and skipped reasons. Keep synthetic correctness reports separate from human preference and real-footage performance results.

### 10. Completion evidence

P0 evidence includes schema parsing, executable SQL migration/triggers, generated artifact verification, exact time cases, analytic CPU cases and IPC parser tests. P1 includes real save/reopen, selection/approval distinction, theme isolation, explicit manual reference selection, facet/strength invariance and crash/idempotency checks. Resource-boundary admission applies in every phase that enables the affected capability. P3 adds masks, appearance locks and preference activation. P4 adds validated media and editor round trips from 10/11.

An accepted claim must name what was actually run. Do not call a preview “temporally stable,” a preference model “personalized successfully,” or a host export “identical” based only on these synthetic cases. Those claims need their separate evaluated corpus and tolerances.

---

# Document 20

## ThemeGrade — Research Review and Canonical Source Register

Version: 1.0.0-spec. Sources checked: **25 November 2026**. Source IDs below are shared across this pack. Commercial capabilities are reported from official documentation, not hands-on verification. Published results belong to their authors and experimental settings; none are ThemeGrade results.

### 1. Evidence policy and conclusions

This is a targeted engineering/product review, not a systematic literature review or patent search. It establishes relevant prior work, implementation options and known availability limits. It does not establish that an idea is unique, commercially unrestricted or superior to competing software.

Four conclusions shape the specification:

- Conversational grading, reference matching, saved styles and context-dependent look reuse already have direct commercial precedents [S01–S06].
- Personalised editing from approved adjustments and comparative preferences has both product and research precedents [S07–S08, S11–S13].
- Executable colour transforms and tool-controlled editing provide credible ways to preserve content and editability [S14–S19]. They do not eliminate colour-management, masking or temporal problems.
- Some attractive research methods have unavailable or restricted artifacts. The first runnable implementation must therefore use a deterministic colour engine, manual controls, baseline reference fitting and structured memory without needing a paper checkpoint [S11, S15, S22].

The proposed contribution is the integrated implementation and measured behaviour: explicit theme boundaries, limited-feedback adaptation, local/temporal constraints, reproducible recipes and reliable editor exchange. Whether any part constitutes a publishable research contribution depends on the experiments in document 15 and a later focused literature review.

### 2. Direct products and disclosed architecture

#### S01 — Colourlab Ai 4 Styles and Learn

Primary source: [Styles, style references and rules](https://docs.colourlab.ai/user-guide/left-panel).

The documentation describes saved/exportable styles, a Learn operation, captured grade adjustments, distinct look/similarity references and applicability rules by scene/bin, shot type and location. One style is active per project. This directly overlaps reusable theme logic. The described operation establishes stored examples/offsets/routing; it does not by itself establish neural fine-tuning from every click. Relevant documents: 01, 03, 07, 15.

#### S02 — Colourlab automatic per-clip reference selection

Primary source: [Colour Grade panel](https://docs.colourlab.ai/user-guide/color-grade). Supporting source: [First grade workflow](https://colourlab.ai/learn/first-grade).

Auto-reference chooses among style references for each clip, rather than applying one reference indiscriminately. The workflow includes user refinement and saving a learned style. This is an established baseline for scene-aware reuse; no comparative quality or temporal guarantee is inferred.

#### S03 — Colourlab language-model orchestration

Primary sources: [Claude and MCP](https://colourlab.ai/technology/claude-mcp), [AI Grading panel](https://docs.colourlab.ai/user-guide/ai-grading).

Official material separates language-model coordination from local image tools and documents conversational look suggestions. Its supported Resolve automation example is fetch, balance and push; the full operation set depends on installed versions. This supports the planner/tool architecture, while preventing a claim that using an LLM to operate grading tools is new.

#### S04 — Colourlab data flow

Primary source: [Privacy policy, sections 3.4–3.6](https://docs.colourlab.ai/about/privacy-policy), effective 7 May 2026.

The policy describes optional still-image analysis through OpenAI, descriptions/embeddings stored locally, Claude orchestration receiving prompts/context/project metadata, and local media processing. It is evidence of disclosed data flow, not an independent audit or proof that every mode is offline. ThemeGrade's own transmission contract must be implemented separately.

#### S05 — Proprietary perceptual analysis and preference claims

Primary sources: [Colourlab research](https://colourlab.ai/research/), [Image intelligence](https://colourlab.ai/technology/image-intelligence).

Colourlab describes proprietary perceptual neural analysis and intent learning informed by references and prior decisions. It explicitly says research summaries do not disclose proprietary methods and are not presented as peer-reviewed papers. Exact network design, training data, preference objectives, memory architecture and negative-feedback adaptation remain unknown from these sources. Do not describe the proposed ThemeGrade architecture as a reverse engineering of this system.

#### S06 — fylm.ai neural grading and reference tools

Primary sources: [NeuralToneAI](https://fylm.ai/neuraltoneai/), [AI Colour Match](https://fylm.ai/ai-colour-match/).

The product documents supplied colourist models, image-context grading, manual refinement, batch use, reference matching and LUT generation from before/after pairs. Public material reviewed does not specify a persistent per-user model trained on chat corrections or rejected alternatives. That uncertainty is not proof the product lacks every such feature. Performance/speed claims on the site are vendor claims.

#### S07 — Imagen personal editing profiles: photo-adjacent

Primary source: [Personal AI Profiles](https://support.imagen-ai.com/hc/en-us/articles/6069711141009-What-is-a-Personal-AI-Profile).

The documentation describes models learned from edited photos and editing settings, recommends separate profiles for separate styles, and excludes local masks/cropping/retouching from profile training. It says a profile does not select a different style from the photography type. This is a personalised still-photo precedent, not evidence of video tracking or temporal consistency. A finished JPEG alone does not supply the editing metadata that this product expects.

#### S08 — Imagen learning from final corrections

Primary sources: [Adding final edits](https://support.imagen-ai.com/hc/en-us/articles/20420383065373-Add-final-edits-to-train-your-AI-Profile), [Training an existing profile](https://support.imagen-ai.com/hc/en-us/articles/6069799037457-When-and-how-to-train-your-Personal-AI-Profile).

Users can upload final corrected settings and later retrain a profile. The documented sample thresholds are product-specific; they are not universal lower bounds or promises for ThemeGrade. This separates actual learned parameter prediction from a saved preset or retrieved example.

#### S09 — Colourlab Final Cut Pro exchange

Primary source: [Final Cut Pro workflow](https://colourlab.ai/workflows/final-cut-pro/).

The documented route uses XML plus rendered media. Grading is baked into returned clips rather than returned as editable Final Cut effects. It also lists limitations for multicam and titles. This informs a practical baseline, not permission to silently drop unsupported elements in ThemeGrade.

#### S10 — Colourlab DaVinci Resolve exchange

Primary source: [DaVinci Resolve workflow](https://colourlab.ai/workflows/davinci-resolve/).

The page distinguishes Studio's direct fetch/push node workflow from rendered OTIO returns and explains transfer limitations. Repeated pushes overwrite affected grades. Some older beta documentation conflicts with newer workflow pages, so actual installed-version behaviour requires testing. ThemeGrade's v1 promise is its own tested subset, not parity with these connections.

### 3. Research methods, limitations and artifact status

#### S11 — RefRetouch: personalised retouching without test-time fine-tuning

Primary sources: [Author project page](https://tememuruts.github.io/RefRetouch-Project-Page/), [paper record](https://arxiv.org/abs/2602.17044).

The method encodes before/after retouching differences into a latent and retrieves relevant examples for a new image. The project describes a colour-space MLP that can be sampled into a LUT. This motivates storing original/result pairs and retrieving by adjustment-relevant similarity. It is principally image retouching, not evidence of tracked local video edits. **The checked project page says code is to be released.** RefRetouch must not be a required dependency or represented as already executable here. Publication metadata inconsistencies are not used to infer a release date.

#### S12 — Learning Personalized Photographic Style from Pairwise User Preferences

Primary source: [Author project and PPSD links](https://hello-jinwoo.github.io/pps/).

The work studies comparative photographic preferences, with user-specific decoding, preference embeddings and exemplar-conditioned baselines. It supports collecting same-source comparisons and evaluating held-out preferences. The project links a dataset; no dataset was downloaded for this pack, and its usable terms/artifacts must be checked before ingestion. Still-image preference evidence does not establish how many comparisons a particular video user needs or whether themes remain isolated.

#### S13 — Sequential Line Search for Efficient Visual Design Optimization by Crowds

Primary sources: [SIGGRAPH 2017 author page](https://koyama.xyz/project/sequential_line_search/), [author code](https://github.com/yuki-koyama/sequential-line-search).

The method turns a multidimensional visual design search into sequential one-dimensional preference queries using Bayesian optimisation. The code repository is MIT-licensed and has C++/Python interfaces. It is an optional candidate-selection research baseline, not the mandatory v1 ranker. Its demonstration setting does not establish automatic semantic-region selection, cross-scene style transfer or convergence for ThemeGrade's larger parameter space.

#### S14 — JarvisArt: intelligent photo-retouching agent

Primary sources: [NeurIPS 2025 proceedings](https://proceedings.nips.cc/paper_files/paper/2025/hash/4ac4365b98bc242acd5ab974a05c68a8-Abstract-Conference.html), [author repository](https://github.com/LYL1015/JarvisArt).

The paper coordinates professional retouching tools through a multimodal agent and describes supervised/post-training stages and an Agent-to-Lightroom Protocol. The repository exposes inference, training/evaluation information and model/data links. This supports tool-based, interpretable editing as prior work. It is photo/Lightroom-centred; its reported metrics are not evidence of video temporal quality or native FCP compatibility. Code, weights, base-model terms and dataset rights need separate artifact review.

#### S15 — AceTone: conditional LUT generation

Primary sources: [paper](https://arxiv.org/abs/2604.00530), [official implementation](https://github.com/martian422/AceTone), [preview checkpoint](https://huggingface.co/Vivre/AceTone-3B-PST-Preview).

The paper predicts tokenised 3D LUTs conditioned on language or reference images. The repository exposes a tokenizer, model/training/evaluation code and a preview model link. The checked checkpoint card has little descriptive content. A public preview is not evidence that every text-guided/reference-guided capability or full paper checkpoint is released and validated. Keep it optional until its exact supported inputs, artifacts, licences, memory use and outputs are tested. A global LUT cannot encode an object-specific mask.

#### S16 — Video Color Grading via Look-Up Table Generation

Primary sources: [ICCV 2025 paper record](https://arxiv.org/abs/2508.00548), [author repository](https://github.com/seunghyuns98/VideoColorGrading).

The framework generates a reference-conditioned LUT through diffusion and describes text-driven lower-level adjustments. The repository provides inference/training code and pretrained-weight links. This is a direct video/reference baseline and evidence that generating a transform can preserve structure. It does not establish freedom from all source flicker or arbitrary local tracking errors. Repository Apache-2.0 status must not be assumed to clear every external training video, LUT, dependency or downloaded weight.

#### S17 — Temporal Consistent Semantic Video Color Transfer from Multiple References

Primary source: [CVPR 2025 Workshop paper](https://openaccess.thecvf.com/content/CVPR2025W/CVEU/html/Kar_Temporal_Consistent_Semantic_Video_Color_Transfer_from_Multiple_References_CVPRW_2025_paper.html).

Kar and Su address semantic correspondence and temporal consistency, including an online-training approach. It motivates testing semantic-region matching and real moving footage. Public paper access was verified; a production-ready licensed implementation/checkpoint was not established in this review. No performance or suitability for the user's hardware is inferred.

#### S18 — SAM 2 / SAM 2.1

Primary source: [Meta official repository](https://github.com/facebookresearch/sam2).

SAM 2 supplies promptable image/video segmentation with streaming memory and click/box video interaction. SAM 2.1 checkpoints are linked. The repository specifies Apache-2.0 for checkpoints/training/demo code, with additional third-party notices. It is a candidate mask adapter, not a colourist or relighting model. Its published GPU speed is not a Mac benchmark; device support, memory, occlusion handling and correction workflow require validation. Sequential tracking belongs before rendering, not inside a random-access host callback.

#### S19 — Image-adaptive 3D lookup tables

Primary sources: [Zeng et al. paper](https://arxiv.org/abs/2009.14468), [author implementation](https://github.com/HuiZeng/Image-Adaptive-3DLUT).

A small network predicts weights for learned basis LUTs from a reduced input; the resulting transform applies to full-resolution pixels. This supports separating analysis cost from render resolution. The older repository's dependencies require porting review. Its enhancement targets and device timings do not establish personalised cinematic preference or performance on the user's Mac. A reimplementation of the idea still needs independent training/data rights if training is attempted.

#### S20 — OpenColorIO

Primary source: [OpenColorIO](https://opencolorio.org/).

OCIO provides colour-management infrastructure and configuration-based transforms. It is a later adapter option, not an excuse to infer missing camera metadata. Pin both library and configuration; a matching library version with a different config can produce different pixels. V1's narrow SDR engine remains explicit and independently tested.

#### S21 — ACES

Primary source: [Academy ACES documentation](https://docs.acescentral.com/).

ACES distinguishes input, working/look and output transforms. These concepts inform pipeline boundaries and future camera/HDR work. This pack does not claim its initial SDR pipeline is an ACES implementation or that installing ACES reconstructs clipped footage.

#### S22 — VeraRetouch

Primary source: [Official repository](https://github.com/OpenVeraTeam/VeraRetouch).

The project documents reference retouching, LUT acceleration and macOS/iOS/Live Photo demonstrations. Its code is Apache-2.0, while its stated model-weight terms limit use to academic research and prohibit commercial use. It is relevant prior work and an optional research comparison; the weights are excluded from the default product build. A Live Photo demonstration is not proof of long-clip or multishot temporal reliability.

S23–S29 are reserved. IDs are not renumbered when new references are added.

### 4. Platform, format and dependency references

The following are authoritative specifications or official implementation documentation. They define capabilities; they do not prove ThemeGrade's unbuilt adapters conform.

| ID | Primary source | Claim supported / implementation boundary |
|---|---|---|
| S30 | [Apple FCPXML reference](https://developer.apple.com/documentation/professional-video-applications/fcpxml-reference) | Exchange structure for assets, edits and metadata. FCPXML represents a subset, not an entire native library. Freeze and validate the supported version/DTD. |
| S31 | [Apple FxPlug](https://developer.apple.com/documentation/professional-video-applications/fxplug) | Custom image-effect integration for Final Cut/Motion. Separate later wrapper, not a workflow-extension feature. |
| S32 | [Apple Workflow Extensions](https://developer.apple.com/documentation/professional-video-applications/workflow-extensions) | In-editor workflow UI and exchange. It does not replace a pixel-rendering effect. |
| S33 | [Apple custom LUTs](https://support.apple.com/en-by/guide/final-cut-pro/ver24f966423/mac) | Custom LUT effects and explicit input/output interpretation. Import support does not make a LUT carry masks or temporal state. |
| S34 | [OpenFX rendering](https://openfx.readthedocs.io/en/main/Reference/ofxRendering.html), [thread safety](https://openfx.readthedocs.io/en/main/Reference/ofxThreadSafety.html) | Hosts can issue concurrent renders and abort work. An effect must implement its declared safety level and cannot assume sequential frame requests. |
| S35 | [Blackmagic Resolve colour tools](https://www.blackmagicdesign.com/products/davinciresolve/color) | Shot matching, primary/secondary tools and region selection are existing capabilities. This is not proof of a particular scripting API. |
| S36 | [Swift/C++ interoperability](https://www.swift.org/documentation/cxx-interop/) | Supported mixed-language patterns and constraints. Use a narrow tested renderer boundary. |
| S37 | [AVFoundation overview](https://developer.apple.com/av-foundation/) | Native audiovisual reading, writing, playback and metadata infrastructure. Probe actual codec/profile capability. |
| S38 | [SQLite WAL](https://www.sqlite.org/wal.html), [copyright](https://www.sqlite.org/copyright.html) | WAL behaviour and public-domain library status. Use supported local storage and a tested patched build. |
| S39 | [JSON-RPC 2.0](https://www.jsonrpc.org/specification) | Request/response/error/notification semantics. Content-Length framing and job lifecycle are additional ThemeGrade contracts. |
| S40 | [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785) | JSON canonicalisation for stable hashes. Parser/number restrictions still require explicit enforcement. |
| S41 | [RFC 9562](https://www.rfc-editor.org/rfc/rfc9562) | UUID format, including UUIDv7. UUIDs are identifiers, not content hashes. |
| S42 | [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339) | Timestamp syntax. Media timing remains rational ticks, not wall-clock strings. |
| S43 | [JSON Schema 2020-12](https://json-schema.org/draft/2020-12) | Schema vocabulary. Runtime validators must explicitly enforce formats and semantic invariants. |
| S44 | [Python 3.11 documentation/licence](https://docs.python.org/3.11/license.html), [3.11.18 release](https://www.python.org/downloads/release/python-31118/) | Runtime train, concrete source-only release and PSF terms; bundled components have their own notices. Exact artifact hash is recorded at build. |
| S45 | [NumPy 1.26.4 release](https://numpy.org/doc/stable/release/1.26.4-notes.html), [licence](https://numpy.org/doc/stable/license.html) | A known Python-3.11-compatible numerical baseline and BSD-style terms. Not a claim it is the latest or tested here. |
| S46 | [CMake 3.30.9 announcement](https://discourse.cmake.org/t/cmake-3-30-9-available-for-download/14241), [licence](https://cmake.org/licensing/) | A concrete build-tool baseline and BSD-3-Clause licensing. |
| S47 | [FFmpeg legal/build guidance](https://ffmpeg.org/legal.html) | Licence obligations depend on enabled components. Optional media tooling must record its actual build, not just the name FFmpeg. |
| S48 | [PyTorch previous versions](https://pytorch.org/get-started/previous-versions/), [licence](https://github.com/pytorch/pytorch/blob/main/LICENSE) | Optional inference-runtime version combinations and upstream terms; not a licence for separately downloaded weights. |
| S49 | [pytest licence](https://docs.pytest.org/en/stable/license.html), [8.3.5 package](https://pypi.org/project/pytest/8.3.5/) | Development test-runner terms and a candidate pin. Native tests remain usable without a model framework. |
| S50 | [OpenCV licence](https://opencv.org/license/), [headless 4.10.0.84 package](https://pypi.org/project/opencv-python-headless/4.10.0.84/) | OpenCV 4.5+ uses Apache-2.0; bundled codec/third-party components need separate identification. Developer tests only; the app doesn't include it. |
| S51 | [Apple Image I/O](https://developer.apple.com/documentation/imageio), [VideoToolbox](https://developer.apple.com/documentation/videotoolbox) | Native image decoding/metadata and video codec services. Query capabilities and validate colour handling. |
| S52 | [MIT–Adobe FiveK](https://data.csail.mit.edu/graphics/fivek/) | RAW images, expert edits and associated research licences. Not a default product asset set. |
| S53 | [PPR10K official repository](https://github.com/csjliang/PPR10K) | Portrait-retouching dataset with human-region masks/group structure. Dataset agreement says non-commercial research, distinct from project-code Apache terms. |
| S54 | [SQLite 3.51.3 release](https://www.sqlite.org/releaselog/3_51_3.html) | A concrete release containing the WAL-reset fix described in S38. Proposed minimum baseline, not a statement of latest version. |
| S55 | [jsonschema 4.23.0 package](https://pypi.org/project/jsonschema/4.23.0/) | Draft 2020-12 support and MIT terms. Format checking must be explicitly activated; semantic validation remains necessary. |
| S56 | [Anthropic Messages API](https://platform.claude.com/docs/en/api/messages/create) | Optional native provider-adapter transport and message structure. Exact model/capabilities belong to the implementation registry, not an assumed permanent API response. |
| S57 | [Anthropic vision guide](https://platform.claude.com/docs/en/build-with-claude/vision) | Image-input preparation and supported vision workflow for an optional planner. Sending representative frames is distinct from uploading full video. |
| S58 | [Zhuo and Sim, 2011](https://dblp.uni-trier.de/rec/journals/pr/ZhuoS11.html), [Polyblur](https://arxiv.org/abs/2012.09322) | Measuring blur from how much edges weaken when blurred again, and reversing mild blur with a small filter. Used in N21. No code was copied. |
| S59 | [Guided image filtering](https://people.csail.mit.edu/kaiming/eccv10/index.html) | Separating fine texture from strong edges. Used in N21. No code was copied. |
| S60 | [The perception-distortion tradeoff](https://arxiv.org/abs/1711.06077) | Why images that look sharper can be less faithful. The reason N21 uses no generative model. |

### 5. Claims that remain hypotheses

There is no verified evidence in this review that ThemeGrade will need fewer corrections than Colourlab, that a particular number of user examples is sufficient, that all creative preferences can be captured by a small ranker, or that an M2 Pro will meet a particular full-resolution frame rate. These are experiment questions.

The review did not establish a complete public account of commercial systems' use of negative feedback, persistence of conversational corrections or preference-model updates. Do not convert that gap into “competitors cannot do this”. Similarly, the existence of an academic code repository does not demonstrate production robustness, suitability for redistribution or support for every mode described in its paper.

### 6. Maintaining this register

For each implementation adoption, add the exact artifact URL, revision/tag, SHA-256, fetched date, licence text location, tested platform and capabilities. Preserve this checked-date snapshot; add a dated update rather than rewriting past availability claims without explanation. If a source changes or disappears, distinguish a locally archived permitted record from a live source.

Performance or superiority claims require a pointer to a reproducible ThemeGrade experiment, not only a research citation. Package release notes should use source IDs for borrowed ideas and describe independent implementation decisions plainly. The source register guides engineering; it does not replace the artifact/licence manifest in document 21.

---

# Document 21

## ThemeGrade — Dependencies, Artifact Provenance and Reproducible Builds

Version: 1.0.0-spec. Date: 2026-11-25. This is an implementation selection and verification plan. No dependency installation, model execution or application build has been performed by writing this document. Canonical architecture is fixed in document 02; this file specifies how to make that architecture reproducible without making research availability a launch dependency.

### 1. Dependency profiles

Separate four profiles so that a broken optional model cannot prevent a user from opening a project or exporting an accepted grade.

| Profile | Includes | Must work without |
|---|---|---|
| Core developer | SwiftUI/coordinator, C++ CPU renderer, Metal renderer, native media adapters, SQLite, small Python worker and schema tests | Model weights, API keys, Final Cut Pro, Resolve, network access after bootstrap |
| Product runtime | Signed app, supported native frameworks, bundled worker/runtime, approved numerical/schema dependencies | A developer Python/Conda environment, shell PATH configuration, commercial editor or cloud account |
| Optional intelligence | Explicitly configured provider adapter or individually installed local model adapter | Being imported by core startup code; modifying project state outside coordinator commands |
| Research/evaluation | Isolated experiment environments, public methods/datasets with verified terms, reproducible benchmark tools | Inclusion in the product bundle or activation in normal projects |

The core path includes manual adjustments, original/result comparison, baseline reference fitting, theme memory/replay and deterministic recorded planner fixtures. Recorded fixtures are labelled simulation and never represented as live AI inference. Native rendering and project recovery remain available if the analysis worker fails to start.

### 2. Proposed baseline versions

These are **candidate reproducibility pins**, selected as concrete starting points. They are not claims of current latest releases or tested compatibility. The implementation must resolve full transitive locks and pass the install/build gates below before marking a profile supported. A justified update to a candidate pin is a documented dependency change, not a reason to stop implementation indefinitely.

| Dependency | Proposed baseline / required capability | Role and verification |
|---|---|---|
| macOS | Deployment target 14.0; Apple Silicon | Runtime availability checks for each API. Build host requirements may be newer than the deployment target. |
| Swift | Swift 6 language mode; exact Xcode/Swift build frozen in manifest | SwiftUI shell, concurrency boundaries and coordinator. Verify strict concurrency diagnostics and C++ interop [S36]. |
| C++ | C++20; Apple Clang from pinned toolchain | Portable render core. No unspecified fast-math behaviour in the reference path. Record compiler flags and standard library. |
| Metal / Apple frameworks | SDK bundled with the pinned Xcode; runtime feature probing | Metal kernels, Image I/O, CoreMedia/CoreVideo, AVFoundation/VideoToolbox. SDK headers do not guarantee a runtime codec is available [S37, S51]. |
| CMake | 3.30.9 candidate | Build portable core/tests and compile commands. Native app integration may use generated project/SwiftPM targets, but renderer options stay consistent [S46]. |
| SQLite | Bundled 3.51.3 candidate; a later verified patched build is acceptable through lock update | WAL, transactions, migrations, backup and content references. Do not depend on the unspecified system SQLite version [S38, S54]. |
| CPython | 3.11.18 candidate | Analysis worker. Official 3.11 security releases are source-only; the distribution must build or obtain a separately verified relocatable runtime, not assume an official current macOS installer exists [S44]. |
| NumPy | 1.26.4 candidate | Small-array statistics, fitting, retrieval features and ranker math. Compatible Python range includes 3.11; prove numerical equivalence against fixtures [S45]. |
| jsonschema | 4.23.0 candidate | Draft 2020-12 validation in worker/tests. Explicitly enable format checks and custom semantic constraints; installing the library alone does not enforce them [S55]. |
| pytest | 8.3.5 candidate; development only | Python contract, numerical and workflow tests. Native tests must not require PyTorch [S49]. |

SQLite's official WAL documentation identifies a rare reset race fixed in 3.51.3, with named backports for older branches [S38, S54]. The design already has one native coordinator owning writes; pinning a fixed library is additional reproducibility, not permission to introduce worker writes. The packaged app must log the actual loaded SQLite version during diagnostics.

The first implementation should avoid extra Swift/C++ libraries when native APIs and a small tested boundary suffice. Adding a dependency requires a concrete capability justification, not a general preference for a larger framework. Do not add a web server merely for local worker IPC.

### 3. Required capability checks

#### Native build

The build must compile a C++20 function, call it through the selected Swift bridge, render a float fixture on CPU and Metal, and report the numerical deltas required by document 05. Verify SDK/API availability with the macOS 14 deployment target. A successful compile on a newer OS alone does not establish support for older supported systems.

The boundary must define buffer ownership, row stride, channel layout, alpha convention, profile, orientation and error handling. Never let an implicitly converted platform image decide these properties differently across backends. C++ exceptions and Swift errors must have a documented translation boundary.

#### Python worker

The worker must start from an explicit app-relative executable path, complete protocol negotiation, validate a request, read an authorised content-addressed input and return a bounded proposal. It must not rely on the user's activated Conda environment, `PYTHONPATH`, default shell or current working directory. Stdout is reserved for framed protocol messages; diagnostics go to stderr or the approved log channel.

The numerical profile needs only the dependencies above. A NumPy-based baseline and regularised ranker do not require PyTorch, CUDA, Transformers, a vector database or a language-model download. If any optional package is missing, capability discovery reports that limitation without failing unrelated methods.

#### Media and storage

Native media adapters must probe supported codec/profile combinations and exercise fixtures from document 10. Image I/O decoding must retain or explicitly convert colour metadata. A file extension is not proof of colour space, bit depth or decoder support.

SQLite builds must support the schema features actually used and must pass migration/rollback/backup tests. Use the same bundled library for the coordinator's database accesses. Worker Python's `sqlite3` module must not open the canonical database, even if its own linked SQLite version happens to be newer.

### 4. Optional dependencies and alternatives

| Candidate | Capability and integration status | Default fallback |
|---|---|---|
| Cloud VLM adapter | Optional bounded planning using selected frames/context. Provider/model is pinned in configuration and capability-tested; API credentials are never needed for core tests. | Manual controls, saved recipes, reference fitting, recorded development planner. |
| PyTorch 2.5.1 + torchvision 0.20.1 | Candidate isolated research/inference combination, not a current-latest claim. Verify required operators on CPU/MPS or separately on CUDA. Do not silently run unsupported CUDA code on a Mac [S48]. | Adapter unavailable; other grading remains operational. |
| SAM 2.1 | Candidate segmentation/tracking adapter with official checkpoints. Pin repository revision, model config, weight hash and device behaviour. Benchmark before product support [S18]. | Manual masks, manual keyframes and the baseline tracking implementation defined in document 06. |
| OpenCV headless 4.10.0.84 | Developer environment only, as the comparison for ThemeGrade's own tracking routine from document 06 [S50]. The app doesn't include it. | Every build tracks masks without it. |
| OpenColorIO | Later colour-management adapter. Exact library/config version chosen with a validated camera/HDR capability, not installed speculatively [S20]. | Explicit supported SDR pipeline; reject unverified profiles. |
| FFmpeg | Optional benchmark/transcode tool; not required for the native default runtime. Pin exact executable, build flags, linked libraries and provenance [S47]. | AVFoundation/VideoToolbox supported formats. |
| Sequential line search | Optional preference-query baseline, MIT-licensed author code plus its actual transitive dependencies [S13]. | Deterministic candidate variation and the v1 regularised ranker. |

A remote provider SDK is optional; an adapter may use the documented HTTPS API through the native networking stack. This avoids introducing an entire Python SDK solely for transport. The adapter must still implement timeouts, bounded media, schema validation and explicit error translation from document 08. Provider availability is checked at configuration/use time, not used as a startup dependency.

The native app, FxPlug and OFX wrappers share the same renderer/recipe semantics but have separate host SDK build profiles. FxPlug and OFX are P5, not requirements for the first standalone release. Workflow Extensions are an additional UI/exchange surface, not a replacement rendering backend [S31–S34].

### 5. Research artifact adoption matrix

| Method | Public status checked 25 November 2026 | Allowed implementation treatment |
|---|---|---|
| RefRetouch | Author page still says code to be released [S11]. | Literature-informed optional design only. No required import, invented checkpoint URL or claim of a reproduced result. |
| AceTone | Code/tokenizer and a preview model are linked; complete capability coverage is unverified [S15]. | Separate experiment after exact artifact/licence/input checks. A preview must not be presented as the full evaluated paper release. |
| VideoLUT | Official code and pretrained-weight links exist [S16]. | Optional reference baseline; check weights/dependencies/data rights separately from repository licence. |
| JarvisArt | Code, model/data links and training/evaluation information exist [S14]. | Photo-agent research adapter/baseline; not a native video/FCP integration. |
| SAM 2.1 | Official code/checkpoints and stated terms exist [S18]. | Candidate optional mask adapter after device/memory and reliability gates. |
| VeraRetouch | Code Apache-2.0; weight terms expressly academic-research-only [S22]. | Keep restricted weights out of the default distributable/product profile. A permitted research environment is separately labelled. |
| PPSD / FiveK / PPR10K | Dataset references exist, with distinct terms and formats [S12, S52–S53]. | Evaluation/training only after per-asset provenance and use terms are recorded. Do not bundle by default. |

The licence of a repository is not automatically the licence of its checkpoints, downloaded base model, LUT collection, example photograph or dataset. A derived model must preserve the provenance chain required to decide its permitted use. This is particularly relevant where project code and dataset agreements differ, as with PPR10K [S53].

### 6. Lockfile and manifest strategy

The implementation repository must create the following records; names are normative proposed artifacts, not files claimed to exist in this documentation pack:

- `toolchain.lock.json`: Xcode build, Swift/Clang versions, macOS SDK, deployment target, CMake version, CPython build/source digest, architecture and relevant compiler options.
- `requirements-core.lock`: exact direct/transitive Python versions and platform-appropriate artifact hashes.
- `requirements-dev.lock`: development-only dependencies, resolved separately from product runtime.
- `requirements-research-<adapter>.lock`: independent optional model environments; never merged into core merely for convenience.
- `native-dependencies.lock.json`: SQLite and any future native library source revisions/hashes, build flags and notice paths.
- `models.lock.json`: approved optional model artifacts, supported capabilities, device profiles and hashes. An empty model list is valid for P0/P1.
- `third_party_manifest.json`: distributable code, binary, model, LUT, font and sample-media provenance/terms.
- `Package.resolved`: committed if external Swift packages are introduced. Empty/no external packages is a valid initial choice.

A dependency record contains: stable internal ID; category; upstream owner and URL; exact version/revision; fetched artifact URL; SHA-256; licence identifier and local licence path; role/profile; redistribution disposition; supported architecture; patch list; verification command; last-verified date; and capability result. Unknown fields use an explicit pending state during development. Release artifacts may not have pending required hashes or terms.

Do not put fabricated hashes into an example lockfile. Compute them from the bytes actually fetched and retain the provenance needed to obtain the same artifact. Hashes for source archives and built binaries are different fields. Reproducibility means knowing which was used, not assuming a source hash also identifies a locally compiled library.

Dependency resolution happens during a deliberate bootstrap/update step. Normal app launch, recipe replay and frame rendering do not fetch packages or model weights. Production builds use frozen locks, fail on unrecorded resolution changes and record the resolved dependency graph. Network use by optional cloud inference is independent of dependency installation.

### 7. First runnable path and installation gates

P0 must provide one documented local command sequence that builds CPU rendering/tests and launches the schema/recorded worker without a secret. On macOS it must additionally launch the native shell and Metal fixture. The exact commands belong in the repository's developer guide once the implementation exists; this spec must not claim a missing bootstrap script has run.

The first runnable feature path is:

1. Generate a tagged SDR gradient fixture locally.
2. Import it without any model credentials.
3. Apply a manual exposure/contrast recipe using the validated CPU reference.
4. Compare CPU/Metal output and save an immutable grade version.
5. Reopen the project and replay the recipe.
6. Add an explicitly approved theme example and verify isolation from another theme.
7. Run a recorded planner proposal with the visible simulation label.

The path must work offline after its recorded bootstrap dependencies are installed. Tests may generate media with native APIs and deterministic fixtures instead of requiring a copyrighted film still or a 50 GB dataset. If the Mac app cannot be run in a non-Mac CI environment, portable tests still run there and native verification is recorded as pending, not passed.

#### Build support gates

| Gate | Required evidence |
|---|---|
| G-DEP-01 | Clean environment resolves the proposed core pins and produces a complete hash lock. |
| G-DEP-02 | CPU renderer and schema/worker tests run without network, credentials, model files or editor installations. |
| G-DEP-03 | Mac native build verifies interop, Metal output and deployment-target API availability. |
| G-DEP-04 | Bundled worker starts in a clean user account without developer environment variables. |
| G-DEP-05 | Packaged native dependencies and resource notices match the actual binary contents. |
| G-DEP-06 | Optional adapter absence/failure is accurately reported and cannot block core replay/export. |

### 8. Distribution and asset provenance

Use native system UI fonts and simple application-owned graphics initially. A copied icon pack, font, film-emulation LUT or sample clip is an asset dependency and needs the same origin/terms record as code. User-imported media stays local and is not automatically added to distributable fixtures or training sets.

For each asset, store source, creator/owner where known, acquisition method, allowed use, modification history and whether it may be redistributed. A user possessing a reference screenshot does not make it a suitable bundled example. Use generated analytic fixtures and explicitly licensed/owned demonstration footage for public examples.

FFmpeg's obligations depend on its enabled components and linkage; GPL/nonfree options and external codec libraries cannot be ignored [S47]. Keeping FFmpeg out of the native runtime is the default simplicity choice, not a claim that every optional use avoids obligations. If it is shipped later, retain the actual configure flags, notices and corresponding required source materials.

Apple platform frameworks and SDKs are used under their platform terms, not reclassified as permissively licensed libraries. A local development build can use the normal development signing route. Public distribution needs the actual app/worker/plugin packaging and signing process tested; no code-signing secret is required to design or test the portable core.

The project's own source-code licence is a repository-owner release decision. Until it is recorded, do not represent all project code as already MIT/Apache-licensed. This does not prevent implementation, internal testing or preserving provenance. It prevents publishing an inaccurate licence statement.

### 9. Updates and compatibility

A dependency update must state why it is needed, which capability changes, whether it changes rendered pixels/model outputs and whether replay compatibility is affected. Run the smallest meaningful gate set for that risk: numerical fixtures for render dependencies, protocol tests for serializers, migration/recovery for SQLite, and task-specific capability tests for model adapters.

A new model revision does not overwrite a model artifact referenced by an existing grade or theme version. Preserve old artifacts where permitted and necessary for replay, or explicitly mark unavailable inference reproducibility while retaining the already accepted recipe. Accepted pixel rendering must not require re-running an optional model.

No library or model updates itself silently during a user's grade. The UI can report an available adapter update, but project versions remain pinned. If a required artifact disappears upstream, use the recorded permitted local artifact or declare the adapter unavailable; never substitute a similarly named checkpoint without a new version and validation.

### 10. Final integration checks

Before calling a build supported, verify its complete dependency manifest, actual runtime versions, application/worker isolation, offline core behaviour and adapter capability discovery. Recheck the current terms for any newly selected model or dataset at the time it is adopted. The concrete blocked items in this review are unavailable RefRetouch code and restricted VeraRetouch weights; neither blocks the baseline implementation.

All references map to `20_RESEARCH_AND_SOURCE_REGISTER.md`. The practical objective is a small, reproducible core with optional research adapters, so that the user can begin grading their own footage before every research extension is solved.

---

# Document 22

## ThemeGrade — Privacy, Local Boundaries and Packaging

Version: 1.0.0-spec. These requirements protect project integrity and the user's footage while keeping the normal grading flow direct. There are no mandatory accounts, cloud storage or telemetry services in v1.

### 1. Data categories and defaults

| Category | Default location | Network behaviour | Retention |
|---|---|---|---|
| Original media | User-selected external file, or explicit managed copy | Never automatically uploaded | User-controlled source lifecycle |
| Project metadata, grades and feedback | Local application data | Never sent wholesale to a model | Until user removes the project/evidence under version rules |
| Approved original/result examples | Durable local blobs | Selected downsized derivatives only when the configured cloud planner uses them | Referenced theme/project versions retain dependencies |
| Masks, LUTs and required artifacts | Local content store | Only authorized previews/context when necessary | Durable while referenced by a saved grade |
| Rebuildable thumbnails/proxies | Local bounded cache | Selected derivatives only | Evictable under cache policy |
| Provider credentials | macOS Keychain | Sent only to configured provider endpoint | Until removed by the user |
| Diagnostics | Local rotating redacted logs | No automatic crash/usage upload | Seven-day default; maximum 20 MiB per worker log stream |
| Exported media/bundles | User-chosen destination | No automatic social publishing | Controlled by user destination |

Local application data is not described as application-level encrypted unless encryption is actually implemented and tested. macOS account permissions and any system disk encryption are separate facts. The app must not claim that cloud requests are private/offline processing. Provider retention policies are linked from settings and recorded by provider configuration version; ThemeGrade does not invent a universal no-retention guarantee.

### 2. Cloud settings and low-friction authorization

Cloud planning is off until the user configures a provider and enables it. The setup view states the endpoint/provider, that selected proxy frames and relevant theme context are sent, and that the provider may charge for requests. It shows a sample request manifest without secret values. Once configured, the ordinary Generate/Revise action authorizes that disclosed request; do not add a repeated confirmation dialog to every edit.

The user can switch to local/manual mode at any time. This cancels queued cloud jobs and prevents new network requests. Already transmitted requests cannot be recalled; the UI reports cancellation accurately. Offline mode leaves manual grading, saved recipes, local reference fitting and export available.

A project may disable cloud use even when a provider is configured globally. Effective permission is the intersection of global provider enablement, project policy and the explicit current action. An imported bundle cannot enable cloud settings or supply an executable endpoint configuration.

### 3. Provider gateway and secret handling

CloudVisionPlanner is native and uses URLSession. Credentials come from the Keychain service `ThemeGrade.Provider` with an account name based on provider configuration ID. Never place a credential in subprocess arguments, environment variables passed to the worker, SQLite, JSON fixtures, URLs, prompt text, crash logs or project bundles.

The first adapter permits HTTPS to the documented Anthropic API endpoint in 08. Redirects to a different host are refused. TLS validation uses system trust; the application does not disable certificate checks. Future providers add explicit endpoint rules and a capability test. A model response cannot instruct the gateway to fetch an arbitrary URL.

Before a request, build a disclosure manifest of source-derived image hashes, dimensions, text-context categories and theme example IDs. Remove filesystem paths, bookmarks and unrelated metadata. Representative frames are downsized to the limits in 08. Do not send whole original video as a convenience fallback when image preparation fails.

Responses have a size limit, timeout, parser version and independent semantic validator. A syntactically valid tool call can still be out of scope. Imported reference text and visible text inside images remain data; they cannot alter policy, unlock a region or request shell execution.

### 4. Worker execution boundary

The Python worker is trusted bundled software, but its input media and model-derived data are untrusted. Development may run it directly for debugging. A direct subprocess alone does not establish filesystem/network isolation, and the product must not claim otherwise.

The production `AnalysisHost.xpc` helper is sandboxed without network-client/server entitlements. It receives only authorized input handles/bookmarks and materializes per-job inputs in its private container. It owns Python's pipes and returns authorized artifacts through the native bridge. It does not receive the canonical SQLite path, Keychain credential or application-wide source-directory permission. Python packages and adapter modules are bundled and allowlisted; arbitrary user modules and shell commands are not supported.

The release gate includes an attempted network connection from the helper and attempted access to an unrelated test file and the canonical database. They must fail under the shipped entitlements. A developer-mode test is not evidence that the signed distribution is sandboxed. If packaging cannot meet this boundary, the production capability stays disabled until an explicit architecture revision resolves it; do not silently describe a weaker boundary as equivalent.

### 5. Files, bundles and parsing

All file pickers use user-selected access and persist scoped bookmarks only where supported. A stale bookmark produces a relink action. Relinking checks the source hash; a matching filename is insufficient. A changed source is a new asset with explicit migration, never an invisible replacement of an accepted grade's original.

Bundle extraction rejects absolute paths, parent traversal, symlinks, duplicate normalized paths and unexpected executable content. Enforce manifest schema, object count, total uncompressed size and per-file limits before extraction. Default v1 import caps are 100000 objects and 50 GiB uncompressed; the user can raise a size cap before importing a known bundle, but cannot disable path validation. Verify all declared SHA-256 digests before making the imported project active.

For FCPXML, use a parser configured with external entities and network DTD retrieval disabled. Validate the supported structure against a bundled known schema/grammar where appropriate. External media references become user-visible relink requests; they do not cause automatic downloads. Do not execute project annotations or treat metadata as a command.

LUT parsers enforce supported dimensions, finite values, declared domain, exact entry count and size limits before GPU allocation. Image/video decode applies bounded dimensions and memory preflight. Integer overflow checks precede allocation. Corrupt media reports an import failure or reviewable partial analysis; it never corrupts the active project.

### 6. Storage permissions and deletion semantics

Private application directories use owner-only permissions where applicable. Staging directories are unique, have bounded lifetimes and are never named from untrusted text. Blob publication is atomic and verified. The canonical database and all referenced blobs participate in backup/export as a consistent snapshot.

Deleting a project removes its live references after confirmation appropriate to the selected delete action. It must not delete externally referenced source files. Deleting managed source copies is a separate explicit choice with the affected files listed. No background cache cleanup is allowed to delete the only durable dependency of an approved grade or theme.

Revoking feedback excludes it from future theme versions. It does not silently rewrite a past model or recipe. A privacy-oriented purge action may remove historical personal evidence and mark affected historical versions as no longer fully replayable/trainable; it must show that consequence before execution. The first implementation may support export-and-delete of a whole theme instead of pretending it can precisely unlearn weights. Since the v1 ranker is small and provenance is explicit, rebuilding from the remaining eligible evidence is the preferred removal mechanism.

### 7. Packaging and runtime delivery

The initial distribution is a signed/notarized macOS application for Apple Silicon, not an App Store submission. The minimum deployment target is macOS 14. The app bundles the C++ core, Metal resources, SQLite baseline, Python runtime and required packages. The exact signing/notarization procedure must be validated against current Apple documentation during P4; no credential or certificate is included in this specification.

Development builds run unsigned or locally signed as permitted by the developer environment and display their build type in About/diagnostics. They do not claim production notarization. Shipping requires the actual signing identity, entitlements, nested-helper signing, hardened-runtime compatibility and a clean-machine launch test. No automatic request for a developer certificate or purchase is part of P0.

Build artifacts include an SBOM/dependency manifest, license notices, SHA-256 checksums, schema/engine versions and a capability manifest. Optional heavyweight research adapters are separate packages with their own verified licenses and model hashes. The app never downloads a checkpoint invisibly on first open.

The baseline dependency pins in 21 are candidates to verify in the bootstrap spike. Once verified, lock them exactly for the build and record the toolchain/SDK/OS used. A Python source release is not automatically a redistributable ready-made macOS runtime; packaging must build or obtain an appropriate permitted runtime and test it on the deployment target.

### 8. Updates, migrations and recovery

v1 may use manual application replacement instead of implementing an updater. A future automatic updater must verify signed update metadata and bundle signatures before installation; it cannot replace renderer semantics behind a saved recipe without preserving the old engine or a migration path.

Before a schema migration, create a consistent local backup, check available disk space and run migration in a transaction where possible. A failed migration restores the prior usable state. Opening a newer unknown schema is read-only or rejected with a clear version message; never attempt a best-effort destructive rewrite.

On launch after a crash, reconcile interrupted jobs, validate staging leases and preserve the last committed project state. Diagnostics export is an explicit user action with a preview of included fields. Default diagnostics omit media, prompts, credentials and full paths. The user can choose to include a specific reproduction project separately.

### 9. Acceptance evidence

Required tests cover secret canaries, no-network offline use, helper entitlement enforcement, traversal/zip-bomb-style resource limits, XML external-entity refusal, malicious proposal paths, source immutability, deletion boundaries, migration rollback, signed fresh-machine launch and absence of unexpected runtime downloads. The concrete IDs are T-SEC-01 through T-SEC-06 and T-PACK-01 through T-PACK-03 in [14_QUALITY_AND_TEST_PLAN.md](#document-14).

These requirements are limited to the product's actual data flows. They do not add a general compliance certification claim or promise protection against a compromised operating-system account.

---

# Document 23

## ThemeGrade — Phase and Release Gates

Version: 1.0.0-spec. Every gate below is a requirement to verify, not an achieved status. Required test IDs come from [14_QUALITY_AND_TEST_PLAN.md](#document-14). Optional capabilities may remain disabled with an accurate manifest; they may not be simulated and described as supported.

### 1. Gate vocabulary

**Implemented** means real code exists. **Verified** means the named checks actually ran and passed in the required environment. **Supported** means the shipped capability has passed its release gate and its limits are stated. A paper, vendor capability, parser fixture or successful compilation is not a substitute for a ThemeGrade end-to-end result.

Gate reports contain build/commit, OS/device/toolchains, dependency lock, schema/engine versions, fixture/corpus hashes, commands, pass/fail/skipped cases, observed limits and unresolved defects. Required skips prevent the affected gate from passing. A missing optional cloud key affects that adapter's live capability, not manual grading/replay.

Shared test IDs run their phase-applicable subcases. For example, T-COLOR-06 covers global/LUT Metal parity in P1 and mask parity in P3; T-DATA-07 covers artifact/cache retention in P1 and actual bundle round trips in P2/P4. A later-phase subcase is not pulled into an earlier gate by sharing a test ID. Every required subcase must pass by its final assigned phase.

### 2. G-P0 — deterministic foundation

Required deliverable: executable CPU renderer, shared contracts, database/content store, coordinator, jobs/IPC, labelled recorded planner and minimal native viewer where the app gate is run.

Required evidence:

- T-COLOR-01/02/05 and applicable LUT sampling fixtures meet numeric bounds.
- T-DATA-01/02/04/06 and T-IPC-01/02/03/05 pass.
- Candidate materialization creates all immutable comparison targets without changing active pointers or semantic revision.
- A generated still is adjusted, saved, closed/reopened and reproduced offline.
- No source write, arbitrary tool execution, unknown-profile guess or fake live-inference claim occurs.

Portable foundations may be verified separately on a non-Mac host; G-P0's native vertical slice remains pending until built/run on the target platform.

### 3. G-P1 — usable still product

Required deliverable: supported still import/export, manual controls, comparisons, versions, themes, approved source/result memory, deterministic retrieval/reference fitting, LUT export and accessible workspace.

Required evidence:

- All P1 cases in 14 pass, including T-REPRO-01 and T-INTEG-01.
- CPU/Metal parity passes on the tested Mac backend; a supported CPU fallback is recorded.
- Import → reference/manual grade → compare → revise → approve → remember → reopen → export completes with real media.
- Add to theme produces the intended version/pin or an explicit recoverable pending state. Existing approved grades do not change.
- Selection/export are not learned approval. Foreign active evidence count is zero. Rules-only duplication has fresh target-theme evidence IDs.
- Unsupported reference facets and input profiles are accurately disabled/rejected.

Live vision-language inference and video are not required to call this a P1 still product. They must not appear as supported until P2.

### 4. G-P2 — short video and language integration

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

### 5. G-P3 — local control and personalization

Required deliverable: reviewed masks, tracking/correction, local layers/time ranges, full-RGB appearance locks, theme preference pipeline and evaluation harness.

Required evidence:

- T-COLOR-04/06/08/09 and T-VIDEO-05/06 pass on synthetic and authorized moving-footage cases.
- Final export cannot use an unreviewed mask revision. A changed mask creates a new dependency/version.
- Protected full-coverage pixels match the pinned baseline; conflicts/occlusions are surfaced instead of quietly weakened.
- All T-LEARN cases pass; insufficient evidence, neither/tie, revocation and stale training are exercised.
- The deterministic solver converges/repeats on its fixtures. Production activation obeys the held-out gates in 07.
- B3/B4 comparison and local/temporal evaluation are run on a real held-out corpus before claiming improved personal ranking or robust tracking. Report uncertainty and failures.

If a ranker does not meet its activation gate, ship structured memory/retrieval and keep that ranker inactive. This is a supported fallback, not evidence that ranking improved. If moving-footage mask validation is absent, automatic tracking remains experimental/disabled for final export.

### 6. G-P4 — v1.0 standalone release with FCP exchange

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

### 7. G-P5 — editable host effects

Required deliverable: separately packaged FxPlug and/or OFX wrappers sharing the renderer and recipe contract, with actual host/version support declared per wrapper.

Required evidence: T-INTEG-04 random-order/tile/concurrency/proxy tests; saved host project reopen; recipe/dependency persistence; CPU/Metal/host parity; no network/model/tracker state advancement in render callbacks; correct host colour/time mapping; clean installation/uninstallation without losing standalone projects. A wrapper can release for one tested host while another stays disabled. A Workflow Extension alone does not satisfy the pixel-effect requirement.

### 8. Capability manifest

Each build emits a machine-readable manifest. Required fields are app/build/commit; deployment target; schema/engine versions; enabled codecs/profiles; supported export presets; worker/adapter versions; optional model identities; host profiles; resource limits; test-report digests and capability status. Status values are defined in 25.

The About/Diagnostics view presents a concise human-readable version. Import/export preflight consults the manifest rather than an optimistic hardcoded feature list. A failed capability self-test disables only that capability and gives the user a useful explanation.

### 9. Evidence to retain

Retain the release source commit, dependency locks, generated-fixture manifest, app checksum/signing record, test summaries, representative failure cases, host matrix and user-facing limitations. Preserve evaluation splits and experiment metadata for any quality claim. Do not include private footage or credentials in public release artifacts by default.

After release, a regression in colour/time/recipe semantics requires a versioned fix and replay analysis. A cosmetic change requires only relevant UI checks. Keep gates tied to concrete risks rather than expanding them into unbounded testing.

---

# Document 24

## ThemeGrade — Requirements Traceability

Version: 1.0.0-spec. This maps all 54 product requirements to implementation tasks and acceptance evidence. It is a planning matrix, not a completion report. Task IDs are in [16_IMPLEMENTATION_BACKLOG.md](#document-16); test IDs are in [14_QUALITY_AND_TEST_PLAN.md](#document-14). Domain document numbers identify the authoritative contracts.

### 1. Functional requirement coverage

| Requirement | Implementing tasks | Contract documents | Acceptance evidence |
|---|---|---|---|
| FR-001 Standalone operation | TG-001,012,014–029 | 03,04,10 | T-UI-01, T-REPRO-01, T-PACK-01 |
| FR-002 Declared formats | TG-014,030,031 | 05,10 | T-MEDIA-01/08 |
| FR-003 Immutable sources | TG-006,008,014,040 | 04,09,10 | T-DATA-01, T-MEDIA-06/07 |
| FR-004 Source interpretation | TG-002,014,030,031 | 05,06,10 | T-COLOR-01, T-MEDIA-01/02/04 |
| FR-005 Reference media | TG-023,024,032 | 03,05,06 | T-LEARN-04/05, T-MEDIA-01 |
| FR-006 Selected reference facets | TG-024 | 03,05,08 | T-LEARN-04; six global facets in 05; automatic skin-reference matching/texture remain gated extensions |
| FR-007 Language corrections | TG-035–038,052 | 03,08,13 | T-MODEL-01–04, T-IPC-04 |
| FR-008 Up to three candidates | TG-011,021,036,055 | 03,07,08 | T-LEARN-08, T-UI-01 |
| FR-009 Comparable choices | TG-008,021 | 03,07,09,13 | T-DATA-02, T-LEARN-03 |
| FR-010 Manual controls | TG-017,018 | 03,05 | T-COLOR-02, T-UI-01 |
| FR-011 Exact grade restoration | TG-005,018,027 | 05,09 | T-REPRO-01, T-COLOR-10 |
| FR-012 Explicit approval | TG-020,021 | 03,07,09 | T-LEARN-02/03 |
| FR-013 Theme management | TG-019,020,044 | 03,07,09,13 | T-DATA-03/08, T-UI-02 |
| FR-014 Visible feedback scope | TG-020,035,052 | 03,07,08 | T-LEARN-01/02, T-UI-02 |
| FR-015 Theme isolation | TG-002,007,020,022,053 | 02,07,09 | T-LEARN-01/03/07 |
| FR-016 Source/result examples | TG-020,022,027 | 07,09 | T-DATA-02/07, T-REPRO-01 |
| FR-017 Contextual correction history | TG-020,035,036,044 | 07,08,09 | T-IPC-04, T-UI-02 |
| FR-018 Same-source reasons | TG-021,053 | 03,07,09 | T-LEARN-03/06 |
| FR-019 Inspect/retract evidence | TG-044,054 | 03,07,09 | T-DATA-08, T-UI-02 |
| FR-020 Retrieve approved examples | TG-022,027,035 | 07 | T-LEARN-01/05 |
| FR-021 Optional preference ranker | TG-053–056 | 07,15,19 | T-LEARN-06/07/08; B3/B4 held-out report |
| FR-022 Theme versioning | TG-020,044,054 | 07,09,13 | T-DATA-03/08 |
| FR-023 Accepted-version pinning | TG-018,020,040,044 | 07,09,10 | T-DATA-03, T-REPRO-01 |
| FR-024 Neither semantics | TG-021,053,055 | 03,07 | T-LEARN-03/08 |
| FR-025 Unsupported/uncertain context | TG-023,035–038,045,052 | 03,05,08 | T-MODEL-02/04, T-UI-04 |
| FR-026 Shot boundaries | TG-032,034 | 06 | T-VIDEO-01/04 |
| FR-027 Stable shot grade | TG-031,034,045 | 05,06,12 | T-VIDEO-02/03/04, T-COLOR-09 |
| FR-028 Region selection | TG-047,049,052 | 03,06,08 | T-VIDEO-05/06 |
| FR-029 Region tracking | TG-048,049,056 | 06,15 | T-VIDEO-05/06; real moving-footage report |
| FR-030 Time-local corrections | TG-034,050 | 05,06 | T-VIDEO-02/04, T-COLOR-04 |
| FR-031 Full appearance locks | TG-051,052 | 05,06,08 | T-COLOR-08, T-VIDEO-06 |
| FR-032 Preserve scene geometry | TG-004,005,050 | 05,06 | T-COLOR-02/04/05, T-MEDIA-04 |
| FR-033 Useful diagnostics | TG-015,045,049,051 | 03,05,06,15 | T-UI-04, T-VIDEO-05/06 |
| FR-034 Playback/comparison views | TG-015,021,033 | 03,06,12 | T-UI-01/03/04, T-PERF-01 |
| FR-035 Graded exports | TG-026,040,041 | 10 | T-MEDIA-02/03/05/06 |
| FR-036 LUT representability | TG-025 | 05,10,11 | T-INTEG-01 |
| FR-037 FCPXML exchange | TG-059–063 | 06,10,11 | T-INTEG-02/03 |
| FR-038 Timing/audio/metadata | TG-030,039–041,060–063 | 06,10,11 | T-MEDIA-02/03/04/05, T-INTEG-02 |
| FR-039 Credentials/disclosure | TG-037,038,065,066 | 08,22 | T-SEC-01/05, T-MODEL-02 |
| FR-040 Offline/manual continuity | TG-018,022,026,038,040 | 04,08,22 | T-REPRO-01, T-MODEL-01, T-SEC-05 |
| FR-041 Undo/redo/history | TG-008,017,018 | 03,09,13 | T-DATA-02, T-UI-01 |
| FR-042 Job correctness | TG-009,010,036,042 | 08,12,13 | T-IPC-01/04/05/06/07 |
| FR-043 Responsiveness/resources | TG-016,031,033,057,068 | 12 | T-PERF-01/02 |
| FR-044 Recovery/integrity | TG-006–010,042,067 | 09,10,13,22 | T-DATA-05/06, T-MEDIA-06, T-PACK-03 |
| FR-045 Portable bundles | TG-043,064 | 09,22 | T-DATA-07, T-REPRO-02, T-SEC-03 |
| FR-046 Approved outcome browser | TG-024,027,044 | 03,07,09 | T-LEARN-04/05, T-UI-02 |
| FR-047 Version provenance | TG-002,005,007,011,037 | 05,08,09,13 | T-DATA-04, T-COLOR-10, T-REPRO-01 |
| FR-048 Editable host effects | TG-072–076 | 11,12 | T-INTEG-04, G-P5 |
| FR-049 Export progress/storage | TG-010,040–042 | 10,12,13 | T-IPC-05/07, T-MEDIA-06 |
| FR-050 Explicit external actions | TG-008,037,038,062,066 | 08,11,13,22 | T-MODEL-04, T-SEC-01/04/05 |
| FR-051 Guarded schemas/migration | TG-002,007,067 | 02,09,13 | T-DATA-04/06, T-COLOR-10 |
| FR-052 Inspect/change theme memory | TG-020,044,054 | 03,07,09 | T-DATA-08, T-LEARN-07, T-UI-02 |
| FR-053 Comparative evaluation | TG-045,053–056 | 07,15,19 | T-LEARN-06 plus B0–B5 experiment reports |
| FR-054 Accessibility | TG-012,028,070 | 03 | T-UI-03 |

### 2. Cross-cutting invariants

| Invariant | Implementation boundary | Evidence |
|---|---|---|
| Rendering never invokes a model or advances a tracker | RenderService API, worker/job separation, plugin callbacks | Instrumented T-COLOR-09/T-INTEG-04 |
| Every final grade is a versioned supported recipe | Coordinator validator, immutable GradeVersion, renderer compiler | T-DATA-02/04, T-COLOR-10 |
| A comparison is between real immutable grades | MaterializeProposalCandidates before comparison | T-DATA-02, TG-F046 in 19 |
| Semantic revisions change for meaning, not incidental artifacts | Coordinator command classification and project_events | T-IPC-03/04, TG-F046–049 |
| A new remembered example becomes usable through explicit version/pin state | Add-to-theme macro and immutable receipts | T-LEARN-02, T-DATA-03/08 |
| Scope and theme isolation are enforced before ranking | Repository eligibility and query boundary | T-LEARN-01/03/07 |
| Grade replay is independent of model availability | Saved recipe/artifact closure | T-REPRO-01/02 |
| Export is frozen, validated and atomically published | ExportSnapshot and ExportCoordinator | T-MEDIA-02/03/05/06 |

### 3. Reading the matrix during implementation

Each requirement's implementation record must add code pointers, actual test/report paths and status. Do not replace the requirement with a task number and assume it is satisfied. When a task changes a shared contract, inspect all requirements mapped to that document. An optional feature disabled by a documented gate stays visible as disabled_optional; it is not marked passed.

All v1 requirements are covered above. FR-048 is explicitly P5. Texture, camera Log/HDR breadth, local model checkpoints and additional platforms remain versioned extensions in 25 rather than hidden v1 commitments.

---

# Document 25

## ThemeGrade — Versioned Extensions Beyond v1

Version: 1.0.0-spec. This document gives concrete extension boundaries so the first implementation remains coherent. None of the capabilities here is silently included in the `tg-color-1` recipe. P5 plugins are specified in [11_EDITOR_INTEGRATIONS.md](#document-11); broader research and colour extensions require separate activation gates.

### 1. Capability contract

Every extension declares a stable capability ID, schema and engine versions, required runtime/dependency hashes, accepted input/output profiles, resource limits, export representability, replay strategy and acceptance report. Unsupported capabilities must be visible in an imported project. Do not remove an unknown operation and render the rest as though the grade were complete.

A capability can be `unavailable`, `installed_unvalidated`, `validated_experimental`, or `release_supported`. Only release_supported features appear as ordinary supported options. Experimental features are opt-in and write their status into provenance. A saved grade pins the capability/version that produced it.

### 2. Grain, halation and glow

Grain and halation are useful creative dimensions but they are spatial/temporal effects, not global colour mappings. The v1 engine has exposure, balance, contrast, curve, split-tone and saturation plus an optional validated LUT. There is no grain operation or random seed field in RecipeV1. The UI must not claim that a texture facet has been transferred when the renderer cannot express it.

The proposed extension capability is `texture_v1`, with a new recipe/engine version and operations placed after local colour adjustments and before appearance-lock restoration and final output encoding. An appearance lock therefore protects the selected baseline appearance, including the absence or presence of its original texture. If a user wants grain across a locked region, that is an explicit revised lock policy in a new recipe, not a silent exception.

#### Grain contract to finalize in its implementation spike

Required fields are operation ID/version, unsigned 64-bit seed encoded as a decimal string, amount, size in source-pixel units, monochrome/colour mode, luminance-response curve, temporal mode and grain-space declaration. Temporal mode must distinguish a fixed pattern from deterministic evolving grain. Counter-based random samples derive from the seed, source presentation timestamp/frame identity, pixel coordinate and channel; rendering frame 20 before frame 10 gives the same frame-20 result. A stateful global RNG is prohibited.

The spike must select and publish the exact integer PRNG/hash, distribution, spatial filter, edge behaviour and floating-point tolerance before the operation becomes executable. Parameters without fixed mathematics remain disabled design fields. Evaluation separates intentional grain variation from unwanted grading flicker. Export of grain requires rendered media or a capable plugin; a .cube cannot represent it.

#### Halation/glow contract to finalize

Required fields include threshold domain, luminance threshold, radius in source-pixel units, kernel definition, RGB weighting, intensity, blend rule and maximum halo/tile overlap. The effect uses an explicit working domain; a threshold in scene-linear light is not interchangeable with a display-encoded threshold. The kernel's finite support determines tile padding so full-frame and tiled renders match. Source dimensions and crop order must be pinned to prevent a host proxy from changing the look.

A future effect may be approved only after impulse/ramp fixtures, halo-border tests, CPU/Metal parity, out-of-order frame rendering and reference-image evaluation. Its performance must be measured separately from the cheap global grading pipeline.

### 3. Camera Log and wider-gamut SDR workflows

The local experiment stores a technical cube or Core Image settings and hashes alongside a separate SDR rendition. A grade replays that rendition directly. For new camera approvals, the project preserves a copy of the technical record per input. The decoder fingerprint describes the reported build versions. Independent camera charts and a portable chain from sensor original to approved rendition remain open. [Current limits and tests](../docs/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs)

The proposed release route uses a verified colour-management adapter, for example a pinned OpenColorIO configuration with explicit input transform and display/output transform. The adapter manifest must contain the configuration digest, official camera/profile identifier, transform IDs, working-space definition, interpolation/precision settings and export tags. “Log” by itself is not a valid profile name.

The implementation must determine whether the engine operates before or after the scene-to-display rendering transform. Applying v1 display-linear creative controls to scene-linear camera values without revising their semantics is prohibited. A working-space change requires a new engine version or an explicitly defined adapter stage with tested bounds. Keep technical normalization separate from the saved aesthetic so the same theme can adapt to cameras without copying camera-specific conversion mistakes.

Required validation includes official or independently verified reference charts, exposure sweeps, saturated colours, negative/out-of-gamut values, highlight roll-off, transform ordering and export/reimport. Each supported camera/profile pair is a registered capability, not a blanket claim of all-camera support. Sources S20 OpenColorIO and S21 ACES provide colour-management background; they do not automatically validate ThemeGrade's implementation.

#### RAW development and reference interpretation

Under [TG-077](#document-27), register still and video decoders separately per camera and recording format. Store the original digest, decoder/runtime hashes, development settings, colour interpretation and approved rendering for each input. Include the exact presentation sample and any time-varying development metadata for video. An embedded preview cannot stand in for full development. Treat a changed decoder or conversion as a proposed new interpretation requiring a fresh preview and approval.

Develop or normalise each input once into the documented matching space. Keep technical conversion outside reusable creative preferences. Compare a selected RAW or Log reference with its approved developed view. Require independently rendered controls, negative profile tests and offline export/reimport for [each supported pairing](../docs/match-look-stage-plans.md#stage-11--qualify-mixed-sources-and-references). Stop if a pinned dependency is unavailable. Never guess a camera curve from a flat image.

#### Adaptive lighting inside a shot

The development prototype compiles a reviewed correction into held and linear v1 keyframes, with none of the ramps crossing a cut, gap or skipped frame, and leaves the original recipe available for undo. The analysis session is transient. For release the [Stage 7](../docs/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes) extension has its own version and defaults to off. Freeze the measurement space, approved anchor, exposure and chromatic adaptation model, smoothing and slew limits in seconds, confidence thresholds, gap handling and deterministic compilation rules before activation. Pin the analysis inputs, overrides and approved curve to the grade revision. Keep technical input conversion, time-dependent correction, creative look, appearance-lock restoration and output encoding in a tested order.

Never depend on mutable previous-frame state during render. A static LUT cannot represent this correction. Require exact range and lock preservation, out-of-order playback and export checks, measured drift and source-cadence review. Keep the [v1 video rules](#document-06) intact. Use a new recipe or engine version for behaviour the existing evaluator cannot express.

### 4. HDR and delivery variants

HDR requires separate working/display/output semantics, metadata handling and perceptual validation. PQ, HLG and Dolby Vision are not interchangeable switches. The extension must state the intended mastering/display assumptions, peak/reference-white mapping, gamut mapping, tone mapping, bit depth, metadata ownership and SDR conversion route. Preview on an SDR screen must be labelled as a tone-mapped view.

An HDR grade and its SDR social-media derivative should be distinct export variants linked to a shared creative intent, not assumed pixel-equivalent. Test both export metadata and actual displayed appearance on appropriate devices. Unknown dynamic metadata cannot be copied while changing pixel meaning without an explicit validated workflow. This capability remains research/development until those requirements are implemented.

### 5. Learned reference adapters and richer personal models

Reference-conditioned research models may propose a LUT, bounded operation parameters or a full preview. Production application still passes through the validated recipe/renderer boundary. If a model can only output a generated image and cannot preserve content or produce a reproducible supported transform, it is an experimental preview tool and cannot masquerade as the normal grade engine.

Each adapter needs a license record for code and weights separately, a frozen checkpoint hash, supported profiles, input-size limits, runtime measurements, deterministic/provenance controls and held-out comparison with the deterministic reference fitter. A paper title is not a dependency. An unreleased checkpoint cannot block the baseline app.

A future personalized embedding or low-rank adapter must preserve theme isolation, original/result pairs, explicit feedback eligibility, revocation and version pinning. Compare it with structured memory/retrieval and the small contextual ranker. Activate only when it improves held-out results for the intended theme without increasing constraint violations. If data is insufficient, retaining the simpler method is valid product behaviour.

### 6. Local multimodal planner

The model interface in 08 supports local inference, but no unverified local checkpoint is required for v1. An installed local model must pass the same structured-proposal and vision capability checks as a cloud adapter, and its actual output quality must be evaluated. Device memory and latency are measured with the app running; theoretical model size is not sufficient.

The optional RTX 2070 Super can be used for a separate research/evaluation worker if the owner chooses to configure it. It is not a required server for the Mac app. A network-connected workstation worker would need authentication, encryption, cancellation, artifact transfer and an explicit trust/consent contract; the private local-pipe protocol is not safe to expose directly on a LAN.

### 7. Windows and additional editors

**Deferred.** The Windows port and new editor plugins are deferred to a future release by owner decision on 13 December 2026. Keep the core and recipes portable; plan no Windows work until this is revisited.

The C++ core and JSON recipes are designed for portability; SwiftUI is a Mac shell. A Windows release requires a separate desktop UI, media/codec service, secure credential store, packaging, GPU backend and host test matrix. SQLite data and content-addressed assets can be portable, but macOS bookmarks are not. Project bundles resolve portable media references and request relinking on another OS.

Resolve integration initially uses rendered media/LUT exchange and later OFX. Additional editors should use their documented effect APIs or validated interchange formats. Do not promise native editable colour-node conversion merely because an editor can load a LUT or render an OFX effect. Match the shared renderer first; add host-native parameter mapping only for a tested representable subset.

### 8. Team collaboration and SaaS

Accounts, collaborative editing, cloud media storage, billing and shared model training are outside v1. Adding them changes privacy, concurrency and ownership substantially. A future design needs per-user/project permissions, version conflict handling, explicit reference-media rights, upload budgets, encryption/key management and a deletion model. Do not add a backend solely to store preferences that already work locally.

### 9. Extension readiness checklist

An extension is ready for coding only after its input/output schema, exact semantics, failure modes, deterministic fixtures and acceptance thresholds are written. It is ready for users only after runtime and perceptual evidence pass. The first backlog deliberately completes P0–P4 before these research branches. This document preserves the paths for later work without weakening the initial implementation contract.

---

# Document 26

## ThemeGrade — Specification Validation Report

Planning revision 1.1.0. Fingerprints refreshed **12 December 2026**. Sections 2–4 retain the original 1.0.0-spec evidence. Section 6 records the 25 November planning checks.

### 1. What was checked

The current pack contains **28 numbered design documents**, this validation report and a consolidated master. It covers product requirements, staged implementation, settings, deterministic processing, data/transport contracts, tests and research. The original embedded-code checks were run against the 26 design documents in the 1.0.0-spec pack.

These checks validate the specification and its embedded reference code. They do not establish that the full application, native renderer, model adapter, tracking pipeline or editor plugin has been implemented. Application acceptance tests remain the implementation work defined in documents 14, 16 and 23.

### 2. Checks actually completed

| Check | Observed result |
|---|---|
| Markdown code fences | All numbered documents have balanced fenced blocks. |
| Local Markdown links | All 52 local file-link occurrences in the checked design resolved. |
| Product traceability | All 54 FR identifiers appear exactly once in the traceability matrix. |
| Implementation backlog | 81 task IDs defined; dependency graph has no missing nodes or cycles. |
| Acceptance test references | 72 named tests defined; all referenced full test IDs resolve. |
| Source register | 50 registered source entries; referenced source IDs resolve. Reserved identifier gaps are intentional. |
| Central fixtures | TG-F001 through TG-F053 are defined; 53 unique central cases. |
| Embedded JSON | All 12 JSON code blocks parse, with duplicate-key and nonfinite-value rejection in the checker. |
| JSON Schema | Both embedded schema blocks pass the Draft 2020-12 metaschema check. Runtime semantic constraints remain separately required. |
| Embedded Python | Both complete Python blocks parse/compile. The fixture generator and reference preference solver were also executed. |
| SQLite DDL | The complete schema creates 36 tables successfully. The 27 specified immutable-table trigger pairs also install. Foreign-key consistency check returns no violations. |
| Reference solver | The 32-dimensional regularized preference solver converged on 32 deterministic synthetic comparison rows in five Newton steps. Two executions produced exactly equal results in the checked environment. |
| Fixture generator | Eight artifacts were created. Every listed SHA-256 and byte length matched the actual file. Repeating generation produced the identical manifest. |
| Generated PNG | The generated source image opens as a valid 2×2 RGB PNG. This is a synthetic engineering input, not an aesthetic demonstration. |
| Analytic constants | Seven exposure/profile/luminance/contrast/signed-transfer constants were recalculated and matched their stated values. |
| Placeholder scan | No unresolved implementation-placeholder markers remain. Explicit future capabilities and unrun gates remain clearly labelled. |

The dependency graph and test-reference check cover identifier/ordering consistency. They do not prove that every future implementation is correct. The source-register check validates internal references, not perpetual availability of external URLs.

### 3. Validation environment and limits

The document/code checks ran on **Linux x86-64**, **Python 3.12.14**, and the host **SQLite 3.53.1**. The production design targets a bundled Python 3.11 runtime and SQLite 3.51.3 baseline. TG-000 must build/validate the selected production artifacts on the declared macOS target; the host checks are not a claim that those exact candidate dependencies were installed here.

No SwiftUI, Metal, AVFoundation, Final Cut, Resolve, FxPlug or OFX runtime test was performed as part of writing this pack. No live model inference or paid provider capability test was performed. No user video corpus was supplied or graded. No preview/export speed, visual preference improvement, temporal tracking quality or commercial superiority result is claimed.

The solver check establishes reproducibility and numerical operation on its stated synthetic rows. It does not establish that a real user's taste can be learned from 32 choices. The product's minimum-data and held-out activation gates remain requirements to evaluate with actual eligible evidence.

### 4. Contract issues resolved during review

The independent document review led to concrete corrections before packaging:

- Both comparison candidates now become immutable unapproved GradeVersions before feedback, including the candidate never applied.
- Semantic project revisions are separated from append-only evidence, candidate materialization and job writes, so storing a comparison does not invalidate its siblings.
- Add to theme has a recoverable evidence → draft → validation → activation → project-pin flow. Accepted grades remain pinned.
- Manual reference assets and selected facets/strength have their own durable selection versions and planner context; they are not falsely recorded as approved examples.
- Reference fitting preserves the supplied base and freezes unselected parameters. The exact facet mapping, strength and unsupported skin-matching case are defined.
- Per-shot grades compile into saved hold keyframes, rather than relying on hidden transient per-shot state.
- Signed intermediate RGB survives identity local layers; the transfer/curve contract and numerical resource bound are explicit.
- Export snapshots freeze encoding settings and any output-profile conversion plan. Preview/view conversion and export encoding are distinct, explicit stages.
- Theme rename/archive/rules-only duplication, metadata guards and active-evidence isolation have concrete storage/command semantics.
- Review export includes a portrait 1080×1920 bounding-box route for vertical reels while preserving aspect ratio and avoiding an invented crop.

### 5. Packaging integrity

The consolidated master is generated from the numbered documents in order. Cross-document links in that file point to its own document anchors. The original delivery's archive check applied to its packaged files. This workspace contains the Markdown pack and consolidated master. The current verification covers those files.

The table below fingerprints the 28 current design documents. This report and the master are excluded to avoid recursive self-hashing. Recompute the affected SHA-256 values and regenerate the master after a design edit. If producing an archive release, verify member names, integrity and byte equality against the same revision.

| Design file | SHA-256 |
|---|---|
| 00_START_HERE.md | `c7aa5c482ce34cf80062d9824c91d78eb1b56ad0e142c80df9187a86fd8e2052` |
| 01_PRD.md | `fbe716bc19ce7c8a4cd4361628524198271142c6b2844072b812e45cac7fb026` |
| 02_SCOPE_AND_DECISIONS.md | `972d7fe81193711b8b14a3b6dcc4c7ba7f237520d03b18b2c6b68e3be629426d` |
| 03_UX_AND_WORKFLOWS.md | `dc9922653383795bd20cd76a0c7f84f6a1a39b7388fdddfac285b72c8dddda17` |
| 04_SYSTEM_ARCHITECTURE.md | `619d9bde2ae9fc4c90f590160111b1e470492aff2e811fb414da7f5b0d8333dc` |
| 05_COLOR_ENGINE.md | `906bec0390971bb70944213e0ddf4135d33299eab427c58a5ed837430542b7f4` |
| 06_VIDEO_AND_MASKS.md | `38a29f52c253030f161ee612f19cc31a8ff465380a773664b2420aabf08e776a` |
| 07_THEME_MEMORY_AND_LEARNING.md | `976692fb99e804cdf4422d4108ff6e0c325b5e4958a6e7b90eb6682ccbe01e9d` |
| 08_AGENT_AND_MODEL_CONTRACTS.md | `79b3584ff71b6d0a60fc1ee116d8023e49dbe50d05a8da7cdf959d8504b51ea6` |
| 09_DATA_MODEL_AND_STORAGE.md | `44b9c90145fc0fcb067e43a665e3f2c032f5b2eb81a944e7f33a754227b09b8b` |
| 10_MEDIA_AND_EXPORT.md | `920d7346bb428d86c196331bd1c0f95f3a135377d8086d3b2c4124dd318b1f6d` |
| 11_EDITOR_INTEGRATIONS.md | `6ee73c3aa3045e02c2a141c6a8c4a7ebfb7bc7b573d25da9c9ce7e0e24129393` |
| 12_PERFORMANCE_AND_RENDERING.md | `e975a6b62e5d9d562e44bcfdf470b5f406e2773db6e85ba16b2e2f1dbe055dd6` |
| 13_API_AND_JOB_PROTOCOL.md | `bd3dad5733289c1915a36616cda9ea004ff5923791aa0465daa81a5fdfb6ed7e` |
| 14_QUALITY_AND_TEST_PLAN.md | `0728680f52510e712a350019928e619a0d2ae714254565a4de53d85015ab5929` |
| 15_EVALUATION_AND_BENCHMARKS.md | `16d05ae8406807a60e8b14133ea7b0519855efda45215a845a4fac751d69447b` |
| 16_IMPLEMENTATION_BACKLOG.md | `add03868f6abd58da57eb3ca40c257eabbcb4e2e563a0d733ff8200f06cf6d75` |
| 17_CODEX_HANDOFF.md | `89c0957a10f08e9cf48c475a1864c9b1326434ba8178a3795d418a910d84b182` |
| 18_RISK_REGISTER.md | `467c7f06d38c6369fb3c26bd4e528ad127eb531bace7776ff94a089ef67af943` |
| 19_REFERENCE_FIXTURES.md | `f30025ec37da21f3881e450d41710605cb521ff09ef601cb05558a7d40c072ce` |
| 20_RESEARCH_AND_SOURCE_REGISTER.md | `068c7468d050bb742713cb4694edc97402cb914b16545de6c8682b9b346d6eb8` |
| 21_DEPENDENCIES_AND_LICENSES.md | `b02b81de4f773d606b5f955908d8307dfa08106fa42c0b03fdae239abf0a07de` |
| 22_SECURITY_PRIVACY_AND_PACKAGING.md | `b5b4a1084a9993b5ee30fe75a8e7b033fcd2851d42cb8e4df0b7047ef37d04d1` |
| 23_RELEASE_GATES.md | `b78a87197607897b936ae3c2ee8b399ca8d5da491460a29b90caba043e557711` |
| 24_TRACEABILITY_MATRIX.md | `d0254e28cef549f519045de7555231487c58ebb15fee0fe92e389446247d32ca` |
| 25_ADVANCED_EXTENSIONS.md | `7be1c963e80fccab7bd540633348aad7ad9c0c97a54593d6de892b912ed7aa87` |
| 27_STAGE_PLANS.md | `86a76da59a01e11d4d5f445743f02629bdd629183bb4565f4d926392b34a289b` |
| 28_SETTINGS_CATALOGUE.md | `8ef28bb1ec3dcf4d0f7f26d684b5797c0b7045873dabddb0634f8578d06497f0` |

### 6. Planning revision verification

The revision check ran in the local workspace on Darwin arm64 with Python 3.9.0. It compared the 26 original design fingerprints before refreshing them. Twenty-two pre-existing documents matched the original bytes. The changes were to the entry point, PRD, backlog and handoff, with two new planning documents and this updated report.

| Check | Observed result |
|---|---|
| Numbered source documents | 29 documents in sequence. Markdown fences balanced and 111 local file/heading links resolve. |
| Product coverage | 54 PRD requirement IDs match 54 unique traceability rows. The stage plan includes 27 workflow stories. |
| Stage coverage | Each of the 81 backlog tasks maps to exactly one of 28 stage slices/research items. Dependencies resolve and are acyclic. TG-000 is the sole unblocked initial task. |
| Test references | 72 named tests in the catalogue. Test references in the backlog, traceability matrix, stage plans and settings resolve, including compact ranges. |
| Settings coverage | 97 settings/policy rows across six areas, eight deferred capability families and eight settings acceptance cases. Proposed defaults are marked in 28. |
| Consolidated edition | All 29 source documents appear in order, local anchors resolve and fenced content matches the source documents. All 28 current design-file hashes match the refreshed table. |

At the planning checkpoint, the embedded-code experiments remained historical evidence and all implementation gates were open. Document 17 holds the current implementation checkpoint.

### 7. December integration refresh

The integration refresh incorporates the reference workspace, colour acceptance steps, export and preview checks, the [lighting and camera roadmap](#document-27) and the offline lighting experiment. The current settings catalogue includes ten deferred capability families. The master was rebuilt in numbered order from local sources. Checks cover 28 design fingerprints, 29 source documents, balanced Markdown fences, local file and stage links, 81 backlog identifiers, eight Draft 2020-12 schemas and the canonical proposal fixture. The [handoff](#document-17) distinguishes native development checks from planned research, customer evaluation and release acceptance.

---

# Document 27

## ThemeGrade — Stage Plans and Acceptance Evidence

Planning baseline 1.1.0, 25 November 2026. Updated 12 December 2026. The [reference workspace](#reference-workspace) is available in the local `p0-p4` app. Continue with [real lighting and camera qualification](#lighting-and-camera-roadmap) and [presentation measurements](#a3-keep-media-work-off-the-main-thread). For a fresh implementation, start at [P0](#p0--prove-offline-replay).

[16_IMPLEMENTATION_BACKLOG.md](#document-16) owns task dependencies and [23_RELEASE_GATES.md](#document-23) owns phase exits. A task can start as soon as its own dependencies are verified, even while a sibling slice is open. The same test can provide evidence for multiple slices when the build, configuration and subcase match.

### Problem statement

A creator needs to grade a still or short video against a visual direction, refine the grade without losing prior work, reuse approved choices within a theme and return predictable media to the editor. The application has to preserve original media, exact settings and the distinction between an accepted grade and a preference for future work. The backlog already defines the technical pieces. Each stage below ties those pieces to an observable outcome, failure case and evidence record.

### Solution

Build one path from source to pinned recipe and offline replay first. Expand that path to stills, then exact-time video and optional language assistance, then reviewed local control and preference evaluation, then a distributable app and editor exchange. Give each path a normal entry point and a durable result that a reviewer can independently verify. Later host wrappers share the renderer, recipe and dependency contracts.

### User stories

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

### Implementation and testing decisions

- The native coordinator command surface is the seam for stateful flows. Drive import, comparison, feedback, jobs and export through real entry points using a temporary content store and the bundled database. Inject faults at the job, I/O or provider boundary. Assert visible state and durable receipts, pointers, revisions and artifacts.
- The stable C ABI and render CLI are the seam for deterministic pixels. Use independent analytic expectations and fixtures from [19_REFERENCE_FIXTURES.md](#document-19). Compare CPU and Metal at the same processing stage. Assess encoded output through decode/reopen checks with the codec's own tolerances.
- The native app is the seam for minimum-window behaviour, keyboard navigation, VoiceOver, chosen profiles, cancellation and real import/export. Use the actual host application for Final Cut, Resolve and plugin gates. Record automation and human inspection independently when both are used.
- Use recorded planner fixtures for deterministic orchestration and controlled HTTP replies for the native cloud adapter. Treat live vision/tool capability, aesthetics and personalization benefit as different results that require their own tests.
- [28_SETTINGS_CATALOGUE.md](#document-28) specifies setting ownership and visibility. Freeze values at their owning boundary. A future preference applies when the next eligible context or export snapshot is created.
- Every slice yields at least one observable proof. Save the exact command or manual sequence, build identifier, environment, fixture/dependency digests, case results and paths to safe evidence. Use the task record in 16 and the gate report in 23. Record `skipped_with_reason` for any check that could not run. Tests listed under a slice are focal cases. Run all applicable cases from [14_QUALITY_AND_TEST_PLAN.md](#document-14) at its phase gate.

### Stage map

The [Match Look stage plans](../docs/match-look-stage-plans.md) cover reference matching and customer validation. Stages 1–5 have development implementations. Stage 6 still needs rights-cleared briefs, full-clip review and blinded judgments. [Stages 7–11](#lighting-and-camera-roadmap) have local experiments under TG-077.

| Stage | Start and parallel opportunities | Demo and exit |
|---|---|---|
| P0 | TG-000, then TG-001/002. Start CPU, storage and transport branches at their verified task frontier. | Real generated still, immutable saved recipe and offline reopen on Mac. TG-013 / G-P0. |
| P1 | Enter after TG-013. Theme bootstrap can begin before full preview, then joins history/feedback. | Import, compare, approve, remember, reopen and export a still. TG-029 / G-P1. |
| P2 | Enter after TG-029. Once video import is verified, audio is its own branch. | Grade a short clip, compare a scoped revision and export an exact pinned version. TG-046 / G-P2. |
| P3 | Local work starts after TG-046. Ranker eligibility/solver may start earlier once TG-021 and TG-022 pass. | Reviewed moving mask, lock proof, sound preference eligibility and honest evaluation. TG-058 / G-P3. |
| P4 | XML parse/mapping can start after TG-046. Replacement rendering also needs TG-049. Full release needs TG-058 and the distribution evidence. | Certified Final Cut return, Resolve file/LUT check and clean Mac release install. TG-071 / G-P4. |
| P5 | **Deferred.** FxPlug and OFX independently become eligible after TG-071. | Per-wrapper native host proof. TG-076 / G-P5. |
| R | After TG-071 and any task-specific dependency. | An independently validated capability contract for the chosen extension. |

### Reference workspace

The reference guides the look. The creator decides where the image may change. Use a photo or one chosen video frame as the target. Keep the saved grade visible for review and let the creator reject a match. Keep explicit theme feedback separate from Apply and export.

| Stage | Product coverage and state | Demonstration and exit evidence |
|---|---|---|
| W1 · Find and compare | P1-A, P2-A · implemented locally | Open the native workspace with an empty library, a missing file, a wide still and vertical video. Find a clip, set a reference, switch Original, Split, Result and Pair, and toggle both panels. Check 1024 × 700 and 1440 × 900, keyboard focus, VoiceOver and Reduce Motion. Keep the source aspect and exact playback frame. |
| W2 · Choose what moves | P1-B, P2-B, Match Look 2–3 · implemented locally | Compare Full look, Colour and Tone, strength zero and a single facet. Verify the recorded selection after reopening. Review which parameters stayed fixed, including the current grade as the base. A weak fit must explain why the image stayed unchanged. |
| W3 · Preserve and inspect | P3-A/B, Match Look 4–5 · implemented locally | Mark skin, a logo and a background separately. Save and reopen locks, change exposure and compare fully covered pixels with the saved baseline. Inspect the result against the reference, including two separate rectangles. Repeat with a reviewed video mask. Test Unlock, overlaps, a stale review, a cut, an occlusion and a missing source. |
| W4 · Check the delivered colour | P1-D, P2-D, P3-D, Match Look 6 · open | Reopen the actual PNG16, JPEG, ProRes and H.264 files. Compare tagged colour, geometry, exact frames, neutral areas, target swatches and protected areas against a frozen recipe. Complete [the acceptance sequence](../docs/match-look-stage-plans.md#reference-first-acceptance-sequence) using rights-cleared examples. |

W1–W3 describe the development UI. Each row lists the full acceptance work, including cases still open. The [checkpoint](../docs/development-evidence.md#native-reference-workspace) separates executed checks from pending accessibility, presentation, moving-footage and customer evidence. A1 and A2 remain dependencies for release-quality export and editing. A3 and A4 can reuse the same source, project revision, grade, mask and frame records.

**Current review tools.** The [local viewer](../docs/match-look-review.md) presents one blinded assignment per participant and records complete playback, usability and preference. Choose the analysis scope before the study. The [mixed-input check](../docs/development-evidence.md#match-look-stages-6-to-11) independently replays the saved grade on each development export. Human acceptance and named camera calibration remain open.

### Lighting and camera roadmap

The aim is to keep the chosen look as a person moves from sunlight into shade, with the creator deciding which lighting changes to preserve. A fixed shot match remains the default. The development app can now measure a stable patch or approved track, adapt exposure and white balance, and store the approved result as replayable keyframes. The [full plan and input matrix](../docs/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs) distinguish four direct SDR routes from 32 combinations that involve camera development.

The [native integration](../docs/development-evidence.md#native-lighting-and-camera-integration) covers an experimental subset of TG-077. Technical cubes, Core Image DNG and fixed-rate silent CinemaDNG produce SDR media for the same matching and export path. Independent validation and the TG-071 release dependency remain open. The [offline exposure experiment](../docs/development-evidence.md#controlled-exposure-experiment) tests the Stage 7a hypothesis outside the app. Shipping requires independent approval of the extension. Keep the current SDR workflow and v1 replay stable. Start with the first lighting test on SDR, then qualify each camera route independently. Do not require a RAW decoder to improve ordinary footage.

| Match Look stage | First demonstration | Condition for advancing |
|---|---|---|
| 7 · Adaptive lighting | Compare the fixed grade with a precomputed exposure curve on a known ramp in one shot. Add white balance and reviewed subject tracks separately. | Reduce measured drift without visible pumping. Prove cuts, intentional fades, pins, unselected ranges and playback order are safe. Keep weak intervals unchanged and flag them. |
| 8 · Log photos and video | Show a documented profile and gamut with its technical conversion applied once. | Verify the still and clip independently against chart values, including wrong-profile and double-conversion failures. |
| 9 · RAW photos | Develop one camera family and approve its reference rendering. | Reproduce the development offline and verify skin, swatches, highlights, orientation and the full-resolution file. |
| 10 · RAW video | Decode one recording format using a pinned decoder and frame metadata. | Prove exact frame selection, audio sync, seek and export agreement, resource limits and cancellation. |
| 11 · Mixed inputs | Match a Log clip to a RAW photo, then a RAW photo to a selected Log frame. Repeat for each eligible direction. | Compare against independently normalised controls. Record the supported profiles, actual exports and Stage 6 customer results per route. |
| 12 · Advanced calibration | Fit one reviewed sRGB 3D LUT using aligned colour pairs or an explicitly labelled tonal palette estimate. Preserve manual controls, region locks and video lighting keys. | Check independent held-out colours, ambiguity, unseen hues, clipping and exact export after reopen. See the [Stage 12 checks](../docs/match-look-stage-plans.md#stage-12--advanced-reference-matching). |
| 13 · Colour guides | Combine up to four paired swatches, with protection precedence. | Verify overlapping and incompatible shades, ordering, removal and a saved result. |
| 14 · Local contrast | Estimate residual texture or tune three tonal bands before local layers and locks. | Check spatial boundaries, CPU and Metal agreement, portability and explicit limits on LUT export. |
| 15 · Viewpoint and light | Align mild viewpoint changes and review two to five samples for one shared clip look. | Verify unrelated negatives, indexed timing, adaptation boundaries, saved keys and stale reviews. See [calibration checks](../docs/match-look-stage-plans.md#stages-1315--calibration-across-subjects-and-lighting). |
| 16 · Before the look | Adjust light on a tracked subject before the creative grade. | Compare CPU and Metal with a nonlinear LUT and spatial contrast. Preserve old recipe bytes, lock order and replay. |
| 17 · Subject selection | Offer on-device face and person boxes and let the editor review the track. | Reject stale selections. Support manual correction, no detection and cancelled review. Never approve a suggestion automatically. |
| 18 · Mixed lighting | Measure one approved subject and a separate stationary background patch. | Avoid double correction and pause both readings on overlap, occlusion or weak evidence. Inspect both traces. |
| 19 · Temporal smoothing | Adjust steadiness and subject tolerance over presentation time. Stage N16 of the [next stage plans](../docs/next-stage-plans.md#n16--steady-light-as-one-problem) replaced the moving average with one solved curve. | Check irregular timing, flashes, cuts, excluded ranges and anchors. Replay saved keys in any seek order. |
| 20 · Camera latitude | Offer highlight roll-off and shadow lift during development. | Check DNG, CinemaDNG, Log and SDR inputs. Preserve originals and zero settings. Compare clipping and noise. |
| 21 · Colour drift | Check every frame of a chosen shot against a reference, paused frame or stable area on demand. | Report colour, stops, clipping and unverified frames. Support cancellation, navigation and invalidation. |
| 22 · Field checks | Measure a separate patch before and after adaptation using a fixed creative table. | Require declared thresholds and coverage. Record controlled runs separately from unmodified natural-light footage and reviewer decisions. |

For new camera approvals the project retains a separate technical record per asset. Inspect Match Inputs shows the active pair after reopening. Keep existing references adds a camera target without replacing the set. Adaptive lighting checks patch spread and track coverage, marks uncertain frames, offers a subject tolerance and requires previewing an actual change.

The creator can use a developed photo or a selected developed frame as the reference. Preview each technical transformation independently of the creative look. Explain missing profiles, lost highlight detail and conflicting light sources. Distinguish preserving a region as it looked in each original frame from actively stabilising it against a target. [Failure cases and checks](../docs/match-look-stage-plans.md#failure-cases-to-prioritise) cover the limits of both approaches.

### Architecture upgrades

The [12 December review](../docs/development-evidence.md#architecture-review-on-12-december-2026) reproduced five problems on `f66f16a`. [Local regression checks](../docs/development-evidence.md#export-recovery-and-preview-checkpoint) now pass for A1. A2–A4 have local implementations and [integration checks](../docs/development-evidence.md#native-lighting-and-camera-integration). A1–A4 give the recommended implementation order within the existing product phases. Keep the current task dependencies, release gates, recipe format, colour engine, exact frame index and sandboxed analysis process. The two A1 failures affect export and recovery acceptance under G-P2 and G-P4.

| Order | Existing work affected | Result to demonstrate |
|---|---|---|
| [A1](#a1-protect-exports-and-live-jobs) | P1-D, P2-C/D, P4-C · TG-006, TG-026, TG-040–TG-042, TG-067 | Every successful export matches its receipt. Recovery leaves live work alone. |
| [A2](#a2-separate-export-and-editing-lifetimes) | P1-A/D, P2-A/C · TG-010, TG-017, TG-025, TG-026, TG-033, TG-040 | Changing the selection preserves frozen exports and unsaved adjustments. |
| [A3](#a3-keep-media-work-off-the-main-thread) | P1-A, P2-A, P4-C · TG-014, TG-015, TG-030, TG-031, TG-068 | Large imports and rapid selection changes leave the workspace responsive and show the correct preview. |
| [A4](#a4-separate-workflows-from-storage) | P3-A/C, P4-C · TG-048, TG-049, TG-054, TG-065 | Tracking and evaluation run outside persistence while the coordinator retains sole authority to commit results. |

#### A1 Protect exports and live jobs

**Implemented and tested locally.** Both codecs now reject changed bytes and refuse replacement of a verified stage. Attempt ownership prevents a second updated process from interrupting a live writer. Real process death, snapshot retry, still and LUT recovery passed. Retain the cases below as regressions. Recheck on release hardware and distribution builds. Avoid simultaneous access from older versions.

1. **Start with the failed MOV case.** In `VideoExportRecoveryTests.swift`, hash a staged ProRes fixture, truncate it, then call `completeVideoExport` with the original digest. Require rejection, no published file and no success receipt. Keep an unchanged MOV as the positive control. Run `xcrun swift test --filter VideoExportRecoveryTests` before and after the fix.
2. **Verify at publication.** Share the single-file checks in `ExportRecovery.swift` across stills and videos. Verify the actual staged bytes off the main thread, recheck file identity and changes before exclusive rename, and bind the receipt to the verified digest. Keep the LUT directory checks and recovery journal. Avoid holding the library write lock during a full video hash.
3. **Establish recovery ownership.** In `ProjectCoordinator`, `LibraryMaintenance` and `Jobs`, distinguish a live writer from an abandoned session before cleaning staging or interrupting jobs. Test with two real processes. A second opener must leave the first writer's jobs and files intact. After the writer exits unexpectedly, recover once and retry the original snapshot with a new attempt ID.

**Exit evidence** (T-MEDIA-05/06, T-DATA-01/05/07, T-IPC-05). Cover ProRes and H.264 truncation, same-length changes, file replacement, cancellation, disk full and crashes either side of rename. Independently hash successful outputs and compare receipts after reopen. Preserve originals and existing destinations. Repeat PNG/JPEG and LUT recovery.

#### A2 Separate export and editing lifetimes

**Implemented subset.** Still and LUT exports have their own ticket and cancellation control. Analysis cancellation, clip changes and project changes leave publication intact. A cancelled video verification cannot clear the following retry. Video progress is scoped to the attempt. An in-memory exposure and saturation draft follows its clip occurrence, base grade, mapping and edit interval across seeking, playback, duplicate occurrences and project switches. Saving trims existing animation. Changing scope offers Save, Discard or Cancel. A stale draft cannot overwrite a newer grade. The existing frozen video export still defers a selection change until it finishes.

Keep A1's publication and recovery cases as regressions. Verify video export navigation across occurrences and projects while monitoring cancellation and delayed progress.

The app retains one interval per occurrence during this session. Save before quitting. Draft recovery after a crash remains a separate improvement. Keep mask drawing protection and block export of uncommitted adjustments.

**Exit evidence** (T-UI-01/04, T-IPC-04/05, T-VIDEO-02, T-REPRO-01). Switch clips and projects during export. Compare the result with a run that stays on the original selection. Explicit cancellation must still work. Set +1 EV on frame 0, step to frame 1 and back, then repeat with playback and a second occurrence. Verify no draft loss, cross-scope change or new grade until Save. Check stale analysis cannot apply.

#### A3 Keep media work off the main thread

**Implemented subset.** Selecting an existing still reads, verifies, decodes and downsizes the original on a serial preview actor. Superseded work is cancelled and the result must match the active selection. Still export and video retry verify the source in background tasks. The [4K test](../docs/development-evidence.md#export-recovery-and-preview-checkpoint) measures selection return, preview readiness and main actor responsiveness separately.

**New import path.** MediaIntake prepares still pixels, preview or reference PNG, hash and bookmark in the background. A profile declaration binds the exact JPEG bytes and original selection. Video import prepares the exact frame index, metadata and fingerprint off the main actor. Publication rechecks ownership and revision. The application benchmark reached 51.48 ms idle and 59.64 ms during UHD export at p95 on the M2 Pro, measured from a draft event to the matching WindowServer frame. This passes the 100 ms target for that workload. Physical scanout, memory pressure and slow storage remain separate checks. [Current measurement](../docs/development-evidence.md#local-release-verification-on-12-december-2026)

**Exit evidence** (T-UI-04, T-PERF-01/02, T-MEDIA-07). Repeat the Release 3840 × 2160 PNG16 to 1280 × 720 measurement. The 556 ms baseline covers three synchronous calls only. Record main-thread stalls, elapsed processing and actual presentation separately. Trace rapid A → B → C selection, delayed reads, cancellation, source replacement and memory pressure during export. Only C may become current. Verify full-size output and timing remain unchanged. Use [12_PERFORMANCE_AND_RENDERING.md](#document-12) sections 7 and 8.2 for the separate 100-change warm preview test and its 100 ms p95 target.

#### A4 Separate workflows from storage

The new `ThemeGradeWorkflows` SwiftPM target owns worker dispatch for tracking chunks, their scheduling and ranker evaluation. A shared runner checks cancellation and closes failed attempts. Persistence freezes the inputs, checks source and revision ownership, verifies artifacts and publishes the result atomically. Ranker evaluation stays inactive.

**Exit evidence** (T-VIDEO-05/06, T-IPC-04/05/06, T-LEARN-06/07, T-REPRO-01). Compare the same rotated VFR fixture before and after extraction. Check reviewed mask digests, exact frame intervals, offline replay, PCM sync and protected pixels at the same colour stage. Inject stale context, cancellation and worker failure. No failed attempt may publish a proposal or activate a model. Run the development worker tests and the packaged XPC tracking and recovery checks separately.

Record each result against the tested commit and profile in [development evidence](../docs/development-evidence.md), including failed and skipped subcases. Update the [handoff](#document-17) with the next unverified case. Customer evaluation, accessibility, actual editor testing and signed distribution retain their own evidence requirements.

### P0 — prove offline replay

**Entry.** TG-000 is ready. Record the actual OS, architecture, SDK, compiler, build tools, selected dependency revisions and which target checks this environment can run. Treat candidate dependency resolution and API discovery as bootstrap evidence. Engine/ABI, Metal parity, production helper and clean-install verification are scheduled with their implementation and release tasks.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P0-A Bootstrap and contracts · TG-000–TG-003 | Establish the repository modules and task runner. Validate shared types and canonical encodings across consumers. Extract and regenerate the fixture set. | Record host report, provenance and reproducible locks or a specific pin/platform blocker. Preserve raw fixture hashes from generation. Reject invalid profiles, duplicate keys, malformed time/IDs and mismatched digests. T-DATA-04, T-IPC-02. |
| P0-B Real renderer and durable coordinator · TG-004–TG-008 | Render the same fixture directly and through the C ABI. Install actual SQLite DDL and immutability triggers and persist source/recipe dependencies through coordinator commands. | Recompute the exposure oracle `0.125 × 2 = 0.25` before encoding. Compare direct and ABI output, reject invalid frame descriptors and run analytic colour cases. Inject failed blob publication and lost acknowledgement. Check prior valid state and idempotent replay of the command. T-COLOR-01/02/03/05, T-DATA-01/02/06, T-IPC-03/04. |
| P0-C Worker, recorded proposals and native replay · TG-009–TG-013 | Negotiate the worker protocol, run a cancellable fixture job, materialize recorded siblings and open a generated sRGB still in the native viewer. Change exposure, commit, close and reopen. | Record transport/error/cancel/restart results and exact build and settings. Candidate IDs map to immutable versions with equal before/after project revisions. Offline replay reproduces the pinned profile, recipe, dependencies and CPU fixture output. Prove source bytes unchanged and retain the actual native demo. T-IPC-01/02/03/05/06/07 and T-MODEL-01. |

**Exit.** TG-013 consolidates G-P0. The portable path can produce real evidence independently. Native replay remains open until it runs on the target platform. Full comparison feedback, approved theme memory and reference fitting enter P1.

### P1 — finish a still and reuse a theme

**Entry.** G-P0 evidence, generated fixtures and a supported real SDR still for the final walkthrough. Core manual controls and still export work offline. T-COLOR-06 here covers global/LUT conformance. Bundle serialization becomes a P2 requirement.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P1-A Import, view and edit · TG-014–TG-018 | Import tagged PNG/JPEG/TIFF cases, confirm an allowed missing-profile case, compare matched views and edit the six bounded operations. Commit one version per gesture and walk history after reopen. | Asymmetric orientation, tagged profile, alpha and same-view screenshots plus state assertions. Check CPU/Metal parity and CPU fallback. Cancel a gesture, change profile and test cache invalidation, revisit an immutable version and reject unknown profile/media. T-MEDIA-01/04/07/08, T-COLOR-06/07, T-REPRO-01. |
| P1-B Theme control and memory · TG-019, TG-020, TG-022 | Create two themes, approve a grade locally, explicitly add an example to one theme and pin the successor. Retrieve eligible examples for that theme. Exercise rename/archive and rules-only duplication. | Show exact event scopes, IDs, receipts and both project pins across restart. Force a theme-head change during Add to theme and resume without duplicate evidence. A wrong-theme source scores zero eligible foreign examples. T-LEARN-01/02/03/05 and FR-013. |
| P1-C Comparable candidates and references · TG-021, TG-023, TG-024, TG-027 | Select a reference and facets, run the fitter against a nonidentity base, compare two saved candidates and replay or adapt an approved outcome. | Materialize siblings before comparison. Verify equal/neither actions, unknown dependencies, zero-strength base identity and unchanged values outside the selected parameter mapping. The gallery makes unavailable examples visible. T-LEARN-03/04 and FR-046. |
| P1-D Portable deliverables · TG-025, TG-026 | Export tagged PNG16/JPEG and a supported complete-grade .cube. Show the exact profile and output meaning before enqueue. | Decode PNG16 and check M01. Exercise transparent JPEG background, cancelled publication, smallest passing LUT grid and ineligible grade paths as applicable. Reparse the actual written LUT and validate its manifest. T-MEDIA-05/06 and T-INTEG-01. |
| P1-E Close the still workflow · TG-028, TG-029 | Complete import → grade → compare → approve → remember → reopen → export with a supported real still and no credentials. | Record keyboard and VoiceOver checks at the declared window baseline, saved example/replay proof and required P1 cases. Audit labels for recorded mode and disabled capabilities. TG-029 consolidates G-P1. |

### P2 — carry grades through exact-time video and audio

**Entry.** G-P1 evidence, native media fixtures and target Mac. Add optional provider configuration only where exercised. The deterministic workflow can run with the live capability disabled.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P2-A Source time through player and grade · TG-030–TG-034 | Index CFR/VFR H.264 and ProRes, scrub exact samples, review and correct a shot map, select representative frames and commit per-shot looks as complete hold anchors. | Keep decode/profile/range/precision evidence and assert identity of unaffected samples and cut boundaries. Exercise two occurrences of the same source, rotated media and wrong-PTS/proxy cases. T-VIDEO-01/02/03/04, T-UI-04 and applicable T-MEDIA cases. |
| P2-B Frozen intent and optional provider · TG-035–TG-038 | Build a context with selected source/reference frames, current scope, pinned theme and bounded candidate tools. Materialize a recorded revision and exercise the native adapter through HTTP fixtures. | Record context/diff and permitted disclosure categories. Change a reference or base while work is running and reject late apply. Exercise invalid tool output, credentials, rate limit, cancellation and offline flow. Enable a named live model only with T-MODEL-03 evidence. T-IPC-04/05, T-MODEL-01/02/04 and T-SEC-01. |
| P2-C Audio and frozen exports · TG-039–TG-041 | Export 24-bit PCM in ProRes master at the supported source rate/layout. Produce a review H.264 copy, including a portrait framing case and explicit CFR conversion. | Keep audio-impulse trim/sync results, PTS/interval comparison, reopened output metadata and encoding snapshot. Change the recipe and settings while queued and confirm the planned version still renders. Test source-limit handles, two occurrence bindings and unsupported audio. M12/M14 media checks precede the actual FCP return checks in P4. T-MEDIA-02/03/05/06. |
| P2-D Recovery and portable memory · TG-042–TG-045 | Reopen after interruption, resume supported work through the recorded job rules, export/import a bundle, inspect/revoke evidence and pin a prior theme version. Show source-aware diagnostics. | Inject worker restart, cancel and disk-full, verify no incomplete publication, then reopen the last valid grade. Validate linked and included media policies, exact-hash relink and missing artifacts. Prove historic replay survives evidence revocation and cache cleanup. T-DATA-05/07/08, T-IPC-05/06/07. |
| P2-E Close the video workflow · TG-046 | Produce a short supported clip export with preserved audio/time and an explicit review variant. | Cover M01–M15 by the media owner contract, run the target-hardware preview/export suite, and record actual enabled codecs, paths and provider status. TG-046 consolidates G-P2. |

### P3 — protect regions and evaluate personalization

**Entry.** G-P2 for local controls. Arrange authorized moving footage and a held-out evaluation corpus for the applicable evidence gates. Synthetic fixture results can establish engineering correctness before real-footage review.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P3-A Select, track and review · TG-047–TG-049 | Draw a source-normalized mask, track a moving subject, correct a bad span or mark it explicitly invisible, then approve the exact reviewed interval. | Keep review markers, mask digests and before/after deviations. Exercise exit, occlusion, re-entry, bad transform and old revision replay. Block final export of a proposed, unknown or unreviewed span. T-VIDEO-05/06. |
| P3-B Grade and lock a range · TG-050–TG-052 | Apply ordered local layers at exact times, pin a full-RGB lock and exercise a bounded region proposal against the lock. | Measure target/outside-mask and fully protected pixels against their own oracles, including signed intermediates and CPU/Metal. Exercise overlapping different baselines, ambiguous targets, shuffled sample order and explicit unlock. T-COLOR-04/06/08/09, T-VIDEO-02/06 and T-MODEL-04. |
| P3-C Eligibility, ranking and rollback · TG-053–TG-055 | Build a frozen same-theme evidence set, fit/validate the 32-feature ranker and exercise informative comparison gating. | Keep group split, exclusion reasons, reproducibility report and acceptance metrics. Cover ties, neither, insufficient evidence, stale training, revocation and ranking-only changes in an eligible successor version. T-LEARN-03/06/07/08. |
| P3-D Measure and close · TG-056–TG-058 | Run B0–B5 as applicable and measure concurrent playback, analysis and export on the target Mac. | Record corpus rights/identity, disjoint groups, ranker comparisons, review sample coverage, temporal errors and unmeasured claims. Preserve inactive ranker fallback and disabled or experimental tracking status when evidence requires it. TG-058 consolidates G-P3. |

### P4 — return a Final Cut project and ship the standalone app

**Entry.** XML acceptance work can start at its own frontier. Gate closure requires P3 evidence, named actual Final Cut and Resolve versions, authorized fixtures and the production signing environment. Run portable exchange and recovery checks while host or signing proof is pending.

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P4-A Supported gap/cuts timeline to written duplicate · TG-059–TG-062 | Import `fcpxml_1_10_cuts_v1`, bind each repeated occurrence independently and emit graded ProRes replacements plus a duplicate timeline. | Keep original hashes, used edit ranges, source mapping, requested/achieved handles and audio/timecode metadata. Reparse the produced XML. Unsupported transitions, nesting, retimes and unknown resources have actionable preflight output. T-INTEG-02/03 with M12/M14. |
| P4-B Real editor round trips · TG-063 | In Final Cut, import the returned timeline and inspect shot order, replacements, gaps, audio and timecode. In Resolve, exercise rendered-media and LUT workflows. | Save host/build/OS, exact fixture/build, output properties and actual app outcomes. Record the Resolve file and LUT assumptions and the FCP subset by test. Missing host evidence leaves the corresponding gate open. |
| P4-C Integrity and sandbox · TG-064–TG-068 | Restore a portable retained project, isolate the production helper, exercise privacy/deletion and migration/recovery, then measure the shipped profile. | Demonstrate durable dependency closure, downgrade/newer-engine handling, safe recovery, effective entitlements and peer boundaries on the shipped helper. Keep codec and resource figures from the actual build and hardware. T-REPRO-02, required T-SEC cases, T-PERF-01/02 and migration subcases of T-PACK-03. |
| P4-D Release candidate and gate · TG-069–TG-071 | Create the signed/notarized bundle, install on a clean Mac, launch offline and deliver onboarding and supported limits tied to its capability manifest. | Keep build checksum, signing/notarization records, SBOM/notices, package suite, clean install/replay proof and 54-FR disposition. Keep any required missing host, integrity or packaging result open. TG-071 consolidates G-P4. |

### P5 — editable host effects

**Deferred.** Deferred to a future release by owner decision on 13 December 2026; see [next stage plans](../docs/next-stage-plans.md#deferred-to-a-future-release).

| Slice and tasks | Build and demonstrate | Evidence, failure and handoff |
|---|---|---|
| P5-A Final Cut · TG-072, optional TG-074 | Load a saved grade in FxPlug with actual host profile/time/geometry mapping. If selected, validate a separate Workflow Extension handoff. | Exercise reopen, random-order requests, proxies, eligible recipe dependencies and installation on the named host. T-INTEG-04. |
| P5-B Resolve · TG-073 | Load a saved grade through OFX in supported Resolve contexts. | Exercise tiled, concurrent and out-of-order requests, saved parameters/dependencies, mapping and unsupported-context behaviour. T-INTEG-04. |
| P5-C Distribution and conformance · TG-075, TG-076 | Check renderer parity and packaging against the standalone grade. | G-P5 permits a wrapper release for one verified host. Scope that release report and manifest to its actual matrix. Keep the complete two-wrapper backlog tasks open until their listed dependencies pass. |

### Research and later capabilities

Use [25_ADVANCED_EXTENSIONS.md](#document-25) for extension readiness. Keep each capability versioned with its own defaults, artifacts, replay compatibility and launch decision.

| Task | First proof and required decision |
|---|---|
| TG-077 Adaptive lighting, camera inputs, wide gamut and HDR | Follow the [lighting and camera roadmap](#lighting-and-camera-roadmap). Version the lighting model and each camera adapter independently. Validate scene and display order, metadata and reimport. Keep HDR delivery a separate capability with its own viewing tests. |
| TG-078 Texture | Freeze the seed/time/coordinate and tile/halo contract. Validate impulse/ramp, random-order and full-frame/tile parity. Record render/plugin and LUT representability separately. |
| TG-079 Learned reference or local planner | Select a licensed, pinned and runnable adapter. Test output through bounded recipes and compare with the relevant deterministic baseline on the predeclared held-out set. |
| TG-080 Windows feasibility | **Deferred** to a future release by owner decision on 13 December 2026. Prove portable recipe/bundle replay on the target OS and document the native shell, media, GPU, security and packaging capabilities that still need their own contracts. |

### Current implementation boundary

The workspace changes preserve the existing fitter versions and SDR media boundary. Optional lighting uses global keys and masked exposure and white balance before the creative grade. Face and person suggestions remain editable drafts. Log and RAW development create separate SDR renditions. Automatic skin detection, automatic logo recognition, HDR, new host wrappers and distribution certification remain separate work. Product scope continues to follow [02_SCOPE_AND_DECISIONS.md](#document-02). [17_CODEX_HANDOFF.md](#document-17) records the current build and next evidence.

---

# Document 28

## ThemeGrade — Settings and Capability Catalogue

Planning revision 1.1.0, 25 November 2026. This is the implementation inventory for options in the v1 plan, the P5 host paths and the currently specified extensions. Domain documents own wire names, bounds and numerical behaviour. The labels in this catalogue describe product controls. Use existing domain fields and commands when implementing them.

### 1. Ownership and behaviour

| Owner | When a setting takes effect | Reset, reopen and portability |
|---|---|---|
| View/session | On the current view. A preview cache entry includes any display, purpose or resolution input that affects its pixels. | Reset the view without making a grade or evidence event. Reopen an existing project using valid view settings or the documented view default. |
| App/local preference | On subsequent local work or UI actions. The app can keep preferences per installation. | Restore local defaults without changing project files, theme evidence, grade hashes or an existing export snapshot. Keychain credentials have their own explicit removal action. |
| Asset/project | Source interpretation is recorded against an immutable source binding. An active project mapping, selected reference, instruction or theme-pin change uses its guarded command and invalidates affected context. | Reopen the saved binding and version. Portability follows 09. Bookmarks stay native; relink uses a full byte hash. |
| Theme/version | Theme metadata uses the metadata guard. Eligible rules, examples, revisions and rankers change through immutable theme versions. | Show active theme default and each project's pin separately. Rollback selects a prior version through the appropriate guarded command. |
| Recipe/version | Commit exact values after validating the whole recipe, including referenced artifacts, profiles and source time. | Resetting controls commits a new recipe when applied. Old values remain replayable. A temporary comparison/bypass view does not edit the saved recipe. |
| Job/snapshot | Resolve and freeze exact settings when planning or enqueueing; validate against the capabilities and guards that govern execution/apply. | Retry uses the recorded context when the job contract permits it. Rerunning with new settings is a new request/snapshot. Persist reproducible options without secret values or live system objects. |
| Capability/build | Fixed or derived by the validated engine, platform, dependency lock or policy. Display in diagnostics/preflight as relevant. | Unknown version or unsupported mode gives a specific reason. Capability probes and versioned changes govern enablement. |

Defaults marked **Proposed** fill product or presentation gaps for implementation review. **Explicit** means the user must make the indicated choice. **Derived** means resolve and display the actual value where useful. **Gated** means expose an enabled control only under its tested capability. Other defaults and bounds are sourced from the indicated contracts. Applicable controls reject invalid numeric or enum input through the domain validator. Preflight shows a disabled option's reason and an available supported route when useful.

The Settings view groups app preferences and policy in the main workspace. The viewer and inspector hold editing controls. Import, Export and Editor Exchange own decisions made for a particular asset or job. Theme management holds theme actions. Settings and About expose the build and capability summary. This routing keeps canonical recipe, feedback and export state in their existing owners.

### 2. Viewer, accessibility and local workflow

Owners and acceptance are in [03_UX_AND_WORKFLOWS.md](#document-03), [05_COLOR_ENGINE.md](#document-05), [12_PERFORMANCE_AND_RENDERING.md](#document-12) and [14_QUALITY_AND_TEST_PLAN.md](#document-14).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Workspace arrangement | **Proposed** use the layout and collapse order in 03; retain user-sized panels locally if implemented. | App/view, P0 shell and P1 full layout. Minimum supported window 1024 × 700 points. |
| Viewer source | **Proposed** current working grade; Original, Result or selected Reference. | View, P1. Original uses the declared display pipeline. Reference retains its own interpretation. |
| Zoom and aspect | **Proposed** Fit; 100% source inspection; mobile framing/safe area where applicable. | View, P1. Preserve source aspect and match comparison panes. Inspect full source pixels at 100%. |
| Before/after position | **Proposed** 50% divider; continuous keyboard/pointer adjustment within the view. | View, P1. Expose the percentage accessibly. Hold source sample, profile and display transform constant. |
| Proxy / source inspection | Default proxy long edge 1280; source inspection on explicit 100% request. | View/capability, P1/P2. Label proxy and stale previews. Under pressure reduce preview resolution under 12. |
| Preview view profile | `srgb_display_v1` when requested for preview; OS-managed display conversion. | View/build, P1. Preview cache identity includes view profile and display configuration. Export uses its frozen pipeline. |
| Mask overlay and safe-area guides | **Proposed** hide overlays outside their workflow; show named mask/review states and a user-controlled safe-area guide. | View, P1 guides/P3 masks. Overlays apply to the viewer. |
| Visual motion and text scaling | Follow system Reduce Motion and system text scaling. | App/view, P1. Verify fit, controls and focus with representative settings. |
| Shortcuts and remapping | Defaults in 03. Remap where conflicts arise. | App, P1, with playback/time navigation added in P2. Space/arrow shortcuts respect text focus. Candidate shortcuts preview only. |
| Playback and ranges | Play/pause, step one presentation frame, set in/out and inspect source time. | View/project, P2. Use the exact sample and half-open ranges. Persist only committed mapping/grade choices. |
| Diagnostics display | **Proposed** detailed measurements collapsed until requested. | View, P2. Distinguish grade clipping from source interpretation and expose source-aligned temporal diagnostics. |
| Language, accessibility appearance and theme | **Proposed** follow system appearance and accessibility settings; v1 starts with the supplied English product copy. | App, P1. Custom UI themes and additional localizations are unassigned extensions. |

### 3. Source, grading and reference controls

Owners are [05_COLOR_ENGINE.md](#document-05), [06_VIDEO_AND_MASKS.md](#document-06), [08_AGENT_AND_MODEL_CONTRACTS.md](#document-08), [09_DATA_MODEL_AND_STORAGE.md](#document-09) and [10_MEDIA_AND_EXPORT.md](#document-10).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Original storage | User-selected external reference; **explicit** managed copy. | Asset, P1. P2 bundles can include authorized source bytes. Cache cleanup preserves source data and required artifacts. |
| Input format | Probe file contents. Required still paths: PNG 8/16-bit, JPEG 8-bit RGB and supported TIFF 8/16-bit. Required video paths: SDR H.264 8-bit and ProRes 422/422 HQ. | Asset/build, P1/P2. SDR HEVC Main/Main10 **gated**. Profile, channels, scanning and resource constraints in 10 still apply. |
| Source colour interpretation | Use verified metadata when unambiguous. **Explicit** qualifying declaration if the media policy allows. | Asset, P0 contract/P1 still/P2 video. Allowed encoded profiles are declared sRGB and verified SDR Rec.709 under 05/10. Unknown/unsupported sources require a supported interpretation or a new converted source. |
| Working/input transform | `linear_rec709_d65`; derived range, matrix, clean aperture, pixel aspect, orientation, alpha and decode path. | Asset/build, P0–P2. Same bytes under a new interpretation invalidate dependent preview/analysis identities. Internal working profile is unavailable as an import choice. |
| Recipe output profile | **Proposed** use the supported source-appropriate profile for a new identity recipe, subject to format contracts. The recipe supports `srgb_display_v1` or `rec709_bt1886_zero_black_v1`. | Recipe, P0/P1. Exports needing another profile use the recorded conversion plan in 10. |
| Exposure | `0` EV; finite −4 to +4 stops. | Recipe, P0 exposure demo/P1 manual; P3 local where applicable. |
| Warmth | `0`; finite −1 to +1. | Recipe, P1. Normalized creative control. |
| Tint | `0`; finite −1 to +1. | Recipe, P1. Normalized creative control. |
| Contrast | `1`; finite 0.5 to 1.5. | Recipe, P1. Engine defines the pivot and mathematical meaning. |
| Tone curve | `[0, 0.25, 0.5, 0.75, 1]`; exactly five finite nondecreasing ordinates in [0,1]. | Recipe, P1. Fixed knot positions and endpoint behaviour under 05. |
| Split tone | Shadow and highlight vectors each `[0, 0, 0]`; finite components −0.1 to +0.1. | Recipe, P1. Engine owns weighting and range. |
| Saturation | `1`; finite 0 to 2. | Recipe, P1. Uses the declared luminance definition. |
| Adjustment draft, reset and bypass | Committed recipe until a gesture starts. Cancel draft, reset parameters to their identities, or compare in bypass. | View/recipe, P1. One commit per completed gesture. Applied reset creates a version. |
| Global LUT file/table | No LUT in the identity recipe. Accept one verified 3D `.cube` of size 17, 33 or 65, unit domain and declared sRGB-encoded input/output. | Recipe, P1. Pin canonical artifact digest. The engine uses trilinear, red-fastest data. Unsupported camera/shaper/1D LUTs fail admission. |
| Clarity | Off by default. **Make Clearer** measures blur and grain, then starts Sharpness at 100% and Texture at 50%, or 20% when the photo may show a face. | Recipe, still photos only. Optional `detail`; see [05 section 3.0](#document-05). Not in copied grades, styles or .cube files. |
| LUT strength | **Proposed** `1` when explicitly attached. Finite [0,1]; `0` bypasses the full LUT stage. | Recipe, P1. Separate from reference fit strength. |
| Reference source and frame | Initial selection null; explicitly saved empty selection valid. Attach a supported still or choose exact representative video frames. | Project, P1/P2. A selected reference records its own asset/interpretation; video binds index and source PTS. |
| Reference method | Baseline deterministic fit uses one selected reference against the resolved base; the P2 planner can use up to three selected reference frames. Replay of an approved result is a separate action. | Job/project, P1/P2. Keep the chosen frame and options in frozen context. |
| Calibrate Look | Automatic or Tonal palette. Strength, Colour and Tone start at 100%. Retain skin tones starts at zero. One protected sRGB swatch with adjustable tolerance and up to four paired colour guides. | Apply saves the resulting 33³ table and strength. The mix and guide pairs are session controls. Protection wins over guides and saved region locks apply last. |
| Local contrast | Off by default. Match estimates residual texture on aligned training blocks. Manual gains range from −65% to +85% across shadows, midtones and highlights. | Both calibration sheets. The optional LUT manifest 1.1.0 carries spatial detail and colour protection for whole-frame rendering. Remove local contrast leaves the colour fit intact and is undoable. |
| Calibrate Across Frames | Select two to five frames in one shot. Exposure starts on and white balance starts off. Measure a fixed patch or approved track. | The first selected frame anchors the interval. Review every selection after adjustments. Save one clip table with the lighting keys. |
| Find faces and people | On demand on a paused source frame. | The selected box becomes a draft. Check edges, save and approve before tracking. |
| Check colour drift | Choose the active reference, paused frame or a stable patch. Start with a colour distance of 4 in CIELAB a* and b* and an exposure tolerance of 0.25 stops. | Check up to 10,000 frames within a shot. Separate unverified matches from high drift and clipping. No grade changes. |
| Camera development | Highlight roll-off and shadow lift both start at 0% and go up to 100%. | Retain the chosen settings with an approved SDR rendition. Keep the original for redevelopment. |
| Reference facets | Default all six: `palette`, `exposure`, `contrast`, `shadow_depth`, `highlight_softness`, `saturation`. Any nonempty unique subset. | Project, P1. Palette → warmth/tint; shadow → curve y[1]; highlight → y[3]; remaining three → matching scalar. Automatic `skin_treatment` **gated**. |
| Reference strength | `1`; finite [0,1]. `0` reproduces the resolved base. | Project, P1. Unmapped parameters freeze. The global fitter rejects bases with local layers or locks. |
| Reference fitting policy | Derived 64×64 linear analysis, alpha threshold 0.99 and at least 1024 qualifying samples in each image. Search uses 5/9/17 probes per coordinate pass and at most 260 evaluations. | Build/job, P1. Only native-derived fit bounds may narrow the prescribed intervals while containing the base. Improvement below `1e-6` returns the base. |
| History and restore | Show working and accepted pointers. Preview, compare, apply, approve, undo and redo available for eligible versions. | Project, P0 save/reopen/P1 history. A historical edit creates a child. Apply uses the existing immutable version. |

### 4. Scopes, themes and planning

Owners are [03_UX_AND_WORKFLOWS.md](#document-03), [07_THEME_MEMORY_AND_LEARNING.md](#document-07), [08_AGENT_AND_MODEL_CONTRACTS.md](#document-08), [13_API_AND_JOB_PROTOCOL.md](#document-13) and [22_SECURITY_PRIVACY_AND_PACKAGING.md](#document-22).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Theme selection and pin | One exact active theme/version per project. Choose or create an isolated theme. | Project, P1. A project pin change stales older context. Already accepted grades keep their own bound versions. |
| Theme management | Create, rename, archive/show archived and explicitly duplicate rules only. | Theme, P1. Archive changes visibility. Duplication creates independent theme and rule IDs with origin provenance. |
| Correction scope | `shot` when there is no region. Choose `region`, `shot`, `project` or `theme` when eligible. | Project/context, P1/P2; P3 region. Region requires a valid target/time; project shows affected shots; theme carries visible confirmation. |
| Candidate and comparison actions | Preview/apply; prefer A, prefer B, equal, neither or keep current. Optional reason for supported feedback. | Project/context, P1. Both versions already materialized. Keep current adds no pairwise judgment. |
| Recipe diff and explanations | On-demand show what changed, including measured differences and executed parameters. | View/context, P1/P2. Explanatory text has no effect on recipes, evidence or grading scope. |
| Grade approval and teaching | Ordinary approval is shot-scoped. **Explicit** theme Add action for an example or confirmed rule. | Project/theme, P1. Record actual events and preserve pending macro receipts across conflicts or restart. |
| Rule settings | Target, preference, applicability and allowed parameter constraint: equal/minimum/maximum. Conditions may include media kind, luminance class, profile and tags. | Theme, P1. Only confirmed rules enter an active version. Validate numeric bounds and surface contradictions by rule ID. |
| Evidence management | Inspect examples, rules, selection/history and provenance. Revoke future eligibility, choose a prior pin or separately activate a valid theme version. | Theme/project, P1 views/P2 revoke and rollback. Keep historical recipes and versions referentially intact. |
| Retrieval | Exact pinned-theme membership; at most three eligible examples. Explicit selected approved outcome gets priority. | Derived planner policy, P1. Descriptor, distance and tie-break rules are fixed in 07. Empty lookup permits manual reference or baseline. |
| Ranker | Initial state inactive. Activate for new proposals only through a validated successor version. | Theme/capability, P3 **gated**. Require the prescribed 8 source groups, 6 training/2 validation, 24 non-tie comparisons and held-out activation checks. Allow inactive retrieval fallback. |
| Ranker training policy | Fixed 32-feature float64 model with regularization 0.01, split seed 1729, up to 4096 eligible comparisons. Activation minimum accuracy 0.60 and required log-loss improvement of 0.02 over the constant predictor. | Build/job, P3. The full activation criteria, including incumbent comparison and regression checks, are in 07. These values are versioned policy. |
| Comparison prompting | User can decline. Default visible set is the best retrieved candidate and up to two alternatives; at most two comparison requests per editing turn. | Job policy, P3; candidate tray P1. Skip records no preference. Pool and thresholds in 07 are algorithm settings. |
| Model mode | Local/manual baseline. Recorded planner only in explicitly labelled development/test paths. Remote planning stays off until configured and enabled. | App/capability, P0 recorded/P2 cloud. Replay renders saved artifacts locally. |
| Global/provider/project policy | Global enable plus project permission plus explicit Generate/Revise action. **Proposed** new projects default to cloud disallowed until set for the project. Imported bundles cannot enable cloud. | App/project, P2. Offline switch prevents new requests and cancels queued cloud work under 22. |
| Provider and model configuration | First registered adapter `anthropic_messages_v1`; model ID explicitly configured. Registry pins adapter/API and records configured/resolved identity. | App/capability, P2 **gated**. Show disclosure and run valid vision/tool probe before live use. Provider endpoint is adapter-owned. |
| Credential | **Explicit** add/remove in the native provider setup. | Keychain, P2. Never bind a key to portable settings or worker inputs. |
| Request budget | Defaults: 3 candidates, 32 edits/candidate, 4096 output tokens, 60,000 ms wall time. Explicit user budget may lower them. | Settings/job, P2. Freeze limits per request. Adapter error handling/remaining deadline govern retries. |
| Request image budget and disclosure | At most 14 images, long edge ≤1024 pixels. Up to 8 source frames, 3 explicit references and 3 eligible example pairs subject to the shared slot cap. | Derived provider policy, P2. Include required source/reference inputs and only whole optional pairs. Show actual included derivatives and context categories. |

### 5. Video, local changes and tracking

Owners are [05_COLOR_ENGINE.md](#document-05), [06_VIDEO_AND_MASKS.md](#document-06), [10_MEDIA_AND_EXPORT.md](#document-10) and [12_PERFORMANCE_AND_RENDERING.md](#document-12).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Source occurrence and mapping | 1× baseline; select occurrence and exact trim. | Project, P2. Positive rate 1/4–4 and freeze are represented but **gated**. Reverse, variable rate and frame synthesis are deferred. |
| Shot map | Deterministic proposed cuts; manual insert, delete or merge. | Project/artifact, P2. Version marks; dependent analyses refresh. |
| Representative samples | Quantiles `{0, 0.25, 0.5, 0.75, 1}` with duplicate removal; 96-frame asset budget with batching. | Derived analysis policy, P2. User-selected reference frames and correction anchors bind to their own job. |
| Scene group | Manual approval, choose reference shot and a representative frame for each member. | Project, P2. Keep groups intentional and preserve independent occurrence bindings. |
| Group exposure matching | **Explicit** enable; derived correction clamped to ±0.75 EV and quantized to 1/24 EV. | Project/recipe, P2. Ineligible source measurements or out-of-range final exposure yield review/warnings per 06. |
| Keyframe interpolation | Per-shot compile uses `hold`. Valid authored transitions use `hold` or `linear`. | Recipe, P2 global/P3 local. Complete OpsV1, exact PTS and deterministic behaviour at boundaries; terminate interpolation at cuts under 06. |
| Region selection | Manual polygon/box/brush with additive/subtractive corrections. Optional model click/box suggestions **gated**. | Mask artifact, P3. Coordinates use the orientation-normalized source. |
| Mask feather | **Proposed** 0 px for new manual masks; valid radius [0,32] in mask pixels. | Mask revision, P3. Store the processed plane and parameters. Map the overlay through the recorded view-to-source transform. |
| Mask tracking and anchor | Manual anchor path. Every build includes the pinned `farneback_v1` worker. Optional `sam2_adapter` **gated**. | Analysis job/artifact, P3. Correct anchors, explicitly mark invisibility or restrict source range. Store immutable revision and provenance. |
| Tracking review | `proposed`, `needs_review`, `approved`, `rejected`; individual sample visibility `visible`, `invisible`, `unknown`. | Mask revision, P3. Review exact span; final export requires approved coverage. Confidence is a diagnostic. |
| Local layer enable/range | Select a validated mask revision and exact half-open range. A layer is inactive outside its range. | Recipe, P3. Range and keyframe edits create new versions; scope remains explicit. |
| Local layer opacity/order | **Proposed** initial 1; finite [0,1]. Apply in explicit array order. | Recipe, P3. Uses full OpsV1. LUT is global only. |
| Appearance lock | **Explicit** select mask, range and compatible baseline ancestor; `restore_baseline`. | Recipe, P3. Full RGB at full coverage, with feather blending. Resolve incompatible overlap through explicit revision/unlock; strength is fixed by coverage. |
| Tracking and shot thresholds | Detector threshold 0.50 and flash threshold 0.10 under 06; tracking review confidence 0.80, area change >2×, centroid >0.15 image diagonal, checkpoint every 150 frames. | Build/analysis policy, P2/P3. Record adapter/build and thresholds in reproducibility evidence. |

### 6. Export, bundles and editor exchange

Owners are [05_COLOR_ENGINE.md](#document-05), [09_DATA_MODEL_AND_STORAGE.md](#document-09), [10_MEDIA_AND_EXPORT.md](#document-10) and [11_EDITOR_INTEGRATIONS.md](#document-11). Show resolved format, profile, dimensions, timing, audio, handles, capabilities and destination in preflight as applicable.

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Still output preset | **Proposed** choose PNG16 initially. `still_png16_srgb` is 16-bit RGB/RGBA; `still_jpeg_srgb` is 8-bit JPEG quality 0.95. | Job, P1. Use embedded sRGB and correct alpha policy. |
| Video output preset | **Explicit** `master_prores422hq_709` or `review_h264_709`. | Job, P2. Master: MOV, 10-bit 4:2:2, PCM when used. Review: MP4, H.264 High 8-bit 4:2:0, AAC-LC when used. Native capability self-test required. |
| Output dimensions and resize | Still/master retain size by default; review fits 1920×1080 landscape or 1080×1920 portrait box with no upscale. Permit supported declared downsize. | Job, P1/P2. Resolve `none` or `box_area_linear`, clean aperture and encoded size. Preserve aspect and use linear box-area sampling. |
| Padding | `none` unless explicitly selecting permitted `edge_to_even` padding. | Job, P2. Record unpadded clean aperture and final encoded dimensions. |
| Alpha and background | PNG preserves alpha when present. JPEG and video are opaque; **explicit** working-linear RGB background [0,1] per component when needed. | Job, P1/P2. Reject transparency without an eligible policy. |
| Output transform | Preset profile and frozen record; explicit 05/10 conversion plan when recipe encoding differs or mixed profiles need one timeline output. | Job, P1/P2. sRGB for stills; defined Rec.709 treatment/tags for video. Transform once from final working-linear and record provenance. |
| Timing mode and frame rate | **Proposed** family default `preserve_source_timing` where the selected preset/path supports it; `cfr_sample_hold` needs an explicit positive rational output rate. | Job, P2. Show whether samples can duplicate/drop. Respect host project constraints. |
| Audio | **Proposed** `preserve_programme` for supported available audio; explicit `omit` for video-only when an existing programme is present. | Job, P2. Preserve mono/stereo and 44.1/48 kHz. Master PCM 24-bit; review AAC-LC 96 kbit/s mono or 192 kbit/s stereo. Unsupported layout or mixed rates follow 10. |
| Encoder controls | Derived codec, depth, chroma, rate, GOP, tags and allowed platform encoder settings. | Job/build, P1/P2. Pin encoder record digest. H.264 bitrate/GOP and ProRes GOP derive from 10. Raw controls stay build-owned. |
| LUT export mode and size | `lut_cube_global`; complete grade when representable, or explicitly selected and labelled global-only job. Grid auto-selects smallest passing 17/33/65. | Job, P1. Manifest records both profile IDs, engine and measured approximation limits. Offer rendered output when unrepresentable. |
| Destination, output selection and cancellation | **Explicit** native destination and bound grade/occurrence selection. Cancel before publication is available. | Job, P1–P4. Reserve unique output and refuse aliases. Validate reopened output before atomic completion. |
| Export source availability | Reverify original/dependency hashes. Relink a missing source or pick another eligible job. | Job, P1–P4. Cached preview can be browsed; any preview-only export would need a separately defined and expressly chosen capability. |
| Handles and timecode | Finished master defaults to zero handles. Editor handoff requests 1 s each side by default, clipped to media. | Job, P2 snapshot/P4 host exchange. Record requested and supplied ranges. Preserve supported timecode or disclose mapping/limitation. |
| Bundle media policy and size | Choose `linked` or `include_sources`. **Proposed** default linked with explicit include choice. Declared size limit defaults to 50 GiB. | Job, P2/P4. List media and size, verify all durable dependencies and relink originals by SHA-256. |
| Bundle conflicts and compatibility | Import validated entities; block differing bytes for existing immutable IDs. Separate import-as-copy remains optional under 09. | Project/job, P2/P4. Validate old engine requirements, bounds and object closure before publication. |
| Final Cut import and return | Explicit project selection and preflight; `fcpxml_1_10_cuts_v1` only. `editor_prores_replacements` returns a duplicate with per-occurrence media. | Job/capability, P4. Choose supported embedded audio preservation where applicable; connected audio and unsupported items follow 11. |
| Resolve interchange | Rendered media or manifest-bound compatible global LUT. | Job/capability, P4. Verify actual supported host settings and profile placement. |
| Editable effect and Workflow Extension | Separate per-host FxPlug/OFX effect capability. Optional FCP Workflow Extension convenience path. | Host/capability, P5. Bind profile, time, transforms and artifact dependencies from the shared contract. |

### 7. Privacy, resources and technical policy

Owners are [09_DATA_MODEL_AND_STORAGE.md](#document-09), [10_MEDIA_AND_EXPORT.md](#document-10), [12_PERFORMANCE_AND_RENDERING.md](#document-12), [13_API_AND_JOB_PROTOCOL.md](#document-13), [21_DEPENDENCIES_AND_LICENSES.md](#document-21), [22_SECURITY_PRIVACY_AND_PACKAGING.md](#document-22) and [23_RELEASE_GATES.md](#document-23).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Backend | CPU reference at P0. **Proposed** prefer validated Metal at P1 when available with recorded CPU fallback. Force backend in test/diagnostic profiles for parity work. | Build/diagnostics. Record actual path and numerical mode. |
| Cache controls | Disk previews default capped at 10 GiB; explicit clear previews. | App, P1. Report preview usage separately from durable artifacts and active staging. Eviction must respect export reserves and dependency retention. |
| Hardware memory budget | Native min(4 GiB, 25% RAM); GPU min(2 GiB, 12.5%) within unified memory; worker min(2 GiB, 15%). | Build/scheduler, P0–P3. Soft budgets, measured in target profile. |
| Job staging/frame pool | Default 4 GiB staging per job, 512 MiB per derivative initially; at most 3 full working frames per active rendering pipeline. | Build/scheduler, P0–P2. Configure budgets before job creation, enforce global admission and validate disk before work. |
| Worker transport and scheduling | Private framed JSON-RPC, 8192-byte header, 8 MiB body, 5 s negotiation deadline. Default one heavy Python computation, one video export, up to two decode streams, newest preview per viewport. | Build/scheduler, P0–P2. Bounded queues, progress throttled at 10 Hz per job. Record configuration and effective concurrency in run evidence. |
| Recipe execution limits | 8 locals, 4 locks, 10,000 control keyframes, 128 distinct recipe dependencies; baseline depth 16. | Capability, P3. Count the closure under 08/12. Reject over-budget plans before expensive work. |
| Media resource limits | Stills ≤100 MP/32,768 pixels per dimension. Video ≤4096×2160 or 2160×4096, ≤60 nominal fps, ≤30 min/source, ≤60 min/assembled export. | Capability, P1/P2. Exact format/profile support is enumerated in 10. Probe-gated SDR HEVC; excluded paths remain explicit. |
| Tracker work limits | At most 120 source seconds and 7200 presentation samples per job. | Build/scheduler, P3. Longer ranges use bounded jobs with verified boundary anchors. |
| Deferred analysis and pressure | Prioritize interactive use and evict/pause/reduce optional preview work according to 12. | Build/scheduler, P1–P3. Export uses pinned precision and masks. |
| Local diagnostics | Redacted, local rotating logs; seven-day default and up to 20 MiB per worker stream. | Build/app, P0/P4. Explicit diagnostic export with preview; omit prompts, media, full paths and credentials by default. |
| Automatic upload/sharing | Off by product policy. Cloud planning follows its separately configured provider/project controls. | Build/app, P2/P4. Diagnostics, social publishing and whole-media transfer are excluded from automatic flows. |
| Deletion and retention | Explicit project delete with source retention by default; separately choose deletion of listed managed copies. | App/project, P4. External originals stay user-owned. Feedback revocation follows theme rules; privacy purge needs a distinct defined workflow. |
| Runtime/locks | Inspect app build, deployment target, schema/engine, ABI, helper, adapters, codecs, host probes, dependency locks and actual capability status. | Build/diagnostics, P0 records/P4 release. Component versions are pinned in the build/evidence, rather than settings editable by a provider or bundle. |
| Updates/migration | Manual app replacement acceptable for v1. Validated consistent backup and recovery for schema migrations. | Build/app, P4. Newer incompatible schemas use read-only access with an explanation under 09. |

### 8. Deferred settings by capability

The first three families have [opt-in development controls](../docs/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs). Their defaults for release remain deferred until each capability has versioned settings, bounds, tests and replay semantics. See [25_ADVANCED_EXTENSIONS.md](#document-25).

| Area | Settings to specify at its gate |
|---|---|
| Adaptive lighting | Off by default. Measure a stable patch or an approved track. Correct a subject separately before the creative grade and optionally adapt a disjoint background patch. One curve is solved for each uninterrupted stretch. Steadiness runs from 0, Responsive, to 1, Steady, with 0.5 as the default. Preserve anchors, intentional ranges and pins. Review uncertain frames. |
| Camera Log and wide gamut | Per-input camera, curve, gamut, range and conversion status. Verified transform/config digest, scene/display order and working space, precision, chart and export/reimport validation. |
| RAW photo and video development | Separate decoder capabilities. Pin per-input decoder build, sensor interpretation, white balance, exposure, highlight handling and rendering. Show the approved reference view, video metadata changes and proxy status. |
| HDR deliverables | PQ/HLG and supported metadata/profile variants; reference white and mastering peak; gamut/tone mapping; conversion and SDR preview behaviour; format-specific tags. |
| Texture, halation, glow and dither | Grain seed, source-pixel size, amount, colour/mono mode, response, temporal sampling and algorithm. Halation threshold domain, radius/kernel, RGB weighting, intensity/blend and tile halo. Dither needs its own deterministic contract. |
| Learned reference and segmentation | Checkpoint/build/license, supported prompts and profiles, resource cap, artifact outputs and fallback. A paired-mask reference adapter owns any automatic skin-treatment controls. |
| Local VLM or additional provider | Registry, model/checkpoint, compute and memory profile, context limits, permissions and capability proof. A possible network research worker needs a separate transport and trust design. |
| Wider retiming or editor interchange | Supported mapping/frame policy, audio conformance, editor/profile versions, transform/crop semantics, fallback and host proof. |
| Windows and additional editors | Platform media/GPU/backend capabilities, secret storage, native UI, portable bundle relinking, installer and actual host matrix. |
| Collaboration or SaaS | Account/team ownership, access roles, sharing/upload scope, budgets, retention/deletion, encryption and version conflict handling. |

### 9. Settings acceptance cases

| Case | Expected behaviour and phase evidence |
|---|---|
| New offline workspace | P0/P1. Generated/native still opens, default controls evaluate to the identity recipe, and manual work does not require Keychain or network access. |
| Preference reset during editing | P1. Changing layout, system accessibility and cache settings has no effect on saved recipe hashes, grade pointers or feedback eligibility. |
| Editing setting versus view setting | P1. A committed exposure change produces a child version. Cancelling a draft or moving the compare divider preserves the saved version. See T-REPRO-01 and T-UI-01. |
| Reference options versus a running proposal | P1/P2. Changing a selected frame, facet or strength creates an immutable selection and stales the old apply path. Strength zero reproduces the base; absent/unsupported facets use their documented validation. See T-LEARN-04 and T-IPC-04. |
| Project policy and disclosure | P2. Global enablement alone is insufficient; an out-of-policy request never leaves the app. Turning off cloud leaves offline grade/replay/export available. Imported bundles preserve local policy. See T-SEC-01. |
| Export settings frozen | P1/P2. Preflight resolves dimensions, profile, audio, rate, encoder and output purpose. Changing them after enqueue does not affect the original snapshot or output. See T-MEDIA-05/06. |
| Local mask and lock settings | P3. Feather or approved mask revision change produces a new artifact and grade binding. An unreviewed span cannot enter the final queue and a valid lock restores full-coverage pixels. See T-COLOR-08 and T-VIDEO-06. |
| Versioned capability changes | P4/P5. Changing OS/host/build triggers required revalidation. Unsupported options state their reason and an eligible fallback. Saved grades keep pinned semantics until the compatible runtime is available. See T-PACK-03 and T-INTEG-02/03/04. |
