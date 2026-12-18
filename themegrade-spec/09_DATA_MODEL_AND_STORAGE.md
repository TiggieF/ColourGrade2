# ThemeGrade — Data Model, Storage and Reproducibility

Version: 1.0.0-spec. This document owns durable entities, identifiers, SQLite constraints, artifact storage, migrations and portable bundles. It is a specification; no database, media library or working product is supplied by this file.

## 1. Canonical representation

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

## 2. Entity responsibilities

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

### FeedbackEventV1 wire object

The full wire object has exactly schema_version, id, kind, actor, explicit, scope, project_id, theme_id, theme_version_id, clip_instance_id, shot_id, region_id, grade_version_id, source_range, payload and created_at. All keys are present. project_id is nullable only for theme-scoped management; clip/shot/region/grade IDs and source_range may be null when the event does not target them. Theme ID/version are always present. source_range is converted exactly into indexed ticks/timescale on insertion; payload is canonicalized and stored by digest. payload itself has schema_version and kind, which must match the envelope kind. Its additional fields are defined in 07 for pairwise judgments and by the following rules: user_utterance has text and context_id (nullable before context construction); candidate_selected/rejected have candidate_id, grade_version_id and reason_text (nullable); grade_approved has grade_version_id and label (nullable); theme_rule_confirmed has rule_id and rule; feedback_revoked has target_feedback_id and reason_text. Unknown fields are rejected. A theme-scoped grade_approved still includes project/clip/grade evidence; a theme-only confirmed rule may omit those targets with nulls.

### ReferenceSelectionVersionV1 and command semantics

The immutable manifest has exactly schema_version, id, project_id, parent_id, selected_references and created_at. parent_id is nullable; selected_references is an ordered array of zero to three SelectedReferenceV1 objects from 08. IDs are UUIDv7; references are ordered by explicit user selection, never similarity across themes. The table members must match the manifest's reference_id/source_asset_id pairs exactly. Each asset must already belong to that project's reference_asset_members. A video frame binds exact sample_index/PTS/FrameIndex; a still uses null for those temporal fields. All previews have verified bytes/profile provenance.

ImportReferenceAsset stages/probes the selected media under 10, inserts or exactly reuses its SourceAsset and SourceLocation, and appends project membership. It creates no clip or grade and does not change active intent by itself. SetReferenceSelection requires command_id, project_id and expected_project_revision, validates all members/options, creates the manifest/version/members atomically, moves active_reference_selection_version_id and increments semantic revision once. Clearing the selection creates an empty version; the initial null pointer is also an empty selection. Repeating a command returns its original receipt. Historical selection versions are retained; changing a preview or facet value requires a new version. No reference import/selection command creates approval or preference evidence.

The context builder copies the exact active selection ID and descriptors. A foreign project's membership cannot authorize the asset; explicit ImportReferenceAsset into this project is required. A context retains its old selection even after the active pointer changes, so late proposals fail E_STALE_CONTEXT. Native provider disclosure lists the selected derivatives; transient staging paths do not enter the canonical selection.

### Recipe admission limits

The semantic validator enforces 12's baseline before candidate materialization, export enqueue and dependency compilation: at most 8 local layers and 4 appearance locks per RecipeV1, at most 10,000 global-plus-local keyframes over the full reachable recipe closure, at most 128 distinct RecipeV1 digests including the root, and baseline depth at most 16. Count shared recipe digests once. Mask/LUT blobs have independent artifact/byte budgets and do not consume recipe-node slots. Verify cycle freedom before counting; reject E_RESOURCE_LIMIT for a bound violation, with no partial publication. A cache hit does not bypass these checks, and integrity recovery must apply the profile under which a retained version was admitted rather than silently dropping dependencies.

## 3. SQLite schema version 1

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

## 4. Immutable rows and query discipline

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

Generate the same two triggers using each literal table name listed above. This is a deterministic migration step, not a runtime string assembled from user input. Ordinary commands never disable these triggers. Removing marks a row in `removals` (schema 5), which hides the project, photo or video, version, style, theme or withdrawn example, and Restore deletes the mark. Deleting for good happens only in a purge: inside one exclusive transaction it writes the `purge_permit` row that the delete triggers accept, deletes the chosen rows and everything they own (only an explicit list of owning links passes deletion on; any other link protects what it points to), checks every foreign key, and lists the stored files that no remaining row or kept JSON reaches in `blob_sweeps`. The files are removed after the commit, and the next opening finishes a sweep that a crash interrupted. A purge refuses while a job is queued or running, and files written in the last day are kept, so work in progress is never lost. Original media outside the library is never deleted.

Phone photos (HEIC, ProRAW and other files macOS converts) keep their original by bookmark, like JPEGs. The import manifest's `camera_development` record holds the original's digest and the SHA-256 of the converted 16-bit pixels; reading checks the original's bytes and reports when a newer macOS converts it differently. A 16-bit copy kept by ThemeGrade 0.2 may be replaced by its original only when converting that original gives the identical PNG; `converted_originals` records the replacement so that a bundle can make the copy again.

**Backup and restore.** A backup is a folder with a standalone database, the stored files (cloned on the same disk) and a manifest of their digests. Restoring checks the manifest and every file, copies the backup beside the library, and swaps it in before the library is next opened; the replaced library is moved aside, not deleted. The app keeps the last three weekly backups beside the library.

Query examples MUST join theme-version membership before ordering by distance. Loading all examples into Python then applying a theme predicate is prohibited. The worker receives only the approved example IDs/blobs in the frozen request.

## 5. Atomic artifact installation and commands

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

## 6. Recovery, integrity and garbage collection

At startup, run quick_check and foreign_key_check before enabling writes. Recover interrupted jobs according to 13; an inference result is not automatically applied after restart. Resume exports only if their context and partial-output contract remain valid.

The integrity verifier walks all current and historical retained recipe/theme manifests, checks registered blob edges, parses every recipe, validates ancestor DAGs and verifies the full hash of required blobs before use. A corrupt/missing object produces E_IO/ARTIFACT_CORRUPT or ARTIFACT_MISSING. Do not substitute the newest mask, profile or engine.

Garbage collection is mark-and-sweep. Roots include managed original media hashes, all retained immutable version manifests, all ReferenceSelectionVersion manifests and imported ReferenceAssetMember media identities, approved-example derivatives, feedback payloads, command results, active/recoverable job inputs and explicit bundle snapshots. Reference assets do not require a ClipInstance to remain retained. Every selection manifest has blob_edges to its preview, interpretation and FrameIndex artifacts; external original locators remain verified through SourceLocation. Follow blob_edges recursively. Preview-cache entries that have no durable root are evictable. Orphan staged/installed blobs younger than 24 hours are retained to avoid racing a writer. Garbage collection takes the serialized writer maintenance lock and never runs while a blob installation transaction is active.

Copying only the database file while WAL is active is not a valid backup. Use SQLite's online backup API from a consistent read snapshot, then copy the closure of its referenced blobs. Verify the snapshot and manifest before calling the backup complete.

## 7. Migration policy

Each migration has a monotonically increasing integer, source/target schema versions, migration script digest, required application version and verification queries. Migration 1 is the DDL above plus immutable triggers. Migrations run exclusively after a verified backup, inside a transaction when SQLite permits; an incompatible file transformation is staged first and committed only after all references are ready.

Unknown higher user_version opens read-only with an explanatory error, not an attempted downgrade. Unknown schema_version in a recipe prevents rendering that recipe until its compatible engine is available. Adding optional UI metadata may not alter recipe hashes. Changing parameter semantics, time mapping or profile mathematics requires the ADR/migration/replay procedure in 02.

Migration tests restore a prior database fixture, apply the migration, verify all hashes and old renders, interrupt at staging/commit boundaries, and verify recovery. The shipping app must retain required tg-color-1 rendering semantics or explicitly produce a reviewed new GradeVersion.

## 8. Portable project bundles

A ThemeGrade bundle is a directory or ZIP package with extension .themegrade. Its required entries are manifest.json, entities.json, objects/sha256/... and checksums.json. Do not export the live SQLite file. entities.json is a schema-validated collection of portable entity records without Keychain references, bookmarks, absolute paths or transient jobs. It includes reference asset memberships, retained selection versions/members and the active selection pointer, even if those assets have no ClipInstance; apply the same linked/include_sources policy to reference originals.

manifest.json contains bundle_id, schema_version, created_at, project_id, pinned theme/version, selected clip IDs, required engine versions, media_policy and sorted object digests. media_policy is linked or include_sources. For linked bundles, list missing external originals by asset ID, content digest, byte length and a user-visible base filename; importing asks for a locator matching the hash. For include_sources, include authorized original bytes with their hashes. The export UI states size and which media is included.

ZIP entry paths must be normalized relative POSIX paths, with no absolute prefixes, dot-dot segments, backslashes, duplicate entries, symlinks or case-colliding names. Limit declared uncompressed bytes to the user's explicit export/import limit, default 50 GiB, and reject implausible compression ratios over 1000:1. Import stages and validates all objects before creating a new local project transaction.

Existing immutable IDs are reused only when their full canonical records match. An ID collision with different bytes returns E_CONFLICT/BUNDLE_ID_COLLISION; do not silently overwrite or remap opaque references. A separate “Import as copy” command may deterministically generate a complete new ID map and rewrite every internal reference, then validate/hashes everything as a new project.

Bundle creation pins a read snapshot. Editing the project during export does not change the bundle's version. A bundle is considered available only after its complete manifest closure verifies and the final temporary path is atomically renamed.

## 9. ExportSnapshotV1 serialization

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
        "review_hevc_709",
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

## 10. Machine-readable artifacts to extract

The implementation must produce common-v1.schema.json, feedback-event-v1.schema.json, theme-version-v1.schema.json, approved-example-v1.schema.json, grade-version-v1.schema.json, artifact-ref-v1.schema.json, reference-selection-v1.schema.json, export-snapshot-v1.schema.json and bundle-manifest-v1.schema.json. Use the exact field/type tables here and semantic constraints in their owning documents. All foreign IDs have the common UUID regex; all digests have ^[0-9a-f]{64}$; all timestamps have a strict parser in addition to format.

09's SQL block must be extracted verbatim as migrations/0001.sql, followed by generated immutable triggers. 19 defines fixture generation and relational checks. A schema extractor must distinguish normative JSON schema/example blocks from illustrative transport text; never treat prose or an absent media file as executable data.

References: SQLite WAL and release guidance [S38, https://www.sqlite.org/wal.html]; canonical JSON [S40, https://www.rfc-editor.org/rfc/rfc8785]; UUIDv7 [S41, https://www.rfc-editor.org/rfc/rfc9562]; timestamps [S42, https://www.rfc-editor.org/rfc/rfc3339]; JSON Schema [S43, https://json-schema.org/draft/2020-12].
