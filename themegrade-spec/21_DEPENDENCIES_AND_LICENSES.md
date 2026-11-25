# ThemeGrade — Dependencies, Artifact Provenance and Reproducible Builds

Version: 1.0.0-spec. Date: 2026-11-25. This is an implementation selection and verification plan. No dependency installation, model execution or application build has been performed by writing this document. Canonical architecture is fixed in document 02; this file specifies how to make that architecture reproducible without making research availability a launch dependency.

## 1. Dependency profiles

Separate four profiles so that a broken optional model cannot prevent a user from opening a project or exporting an accepted grade.

| Profile | Includes | Must work without |
|---|---|---|
| Core developer | SwiftUI/coordinator, C++ CPU renderer, Metal renderer, native media adapters, SQLite, small Python worker and schema tests | Model weights, API keys, Final Cut Pro, Resolve, network access after bootstrap |
| Product runtime | Signed app, supported native frameworks, bundled worker/runtime, approved numerical/schema dependencies | A developer Python/Conda environment, shell PATH configuration, commercial editor or cloud account |
| Optional intelligence | Explicitly configured provider adapter or individually installed local model adapter | Being imported by core startup code; modifying project state outside coordinator commands |
| Research/evaluation | Isolated experiment environments, public methods/datasets with verified terms, reproducible benchmark tools | Inclusion in the product bundle or activation in normal projects |

The core path includes manual adjustments, original/result comparison, baseline reference fitting, theme memory/replay and deterministic recorded planner fixtures. Recorded fixtures are labelled simulation and never represented as live AI inference. Native rendering and project recovery remain available if the analysis worker fails to start.

## 2. Proposed baseline versions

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

## 3. Required capability checks

### Native build

The build must compile a C++20 function, call it through the selected Swift bridge, render a float fixture on CPU and Metal, and report the numerical deltas required by document 05. Verify SDK/API availability with the macOS 14 deployment target. A successful compile on a newer OS alone does not establish support for older supported systems.

The boundary must define buffer ownership, row stride, channel layout, alpha convention, profile, orientation and error handling. Never let an implicitly converted platform image decide these properties differently across backends. C++ exceptions and Swift errors must have a documented translation boundary.

### Python worker

The worker must start from an explicit app-relative executable path, complete protocol negotiation, validate a request, read an authorised content-addressed input and return a bounded proposal. It must not rely on the user's activated Conda environment, `PYTHONPATH`, default shell or current working directory. Stdout is reserved for framed protocol messages; diagnostics go to stderr or the approved log channel.

The numerical profile needs only the dependencies above. A NumPy-based baseline and regularised ranker do not require PyTorch, CUDA, Transformers, a vector database or a language-model download. If any optional package is missing, capability discovery reports that limitation without failing unrelated methods.

### Media and storage

Native media adapters must probe supported codec/profile combinations and exercise fixtures from document 10. Image I/O decoding must retain or explicitly convert colour metadata. A file extension is not proof of colour space, bit depth or decoder support.

SQLite builds must support the schema features actually used and must pass migration/rollback/backup tests. Use the same bundled library for the coordinator's database accesses. Worker Python's `sqlite3` module must not open the canonical database, even if its own linked SQLite version happens to be newer.

## 4. Optional dependencies and alternatives

| Candidate | Capability and integration status | Default fallback |
|---|---|---|
| Cloud VLM adapter | Optional bounded planning using selected frames/context. Provider/model is pinned in configuration and capability-tested; API credentials are never needed for core tests. | Manual controls, saved recipes, reference fitting, recorded development planner. |
| PyTorch 2.5.1 + torchvision 0.20.1 | Candidate isolated research/inference combination, not a current-latest claim. Verify required operators on CPU/MPS or separately on CUDA. Do not silently run unsupported CUDA code on a Mac [S48]. | Adapter unavailable; other grading remains operational. |
| SAM 2.1 | Candidate segmentation/tracking adapter with official checkpoints. Pin repository revision, model config, weight hash and device behaviour. Benchmark before product support [S18]. | Manual masks, manual keyframes and the baseline tracking implementation defined in document 06. |
| OpenCV headless 4.10.0.84 | Required in the P3 baseline Farneback-tracker worker profile from document 06; optional for P0/P1/manual-only runtime. Install only one cv2 distribution. Record embedded third-party components [S50]. | Manual masks/keyframes remain available when the tracking profile is absent; that reduced profile does not claim the complete P3 tracking capability. |
| OpenColorIO | Later colour-management adapter. Exact library/config version chosen with a validated camera/HDR capability, not installed speculatively [S20]. | Explicit supported SDR pipeline; reject unverified profiles. |
| FFmpeg | Optional benchmark/transcode tool; not required for the native default runtime. Pin exact executable, build flags, linked libraries and provenance [S47]. | AVFoundation/VideoToolbox supported formats. |
| Sequential line search | Optional preference-query baseline, MIT-licensed author code plus its actual transitive dependencies [S13]. | Deterministic candidate variation and the v1 regularised ranker. |

A remote provider SDK is optional; an adapter may use the documented HTTPS API through the native networking stack. This avoids introducing an entire Python SDK solely for transport. The adapter must still implement timeouts, bounded media, schema validation and explicit error translation from document 08. Provider availability is checked at configuration/use time, not used as a startup dependency.

The native app, FxPlug and OFX wrappers share the same renderer/recipe semantics but have separate host SDK build profiles. FxPlug and OFX are P5, not requirements for the first standalone release. Workflow Extensions are an additional UI/exchange surface, not a replacement rendering backend [S31–S34].

## 5. Research artifact adoption matrix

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

## 6. Lockfile and manifest strategy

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

## 7. First runnable path and installation gates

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

### Build support gates

| Gate | Required evidence |
|---|---|
| G-DEP-01 | Clean environment resolves the proposed core pins and produces a complete hash lock. |
| G-DEP-02 | CPU renderer and schema/worker tests run without network, credentials, model files or editor installations. |
| G-DEP-03 | Mac native build verifies interop, Metal output and deployment-target API availability. |
| G-DEP-04 | Bundled worker starts in a clean user account without developer environment variables. |
| G-DEP-05 | Packaged native dependencies and resource notices match the actual binary contents. |
| G-DEP-06 | Optional adapter absence/failure is accurately reported and cannot block core replay/export. |

## 8. Distribution and asset provenance

Use native system UI fonts and simple application-owned graphics initially. A copied icon pack, font, film-emulation LUT or sample clip is an asset dependency and needs the same origin/terms record as code. User-imported media stays local and is not automatically added to distributable fixtures or training sets.

For each asset, store source, creator/owner where known, acquisition method, allowed use, modification history and whether it may be redistributed. A user possessing a reference screenshot does not make it a suitable bundled example. Use generated analytic fixtures and explicitly licensed/owned demonstration footage for public examples.

FFmpeg's obligations depend on its enabled components and linkage; GPL/nonfree options and external codec libraries cannot be ignored [S47]. Keeping FFmpeg out of the native runtime is the default simplicity choice, not a claim that every optional use avoids obligations. If it is shipped later, retain the actual configure flags, notices and corresponding required source materials.

Apple platform frameworks and SDKs are used under their platform terms, not reclassified as permissively licensed libraries. A local development build can use the normal development signing route. Public distribution needs the actual app/worker/plugin packaging and signing process tested; no code-signing secret is required to design or test the portable core.

The project's own source-code licence is a repository-owner release decision. Until it is recorded, do not represent all project code as already MIT/Apache-licensed. This does not prevent implementation, internal testing or preserving provenance. It prevents publishing an inaccurate licence statement.

## 9. Updates and compatibility

A dependency update must state why it is needed, which capability changes, whether it changes rendered pixels/model outputs and whether replay compatibility is affected. Run the smallest meaningful gate set for that risk: numerical fixtures for render dependencies, protocol tests for serializers, migration/recovery for SQLite, and task-specific capability tests for model adapters.

A new model revision does not overwrite a model artifact referenced by an existing grade or theme version. Preserve old artifacts where permitted and necessary for replay, or explicitly mark unavailable inference reproducibility while retaining the already accepted recipe. Accepted pixel rendering must not require re-running an optional model.

No library or model updates itself silently during a user's grade. The UI can report an available adapter update, but project versions remain pinned. If a required artifact disappears upstream, use the recorded permitted local artifact or declare the adapter unavailable; never substitute a similarly named checkpoint without a new version and validation.

## 10. Final integration checks

Before calling a build supported, verify its complete dependency manifest, actual runtime versions, application/worker isolation, offline core behaviour and adapter capability discovery. Recheck the current terms for any newly selected model or dataset at the time it is adopted. The concrete blocked items in this review are unavailable RefRetouch code and restricted VeraRetouch weights; neither blocks the baseline implementation.

All references map to `20_RESEARCH_AND_SOURCE_REGISTER.md`. The practical objective is a small, reproducible core with optional research adapters, so that the user can begin grading their own footage before every research extension is solved.
