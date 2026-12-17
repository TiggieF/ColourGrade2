# ThemeGrade — Quality Plan and Acceptance Test Catalogue

Version: 1.0.0-spec. This document specifies tests to implement. It does not report an application test run. Spec-pack integrity checks are reported separately in the delivered validation report. Numerical expectations live in 05/06/10; deterministic fixture generation lives in [19_REFERENCE_FIXTURES.md](19_REFERENCE_FIXTURES.md).

## 1. Quality strategy

Test the contracts that could destroy reproducibility, misinterpret colour, change a theme incorrectly or lose media timing. A rendered image looking plausible is insufficient. Conversely, passing mathematical tests does not demonstrate that a creator likes the look. Engineering correctness and perceptual evaluation have separate gates.

Use independent analytic values for basic operations, generated state fixtures for transactions, real encode/decode tests for media, and held-out human comparisons for aesthetic usefulness. Avoid tests that only repeat the implementation's own formula without an independent expectation. Retain failure artifacts with source/recipe/profile/version manifests so a coding agent can reproduce the defect.

## 2. Test layers and runners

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

## 3. Colour and replay tests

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

## 4. Data, scope and learning tests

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

## 5. Protocol and model tests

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

## 6. Video, media and editor tests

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

### Future lighting and camera tests

Keep T-COLOR-01 and T-VIDEO-01 through T-VIDEO-06 as regression checks for the current engine. Repeat them with future extensions disabled. A saved v1 project must produce the same grade after an upgrade. Test unsupported formats on both the source and reference import paths.

Under TG-077, compare fixed, adapted and unmodified playback using the same creative settings for the first two. Record measured exposure bias, temporal variation, coverage and false corrections for the [controlled ramp and moving scenes](../docs/archive/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes). Compare intentional lighting changes and pinned areas directly with the fixed grade. Include a dropped track and a return after an occlusion.

For each [camera pairing](../docs/archive/match-look-stage-plans.md#stage-11--qualify-mixed-sources-and-references), record the camera/profile, input role, conversion and decoder versions, chosen reference rendering, independent chart results, rejected cases and decoded export. Verify that replacing a decoder or changing development settings invalidates dependent proposals and caches. Run timing and audio checks whenever the source is a video. Keep unsupported combinations unavailable.

## 7. UX, performance and packaging tests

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

## 8. CI selection and failure handling

Every change runs schema checks and the affected module tests. Changes to profiles, operations, recipe hashing or time mapping also run the complete CPU replay suite. Changes to masks/Metal run parity and out-of-order/tile tests. Changes to exports run media timing/audio/profile fixtures. Changes to learning run isolation, eligibility and fixed-split evaluation. Do not rerun expensive live-provider or host suites on unrelated prose changes.

Before a phase release, run the complete phase gate once on a clean build plus required real-host/manual checks. A failure gets a minimal reproduction manifest, expected/actual result and owner. Fix the cause, rerun the affected test and any concrete risk-based regression set. Do not accumulate broad optional testing after the release criteria are satisfied.

## 9. Completion records

Each test record contains test ID, status, code/build commit, device/OS, dependency lock digest, schema/engine versions, fixture manifest digest, command, start/end time and artifact paths. Status is pass, fail or skipped_with_reason. A required skipped test fails its release gate. Optional capability tests can be skipped only while that capability remains visibly disabled.

The phase report links every user requirement to its implementation and evidence through [24_TRACEABILITY_MATRIX.md](24_TRACEABILITY_MATRIX.md). No test plan entry should be reported as a test result merely because it is written here.
