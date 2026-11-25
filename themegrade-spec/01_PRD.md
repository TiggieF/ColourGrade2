# ThemeGrade — Product Requirements Document

**Planning revision** 1.1.0 · **Date** 25 November 2026 · **Status** specification ready for bootstrap. Implementation and product results are pending.

**Product outcome.** A creator can take an established visual theme to new footage, reach an approved grade with less repeated correction and reopen previous work with its exact grade. The first audience is a filmmaker using an Apple Silicon Mac, with Final Cut Pro as the first timeline integration. The standalone app is the primary experience. Editorial finish can use graded media, compatible LUTs and a supported Final Cut round trip. Editable Final Cut and Resolve effects follow separately.

Product scope and prioritization live here. The [canonical decisions](02_SCOPE_AND_DECISIONS.md) and domain documents own implementation semantics. See the [stage plans and user stories](27_STAGE_PLANS.md), [settings catalogue](28_SETTINGS_CATALOGUE.md), [requirements traceability](24_TRACEABILITY_MATRIX.md) and [release gates](23_RELEASE_GATES.md).

## 1. Product definition

ThemeGrade is an independent AI colourist for short-form videos and still images. A user supplies source media, text, visual references or an earlier approved result. The application proposes editable grades, accepts specific corrections, and retains approved source/result pairs and scoped preferences within a selected visual theme. New footage receives an adapted treatment that uses the appropriate examples from that theme. Previously accepted work remains reproducible.

The value comes from keeping editable grades and approved original/result examples together. A creator can see which example informed a candidate, correct its application to the current source and decide whether that correction belongs in the theme. The pilot measures whether this reduces repeated work on unseen footage while preserving the quality creators accept.

### 1.1 Core jobs

1. Establish a look when the user can describe a feeling or show a reference but cannot choose colour controls.
2. Refine a specific subject, background, colour attribute or time range while retaining accepted aspects.
3. Return to an earlier version or reuse selected aspects of it on another source.
4. Develop a named theme through explicit examples, comparisons and corrections.
5. Apply the theme across a new reel with shot-specific technical corrections.
6. Export results for normal editing, initially in Final Cut Pro, without requiring the host editor to operate ThemeGrade.

### 1.2 Vocabulary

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

## 2. Audience and scenarios

### Primary persona

A creator makes travel, city, automotive, gym or everyday reels. They know whether an image is pleasing but may struggle to express a technical grade. They use a desktop editor for cuts, music and titles, and want the colour treatment to become easier to repeat. The user may work with one camera/phone or several, and may have multiple deliberately different styles.

### Secondary persona

A technically experienced creator or colourist wants fast, inspectable first passes, reference routing, comparison history, local corrections and repeatable handoffs. Manual controls and ordinary exported files remain available.

### Representative scenario

The user creates “Moody city”, imports a street clip and a reference, requests deep blacks and warm subjects, selects one of three candidates, says “less cyan in the shadows”, then “keep the background; the face is too orange”. The app scopes the first correction to the selected shot unless instructed otherwise, protects the accepted background, applies the face correction using a tracked region, and presents the changed result. The user explicitly approves it and saves selected preferences to the theme. On another night street shot, the app retrieves this example, compensates for different exposure, and retains the intended separation. A coastal theme is unaffected.

### Core user journeys

| Journey | User path | Observable outcome |
|---|---|---|
| First grade | Import a supported still → inspect interpretation → edit manually → save → reopen. | The exact grade is available offline, and the original file is intact. |
| Establish a look | Select a visual reference and facets → compare same-source candidates → apply → approve. | The user can see the executed changes and restore any retained grade. Approval records the selected outcome and scope. |
| Carry a look forward | Add an approved example to a named theme → select that version on new footage → request an adapted grade. | The candidate names the relevant example and saved theme version. The earlier approved grade replays with its original dependencies. |
| Protect an approved area | Set a baseline and lock a region → refine a different region over a source time range → review coverage → export. | Protected pixels and the timing of the local correction pass the applicable checks. Conflicting changes are surfaced for correction. |
| Finish in an editor | Preflight the file, LUT or supported Final Cut timeline route → export → open the output in the named host. | The delivered media, profile, timing and applicable audio match the selected route and frozen grade. |

## 3. Scope by release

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

### Release priorities

| Priority | Experience and decision rule |
|---|---|
| Required for v1.0 | The P0–P4 offline grading, replay, source and timing integrity, scoped theme memory, reviewed local control, bounded planner contract, verified editor exchange and standalone installation gates. See [23_RELEASE_GATES.md](23_RELEASE_GATES.md). |
| Available after capability proof | Live provider, optional HEVC variants, optional ranker activation and additional validated adapters follow their individual evidence thresholds. Use the documented fallback and accurate capability state when evidence is missing. |
| After v1.0 | Editable host effects and separately validated extensions in [25_ADVANCED_EXTENSIONS.md](25_ADVANCED_EXTENSIONS.md). Each gets a bounded support matrix and independent acceptance evidence. |

### Settings experience

Manual editing starts from identity controls and a declared source interpretation. The inspector exposes the current scope, real recipe values and reference strength/facets. Export preflight presents resolved profile, format, timing, audio and destination. Theme actions identify the target and resulting pin. Provider setup, cache, accessibility and diagnostics belong to the local app settings. Use the [settings catalogue](28_SETTINGS_CATALOGUE.md) for every planned value, owner, default, validation and availability rule.

## 4. Functional requirements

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

## 5. Nonfunctional requirements

### Correctness and repeatability

All durable edits refer to explicit source assets, clip instances, profile interpretations and time ranges. The renderer is deterministic for a recorded recipe and backend within its specified numerical tolerance. RecipeV1 has no random texture; a future texture extension must save its algorithm, seed and source-frame mapping under a new engine contract. No “latest model” lookup occurs when reopening approved work. A stale analysis result may be inspected as a historical candidate but cannot silently overwrite newer edits.

### Responsiveness

Dragging a manual control must not wait for cloud inference. Preview resolution may decrease during interaction and settle afterward. The UI must remain responsive while analysis/export is queued. Performance numbers in [12](12_PERFORMANCE_AND_RENDERING.md) are proposed release gates and must be measured on documented hardware before marketing claims.

### Storage and recovery

Originals are referenced through durable permissions/bookmarks or explicitly copied. A lost reference produces relinking UI, never substitution of a similarly named file. Persistent recipes/memory use transactions and atomic blob publication. Cache deletion cannot delete originals or approved source/result evidence without an explicit retention operation.

### Privacy

The baseline application has no account requirement. Cloud provider features are optional. Users can see the provider/model and transmitted preview/context category. Full-resolution media upload is not a default. The diagnostic log omits credentials, full prompt text and thumbnails unless the user explicitly chooses a diagnostic bundle containing them.

### Compatibility

Every supported format and host operation appears in a versioned capability matrix. OS/library/host versions used for verification are retained. Unsupported imports fail with actionable reasons. The same recipe across standalone/FCP/Resolve requires explicit matching of colour profiles and effect placement; unknown host configuration is not advertised as equivalent.

## 6. Success metrics

| Product question | Measure | Evidence and decision |
|---|---|---|
| Does an established theme save time on unseen footage? | Primary metric is elapsed wall and active time from usable import to explicit grade approval. Include timed-out and abandoned tasks under the defined budget. | Use authorized held-out recording sessions. Compare structured theme memory with reference-only fitting under matched source and reference budgets. The pilot establishes variance for a meaningful improvement target. |
| Do results remain acceptable as effort changes? | Task and first-proposal acceptance, correction count, repeat preference violations and blind paired preference. | Report completion and outcome quality together. Use the same candidate pool when attributing a benefit to learned ranking. |
| Do localized edits hold under motion? | Mask leakage, protected-pixel deviation and source-aligned temporal checks. | Run synthetic invariants and reviewed authorized moving footage. Activate or describe tracking only at its verified capability level. |
| Can creators finish and reopen safely? | Replay conformance, zero cross-theme retrieval, no source mutation, correct PTS/audio and successful supported host return. | Required engineering checks precede release claims. Record failed cases, eligible formats, builds and platforms in the gate report. |

Exact definitions, controls and statistical procedures are in [15_EVALUATION_AND_BENCHMARKS.md](15_EVALUATION_AND_BENCHMARKS.md). Product targets are unmeasured until the pilot and engineering evidence exist.

## 7. Product acceptance narratives

### Establish and reuse a theme

Given two supported source stills and a reference, the user can create a theme, generate/adjust candidates, explicitly approve one, close/reopen the app, and apply an adapted look to the second still. The app identifies the approved example used and preserves the first result. A new unrelated theme cannot retrieve this evidence.

### Correct one area without changing an approved background

Given a video and an approved background, the user selects a face and requests a scoped change. The application tracks the target, displays the selection and checks the background lock. A conflicting proposal is shown as a conflict, not applied silently. Export matches preview at tested frames within declared tolerance.

### Reject and explain

Given two candidates, the user selects neither and says “both are too orange”. The app stores the comparison as neither, retains the explicit scoped correction, proposes a suitable revision and does not create a false winning candidate for preference training.

### Finish in Final Cut

Given a timeline inside the supported subset, ThemeGrade imports source/clip occurrence mappings, grades clips and renders unique replacements where necessary. A new returned timeline uses the intended media and timing; the original project remains available. Unsupported elements are enumerated before export with a defined fallback.

## 8. Decisions not delegated to an LLM

The model cannot silently choose an unknown input profile, widen feedback scope, waive an appearance lock, overwrite an accepted version, publish a theme, train on another theme, delete source media, activate an unvalidated model, or change a host project. These decisions are enforced by application contracts, regardless of model wording.

## 9. Open inputs with fixed defaults

Camera/profile, representative source clips and exact aesthetic references are not supplied. The default development dataset is declared synthetic SDR fixtures; a real-footage pilot is a later gate. The app has one active theme per project, local metadata storage and no cross-user training. A provider/model is selected through documented capabilities and configuration, with a recorded fixture adapter available for development. These are implementation defaults, not questions that block coding.

| Input or decision | Needed for | Default path while open |
|---|---|---|
| Authorized representative stills and short clips | P1 workflow walkthrough, P2 media/performance and P3 perceptual evaluation. | Start with generated engineering fixtures. Preserve the real-media acceptance item until its evidence exists. |
| Camera/profile and preferred look examples | Mapping practical footage and evaluating relevance of recommendations. | Use verified SDR profiles and a declared baseline. New camera-transform support is a later gate. |
| Provider account/model | Live P2 capability probe and grading study using that adapter. | Manual, deterministic reference fit and labelled recorded fixtures. |
| Exact editor versions, signed distribution resources and clean Mac | P4 host and installation gates. | Verify parser, media and recovery fixtures now. Record each actual editor/installation test when available. |

## 10. Completion standard

The specification is satisfied only by evidence: code, fixtures, reproducible tests, rendered comparisons, import/export checks and a documented pilot. A screenshot of a chat interface, untested model output or a static mock is not completion of the grading/learning workflow. Release criteria are defined in [23](23_RELEASE_GATES.md); implementers must report which phases are complete and which remain gated.
