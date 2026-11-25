# ThemeGrade — System Architecture

Version: 1.0.0-spec. This is the implementation architecture for P0–P4, with explicit extension boundaries for P5. Read [02_SCOPE_AND_DECISIONS.md](02_SCOPE_AND_DECISIONS.md) first. The architecture is a design; no runtime measurements are implied.

## 1. Architecture goals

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

## 2. Runtime components and ownership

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

## 3. Repository and build layout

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

Use CMake for the portable core, Swift Package Manager for native modules, and an Xcode project/workspace for the app, entitlements and helper embedding. Python dependencies are locked with hashes for the shipped arm64 runtime. No dependency is downloaded at application startup. [21_DEPENDENCIES_AND_LICENSES.md](21_DEPENDENCIES_AND_LICENSES.md) owns external versions and verification obligations.

The root task runner must expose `bootstrap`, `contracts`, `test-core`, `test-worker`, `test-native`, `fixtures`, `benchmark`, `package` and `check-spec-links`. A wrapper script may implement these without adding a task-runner dependency. Commands return nonzero on failure and write machine-readable results alongside concise console summaries.

## 4. Native command boundary

Views dispatch typed commands to ProjectCoordinator. They never call the Python worker or mutate a database row directly. The coordinator returns either a committed receipt or a typed failure. The receipt includes command ID, project ID, new project revision and affected version IDs.

Every durable mutation includes a UUIDv7 `command_id` and the applicable project or theme revision guard; commands affecting a grade also bind the base grade version. Project revision tracks semantic editing context, while append-only candidate materialization, comparison evidence and job metadata do not increment it. The same command with the same canonical payload is idempotent. A changed payload under an existing ID is an error. [13_API_AND_JOB_PROTOCOL.md](13_API_AND_JOB_PROTOCOL.md) owns command envelopes, job state and wire semantics.

For manual slider motion, keep a transient in-memory draft at interactive frequency. Coalesce pointer movement. On gesture completion or explicit Apply, create one immutable grade version and one undo entry. Escape restores the draft's baseline. The UI may show a transient render, but approved exports use only committed versions.

Undo changes an active pointer through a new coordinator transaction; it does not delete version history or overwrite previous recipes. Redo is invalidated by a new branch. Revoking learning evidence is a separate explicit action from undoing a visual edit.

## 5. Rendering API and data ownership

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

Pixel mathematics, operation ordering, curves, LUT interpolation, local compositing and tolerances are defined in [05_COLOR_ENGINE.md](05_COLOR_ENGINE.md). Frame order must not affect output. No renderer API may depend on the previously rendered frame.

## 6. Analysis process and capability boundary

The worker speaks the JSON-RPC profile in 13. It receives a frozen context plus capabilities for per-job staged files. It returns proposed data and artifacts; the coordinator validates bytes and hashes before publication. It receives neither the canonical database path nor a provider credential. A relative file reference is meaningful only inside the authorized job root.

For development, a direct subprocess runner is allowed and explicitly documented as trusted bundled code without an OS isolation guarantee. Production packaging adds `AnalysisHost.xpc` as a sandboxed native helper with no network entitlement. The helper owns Python's private stdin/stdout pipes, forwards framed bytes over a narrow XPC bridge, and materializes only the approved job inputs in its private container. Source handles/bookmarks are scoped to the selected file and released after staging. The canonical database is never shared through an app-group directory with the worker.

Large outputs return as relative artifact descriptors. The native bridge opens the authorized file, verifies its length and digest, copies it to a native staging area, and publishes it into ContentStore. Returning a pathname does not grant access to unrelated paths. No shell command is constructed from a model reply or filename. The worker's module registry is bundled and allowlisted; user text cannot name a Python import.

The helper process may restart after a crash. Restart does not replay a mutation: only idempotent analysis jobs with still-valid frozen context are eligible for a user-visible retry. Training and export jobs require their checkpoint policy; accepted recipes remain accessible if Python fails entirely.

## 7. State, storage and cache layers

There are four distinct layers:

1. Immutable source media, referenced through a bookmark or an explicitly managed copy.
2. Canonical project/theme metadata in SQLite and immutable recipe/evidence blobs.
3. Rebuildable analysis artifacts, previews and masks with explicit dependencies.
4. Ephemeral UI drafts, provider request buffers and per-job temporary output.

Deleting a cache must not delete an approved example, a mask revision required by a saved grade, or the only managed source copy. An artifact promoted to a saved recipe dependency is durable even if it was originally computed as a cache. Garbage collection traces live project, grade, theme and export-manifest references; it respects open job leases. [09_DATA_MODEL_AND_STORAGE.md](09_DATA_MODEL_AND_STORAGE.md) owns concrete tables and bundle rules.

The canonical render-cache key is a digest of source hash, source presentation time, decode profile/configuration, engine version, recipe digest, all mask/LUT digests, output size, backend numerical mode, purpose and view profile. Display-dependent caches also include the display-config digest. A stale preview can remain visible while a new one computes, but must be labelled and never used as export input.

## 8. Main flows

### Import and first grade

The picker grants source access. MediaService probes the file, records immutable metadata and hash, validates the colour-profile declaration, and creates a clip occurrence. The coordinator commits the import, creates an identity recipe, and schedules thumbnails/descriptors. Rendering is available before analysis finishes. Unknown-profile media enters a visible needs-profile state instead of receiving a guessed conversion.

### Conversational revision

The coordinator first stores the user's utterance with explicit scope. It snapshots source, grade, theme and region state. ContextBuilder retrieves eligible same-theme evidence. A planner or deterministic fitter returns candidates. Each passes structural, semantic and contextual checks, then all valid candidates are materialized as immutable unapproved GradeVersions before comparison. Materialization does not change the active pointer or semantic revision. Applying a candidate changes the working grade; approving it is another action; teaching a theme is another scoped action.

### Theme update

Eligible explicit evidence is collected into an immutable candidate theme version. Deterministic retrieval works even when there is insufficient data for ranking. Optional training produces a candidate artifact and evaluation report. Activation validates/selects the existing candidate version and changes the theme's active pointer. The disclosed Add to theme action also updates the current project's pin for future proposals after revision checks; other projects retain their previous pins. Accepted grades retain their exact recipes and versions.

### Export

The coordinator freezes the source mapping, recipe, masks, profiles, codec and destination into an ExportSnapshot. Export preflight verifies sources and representability. A job writes a temporary output, validates duration/metadata and moves it to the chosen destination atomically. The manifest identifies the exact grade. An edit made while export runs creates a different grade and does not affect the running export.

## 9. Failure containment and extension points

An invalid proposal affects its job, not the current grade. A worker crash affects analysis, not source access or manual rendering. A corrupt blob is quarantined and reported with the affected version; it must not be silently replaced with a different example. A GPU failure may fall back to the CPU path only if the same recipe is supported and the user is informed of changed performance. It must not fall back to a different colour transform.

P5 plugins load the same compiled recipe format and renderer. They do not embed a conversational agent in a host render callback. Host-time/profile mapping is an adapter contract with its own tests. Broader camera transforms, texture operations and research models require explicit versioned capability additions, as described in [25_ADVANCED_EXTENSIONS.md](25_ADVANCED_EXTENSIONS.md).

## 10. Architecture acceptance

The first vertical slice opens one declared sRGB image, applies +1 EV through the CPU core, commits the resulting recipe, closes/reopens the project and reproduces it without Python or credentials. The next slice substitutes Metal within the defined tolerance. The next adds a recorded proposal, then theme-scoped evidence, then real analysis. This order establishes the deterministic product foundation before adding model variability.

References: source IDs S36 (Swift interoperability), S37/S51 (Apple media APIs), S38/S54 (SQLite), S39 (JSON-RPC), S40 (canonical JSON) in [20_RESEARCH_AND_SOURCE_REGISTER.md](20_RESEARCH_AND_SOURCE_REGISTER.md). These references support platform contracts; the component split and defaults above are product design decisions.
