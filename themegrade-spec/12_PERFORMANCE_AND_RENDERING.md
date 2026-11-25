# ThemeGrade — Rendering, Resource Budgets and Performance Validation

Version: 1.0.0-spec. Normative architecture; all numerical performance targets are proposed and unmeasured.

## 1. Performance contract

The application must respond to editing, preserve numerical meaning and finish exports without requiring model inference. Performance work cannot change the colour equations, silently lower source precision, skip a mask or replace an approved grade with a faster approximation.

The user's M2 Pro Mac is the primary interactive development target. The exact core count, memory capacity, macOS build and storage must be recorded before benchmarking. “M2 Pro” alone is not a complete test configuration. The RTX 2070 Super is an optional analysis/research machine; CUDA is not a requirement for the Mac product.

Separate four workloads:

1. UI and proxy preview.
2. One-time analysis, fitting and tracking.
3. Full-resolution rendering and encoding.
4. Optional external-model requests or preference training.

Report these separately. A fast colour kernel does not establish fast decode or export, and a model's published GPU latency does not establish ThemeGrade performance.

## 2. Rendering interfaces and scheduling

The C ABI in 04 exposes compiled immutable recipes and caller-owned frame views. CPU/GPU handles must not cross ownership boundaries without a documented lifetime. Each render invocation receives a source sample, an immutable recipe, mask/LUT dependencies, requested region and cancellation token.

The native coordinator owns all durable state. Renderers and analysis workers return outputs; they do not mutate SQLite. Compiled recipes are read-only and may be shared. Scratch buffers and GPU command state belong to an invocation or a bounded pool.

Priority follows 13: visible preview, requested export, selected-clip analysis, explicit tracking, batch analysis, optional training/cache work. A new viewport request coalesces older queued requests for that viewport. An already running old request may finish for cache reuse, but its generation number prevents it from replacing a newer displayed result.

The initial limits are one active video export, at most two decode streams, one heavy Python job and at most three in-flight render frames. These limits are configuration values captured in reports; changing them does not justify an unbounded queue. A second export waits in the queue. Starting playback may pause background analysis at a frame/chunk boundary.

## 3. CPU reference and accelerated core

### 3.1 CPU reference

P0 requires the float64-intermediate CPU implementation described in 05. It is the semantic reference for deterministic fixtures. It is not required to meet real-time 4K goals.

A production CPU SIMD path may use float32 but must pass the CPU/accelerated tolerance. It is a distinct backend, not a redefinition of the reference. Disable transformations that change operation order or violate signed-intermediate, threshold and clamp semantics. Exceptions must never escape the C ABI.

### 3.2 Metal backend

Metal executes the same ordered operations. The implementation should fuse global pointwise operations where this preserves the conformance bound. Curve/LUT arrays are immutable buffers or textures bound by the compiled recipe. A finite prebuilt shader library is sufficient; the planner never generates shader source.

The baseline uses explicit bilinear mask interpolation and trilinear LUT interpolation with arithmetic matching 05/06. Hardware texture interpolation is an optional optimization only after it passes the numerical gates; hardware filtering precision must not be assumed equivalent.

At full resolution, global grading is pointwise and needs no image-neighbour halo. Masks are addressed in full source-normalized coordinates even for a partial tile. A tile boundary must not shift sampling or change colour values. Decode/chroma conversion and proxy resampling have their own neighbourhood requirements in MediaService.

GPU work must be associated with the correct Metal device/command queue. A plugin may use a host-supplied queue only under that host API's documented ownership contract. Never globally synchronize unrelated host GPU work as a convenience.

### 3.3 Precision and identity

Full-resolution creative processing uses float32 or the reference's float64 intermediates. Half-float storage or computation is not baseline: it may exceed the 2e-5 numerical gate and requires separate evidence.

Operation-default bypasses are permitted only if they preserve signed intermediates. In particular, an identity local layer must not clamp negative channels produced by global saturation. Final SDR clamping remains at the specified pipeline boundary.

## 4. Proxy previews and full-resolution inspection

The default preview longest edge is 1280. The UI marks a proxy preview and offers 100% source inspection. A proxy is created by linear-light resampling before grading; because grading is nonlinear, this is not pixel-identical to grading at full resolution and then resizing. The app must not use a proxy screenshot to validate final pixels.

A paused 100% inspection requests a full-resolution source region with the exact same recipe. Render an adequate decode region, apply colour and sample masks in source coordinates, then crop the requested view. The UI may initially show a cached proxy while this completes, but must identify that state.

Compare panes must use the same source sample, preview resolution, profile and display transform. Before/after comparison may not show one view with a different tone-mapping or ICC configuration.

Preview output uses the requested view_profile_id; the OS display transform follows exactly once. Export uses the frozen output profile. The cache cannot mix the two.

## 5. Caches and immutable dependencies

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

## 6. Memory budgets and admission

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

## 7. Latency and throughput targets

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

## 8. Benchmark fixtures and procedure

### 8.1 Synthetic reproducible cases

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

### 8.2 Measurement protocol

Record app/core commit, compiler options, dependency lockfile digest, recipe/artifact digests, OS build, machine model, CPU/GPU core count, memory, display resolution, power source and storage filesystem/device.

For kernel microbenchmarks, perform 20 warm-up frames followed by 200 timed frames, repeated five times. Measure GPU elapsed time using completed command-buffer timing, not merely CPU enqueue duration. Record median, p95, p99 and maximum; disclose the percentile definition.

For end-to-end interaction tests, timestamp user/draft event, decode availability, render start/end, display submission and completed presentation where measurable. Use 100 repeated deterministic changes after warm-up. Define a completed preview as the correct generation actually presented, not any cached image appearing.

For exports, run at least three complete repetitions of a 60-second 4K/24 fixture and a portrait 1080p fixture. Report first-run and warmed-run results separately. Do not describe a cold-cache test unless the cache-reset procedure is actually controlled. Reboot/OS filesystem-cache effects must be disclosed rather than guessed.

A sustained 15-minute workload assesses thermal behaviour. Record power/thermal state and performance drift. Do not cherry-pick only the first cool run. Run once with the companion editor open to characterize the user's likely memory competition, reporting it as a separate scenario.

### 8.3 Real-footage evidence

After authorization and data availability, add ordinary daylight, mixed indoor lighting, night footage, skin/foliage, fast motion and occlusion clips. Record camera profile, resolution, codec and provenance. Do not distribute private footage in the benchmark bundle. Synthetic success establishes engineering correctness, not aesthetic quality or tracking reliability.

## 9. Checkpoints and recovery

A render checkpoint identifies the immutable ExportSnapshot, completed replacement clips or lossless intermediate chunks, and their verified digests. It does not identify a half-written final MOV as complete.

The initial implementation restarts an interrupted encoded file. It may reuse independently completed per-clip replacements only if every input/profile/recipe/codec binding matches. A new recipe creates a different job snapshot; it cannot resume into old pixels.

An analysis checkpoint binds source/FrameIndex digests, algorithm/version, completed chunk range and anchors. Resume validates all bindings. The coordinator records the attempt; workers never mark themselves durably succeeded.

If Metal fails, a verified CPU backend can render the same frozen recipe with changed performance disclosed. It cannot reinterpret masks, drop LUTs or bypass locks. If no conforming fallback exists, fail the job and keep previous exports intact.

## 10. Concurrency, determinism and numerical tests

For one backend/build, render the same frames in ascending, descending and interleaved order, including repeated requests. Completed outputs must be byte-identical for the same full cache key. Test that rendering two projects concurrently cannot exchange recipes, masks, texture bindings or display profiles.

CPU reference/Metal comparisons use the 2e-5 maximum absolute normalized-channel gate in 05. Host adapters use the separate 5e-5 gate in 11. Codec exports use the media-specific tests in 10. Passing one of these does not waive the others.

Randomized stress-test request ordering uses a recorded test seed, but the renderer itself contains no randomness in tg-color-1. A test harness seed must not be confused with a creative image-generation seed.

Use runtime sanitizers for CPU buffer lifetime/stride checks and GPU validation during development. These are targeted tests for real cross-process/plugin buffers, not optional benchmark decoration. Run memory-plateau tests with repeated project load/close and mask cache churn to detect retained GPU resources.

## 11. Required benchmark report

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

## 12. References

[Apple M2 Pro MacBook Pro specifications](https://support.apple.com/en-gb/111340) document media hardware. [FxPlug documentation, S31](https://developer.apple.com/documentation/professional-video-applications/fxplug.md) and [OpenFX rendering, S34](https://openfx.readthedocs.io/en/latest/Reference/ofxRendering.html) establish host rendering constraints. The scheduling rules, memory budgets, synthetic workloads and targets in this document are ThemeGrade design decisions and are evaluated under [15_EVALUATION_AND_BENCHMARKS.md](15_EVALUATION_AND_BENCHMARKS.md).
