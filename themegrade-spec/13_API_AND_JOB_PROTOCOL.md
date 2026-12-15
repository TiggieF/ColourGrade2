# ThemeGrade — Commands, IPC and Job Protocol

Version: 1.0.0-spec. Normative protocol profile `themegrade-rpc/1.0`; domain payload schemas use `schema_version: "1.0.0"`. Read [08_AGENT_AND_MODEL_CONTRACTS.md](08_AGENT_AND_MODEL_CONTRACTS.md) for planner semantics and [09_DATA_MODEL_AND_STORAGE.md](09_DATA_MODEL_AND_STORAGE.md) for durable transactions.

## 1. Boundaries

There are two APIs. The **native command API** changes application state through ProjectCoordinator. The **analysis RPC API** computes results from frozen inputs. They are deliberately separate. Returning a successful worker result never means that a grade was applied, approved, exported or learned.

The standalone application is the only v1 client. There is no public HTTP server, browser automation endpoint, user-script execution API or remote-control listener. A future third-party API needs its own authentication and capability specification.

## 2. Native command envelope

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

### Command catalogue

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

### Transaction sequence and receipt

For every command: validate structure; look up command_id; compare canonical digest; read revisions; validate references/permissions; stage required immutable blobs; begin transaction; recheck revisions; write entities/events/pointers and receipt; increment each affected semantic revision exactly once when required; commit; publish UI notification. Never await a provider or long computation while holding a SQLite write transaction.

`project_revision` is a semantic editing-context revision, not a count of every database write. Active source/mapping/profile/theme-pin changes, working/approved grade-pointer changes, current instruction or selected-reference/options changes and lock changes increment it. RecordFeedback with kind=user_utterance increments it because a new active instruction supersedes the earlier planning context. Other feedback events are append-only evidence and do not increment it until a separate command changes active state. ImportReferenceAsset alone, candidate materialization, job/progress/provenance writes, export enqueue and cancellation do not increment it. Theme-only writes use their expected theme-version guard. A receipt may therefore have identical before/after project revisions. There is still exactly one transaction/idempotency result for every mutation.

MaterializeProposalCandidates validates the whole frozen proposal, creates all candidate GradeVersions in one transaction and records candidate_id-to-grade_version_id bindings. None is approved or selected. Comparisons refer to these actual immutable versions, including the candidate the user never applies. Materializing one proposal does not stale its siblings. ApplyGradeProposal activates the chosen materialized version after the same source/base/mapping/project-pin guards pass; it does not create another copy or rerun inference. A genuine subsequent edit or new instruction still makes the proposal stale. Pairwise evidence logging alone does not.

The UI action Add to theme is a disclosed command sequence: record eligible evidence, CreateThemeDraft, deterministic validation, ActivateThemeVersion, then PinProjectThemeVersion for the current project using the latest valid receipt guards. It affects future proposals and never regrades accepted versions. If concurrency prevents activation/pinning, retain the evidence and show Pending theme update with a retry using the current context. Optional ranker training runs separately and can produce a later validated version; it does not block ordinary example/rule memory. Archive is not deletion. Duplicate rules is an explicit user action that creates new same-theme evidence IDs and does not create an implicit cross-theme retrieval route.

The receipt has `command_id`, `command_digest`, `status="committed"`, project ID/revisions where applicable, affected entity IDs, committed_at and result blob digest. An exact replay returns the original receipt without incrementing revision. A reused command ID with changed canonical payload returns E_CONFLICT/IDEMPOTENCY_MISMATCH. A retry after an uncertain transport outcome first resolves its original command ID.

## 3. RPC framing and connection lifecycle

Use JSON-RPC 2.0 request/response objects over private subprocess stdin/stdout. The production helper bridges the same bytes; it does not reinterpret domain payloads. Each message is framed as ASCII `Content-Length: N`, CRLF, CRLF, then exactly N bytes of UTF-8 JSON. N counts bytes, not characters. Optional Content-Type may only declare application/json and UTF-8. No other transport header changes semantics.

The maximum header length is 8192 bytes; maximum JSON body is 8 MiB. Reject duplicate Content-Length, negative/nondecimal lengths, oversized messages and invalid encoding. A truncated message on EOF fails the connection. No JSON-RPC batches are supported in this profile. A request ID is a UUIDv7 string; null and numeric IDs are rejected. The parser must handle split headers, split bodies and multiple messages in one read.

stdout carries protocol bytes only. Human logs go to stderr and are bounded/redacted. The native host retains at most 20 MiB of rolling worker diagnostics. Logging an image, secret, full prompt or source pathname is disabled by default.

Connection startup sends worker.hello with protocol version, app build, supported schema versions, operation version and capability limit. The worker replies with worker build, Python runtime, protocol/schema support, adapter capabilities and maximum message bytes. Deadline: 5 seconds. An incompatible major protocol/schema version returns E_VERSION and disables that worker; it does not silently downgrade colour semantics.

Only `worker.progress` and `worker.log` notifications may originate from the worker. Notifications cannot request a command. The reader remains active while work executes so cancel messages are processed. The baseline executes one heavy Python job at a time, with a separate control reader and cooperative cancellation tokens.

## 4. JobScopeV1 and authorized artifacts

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

## 5. Computational method catalogue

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

## 6. Request, result and error examples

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

## 7. Durable job lifecycle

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

## 8. Progress, priorities and backpressure

worker.progress includes job_id, attempt_id, monotonically increasing event_sequence, stage, completed_units, total_units or null, and a human label. Unit counts are nonnegative integer strings. Notifications are limited to 10 Hz per job, coalescing intermediate values. Progress is monotonic within a stage; the UI never invents an overall percentage from elapsed wall time. A multi-stage job may expose fixed stage weights only when those weights are part of its declared plan.

Priority order: visible interactive preview; requested export; selected-clip analysis; explicit tracking; batch analysis; optional training/cache generation. Export and preview share a bounded renderer budget, not unlimited GPU queues. Starting playback may pause low-priority analysis at a frame/chunk boundary. Training never blocks native rendering.

Default concurrency is one heavy Python computation, one active video export, at most two decode streams and a bounded preview queue retaining the newest request per viewport. Limits are configuration values captured in performance reports. Every queue has a finite length; excess speculative requests are coalesced or rejected with a useful busy state.

## 9. Cancellation, timeouts and cleanup

Cooperative cancellation is checked between algorithm iterations, frames and file writes. worker.cancel acknowledges receipt within two seconds under normal operation; this is an acceptance target. If the worker fails to acknowledge, the host can terminate it after a further eight-second grace period. Any other active work is marked interrupted before restart. Killing a process does not publish its partial artifacts.

Per-job staging directories carry leases. Completion publication verifies file hashes and schemas, atomically copies/promotes durable dependencies, commits references, then releases the lease. Failed/cancelled staging is removed after diagnostics are captured. On startup, orphan temporary directories without a live lease or resumable job are eligible for cleanup. Never clean up by deleting arbitrary paths returned by a worker.

## 10. Required protocol tests

Test fragmented UTF-8 bodies, multiple frames per read, invalid lengths, duplicate headers, unknown methods, unknown schema versions, oversized responses, out-of-order responses, duplicate responses, worker stdout contamination, crash mid-message and hung cancellation. Test that every stale/cancelled result leaves the active grade/theme unchanged. Test that native cloud and recorded/local planner results pass the same normalized proposal validator.

The golden wire examples are stored with the fixtures in [19_REFERENCE_FIXTURES.md](19_REFERENCE_FIXTURES.md). Source protocol references are S39 JSON-RPC 2.0, S40 RFC8785, S41 UUIDv7, S42 timestamps and S43 JSON Schema in [20_RESEARCH_AND_SOURCE_REGISTER.md](20_RESEARCH_AND_SOURCE_REGISTER.md). Framing, limits, method names and lifecycle policies are ThemeGrade-specific design decisions.
