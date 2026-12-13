# ThemeGrade — Canonical Decisions and Contract Ledger

Version: 1.0.0-spec. Date: 2026-11-25. Status: normative implementation design; no application has been built or benchmarked by this document.

## Authority

This ledger fixes shared decisions for all files in this specification pack. Domain details are authoritative in their named documents. Conflicts must be reported and resolved through a dated decision entry, not silently guessed. MUST, SHOULD and MAY express requirements, defaults and optional extensions. ThemeGrade is a provisional project name, not a claim of trademark availability.

## User requirements

The product is an independent AI colourist for cinematic short videos and still images. Users can describe a target, supply reference media, select a previous approved outcome, refine particular regions or time ranges, and teach a specific theme through accepted results and scoped feedback. Preferences do not automatically transfer between themes. Final Cut Pro is the first editor integration; DaVinci Resolve is also a target. The product is usable without either editor installed. Teaching explanations are optional; grading, reuse and learning are core.

## Locked implementation decisions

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

## Delivery phases

| Phase | Required outcome |
|---|---|
| P0 | Repository, contracts, CPU rendering reference, deterministic fixtures, schema/IPC foundations. |
| P1 | Standalone still-image grading, comparisons, save/replay, theme memory, manual reference selection and baseline reference fitting. |
| P2 | Short video, exact timing/audio export, representative-frame analysis, real optional VLM adapter, scoped conversational revision and theme reuse. |
| P3 | Tracked local adjustments, appearance locks, contextual preference ranking, temporal quality checks and evaluation. |
| P4 | Tested FCPXML import/export subset with graded-media return and release hardening. P0–P4 define product v1.0. |
| P5 | FxPlug and OFX wrappers, advanced editor workflow integration. Separately releasable after v1.0. Deferred to a future release by owner decision on 13 December 2026. |
| R | Optional research includes [within-shot lighting correction and Log and RAW inputs](27_STAGE_PLANS.md#lighting-and-camera-roadmap), HDR delivery, learned reference adapters, preference embeddings and additional platforms. Each requires its own verified contract and gate. |

## Contract ownership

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

## Nonblocking assumptions

Camera model and recording profile have not been supplied. The first implementation uses declared SDR fixtures; camera-specific transforms are additional validated capabilities. No clip or preference dataset has been supplied. Synthetic fixtures establish engineering correctness; perceptual claims require a later evaluation on authorized real footage. The LLM provider/model and research weights must be recorded in an implementation lockfile after availability and capability checks; no unverified checkpoint is a required dependency. These assumptions do not prevent P0/P1 implementation.

## Change control

Changes to operation semantics, colour profiles, time mapping, feedback scope, recipe hashing or theme eligibility require a schema/engine version decision, migration/replay analysis and updated fixtures. A new renderer must retain the old semantics or explicitly migrate with a before/after review. Cosmetic UI changes do not change saved grade meaning.
