// Migration 1. The normative DDL comes from specification 09, sections 3–4.
enum PersistenceSchema {
    static let version: Int64 = 5
    static let migration1 = """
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
    CREATE TRIGGER theme_versions_no_update
    BEFORE UPDATE ON theme_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_versions_no_delete
    BEFORE DELETE ON theme_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER source_assets_no_update
    BEFORE UPDATE ON source_assets
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER source_assets_no_delete
    BEFORE DELETE ON source_assets
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER reference_asset_members_no_update
    BEFORE UPDATE ON reference_asset_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER reference_asset_members_no_delete
    BEFORE DELETE ON reference_asset_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER reference_selection_versions_no_update
    BEFORE UPDATE ON reference_selection_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER reference_selection_versions_no_delete
    BEFORE DELETE ON reference_selection_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER reference_selection_members_no_update
    BEFORE UPDATE ON reference_selection_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER reference_selection_members_no_delete
    BEFORE DELETE ON reference_selection_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER clip_mapping_versions_no_update
    BEFORE UPDATE ON clip_mapping_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER clip_mapping_versions_no_delete
    BEFORE DELETE ON clip_mapping_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER shots_no_update
    BEFORE UPDATE ON shots
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER shots_no_delete
    BEFORE DELETE ON shots
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER mask_tracks_no_update
    BEFORE UPDATE ON mask_tracks
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER mask_tracks_no_delete
    BEFORE DELETE ON mask_tracks
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER mask_revisions_no_update
    BEFORE UPDATE ON mask_revisions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER mask_revisions_no_delete
    BEFORE DELETE ON mask_revisions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER grade_versions_no_update
    BEFORE UPDATE ON grade_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER grade_versions_no_delete
    BEFORE DELETE ON grade_versions
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER feedback_events_no_update
    BEFORE UPDATE ON feedback_events
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER feedback_events_no_delete
    BEFORE DELETE ON feedback_events
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER comparisons_no_update
    BEFORE UPDATE ON comparisons
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER comparisons_no_delete
    BEFORE DELETE ON comparisons
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER feedback_revocations_no_update
    BEFORE UPDATE ON feedback_revocations
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER feedback_revocations_no_delete
    BEFORE DELETE ON feedback_revocations
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER approved_examples_no_update
    BEFORE UPDATE ON approved_examples
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER approved_examples_no_delete
    BEFORE DELETE ON approved_examples
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_example_members_no_update
    BEFORE UPDATE ON theme_example_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_example_members_no_delete
    BEFORE DELETE ON theme_example_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_feedback_members_no_update
    BEFORE UPDATE ON theme_feedback_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_feedback_members_no_delete
    BEFORE DELETE ON theme_feedback_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_rules_no_update
    BEFORE UPDATE ON theme_rules
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_rules_no_delete
    BEFORE DELETE ON theme_rules
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_rule_members_no_update
    BEFORE UPDATE ON theme_rule_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER theme_rule_members_no_delete
    BEFORE DELETE ON theme_rule_members
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER preference_models_no_update
    BEFORE UPDATE ON preference_models
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER preference_models_no_delete
    BEFORE DELETE ON preference_models
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER planner_contexts_no_update
    BEFORE UPDATE ON planner_contexts
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER planner_contexts_no_delete
    BEFORE DELETE ON planner_contexts
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER grade_proposals_no_update
    BEFORE UPDATE ON grade_proposals
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER grade_proposals_no_delete
    BEFORE DELETE ON grade_proposals
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER proposal_candidates_no_update
    BEFORE UPDATE ON proposal_candidates
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER proposal_candidates_no_delete
    BEFORE DELETE ON proposal_candidates
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER job_events_no_update
    BEFORE UPDATE ON job_events
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER job_events_no_delete
    BEFORE DELETE ON job_events
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER command_results_no_update
    BEFORE UPDATE ON command_results
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER command_results_no_delete
    BEFORE DELETE ON command_results
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER project_events_no_update
    BEFORE UPDATE ON project_events
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER project_events_no_delete
    BEFORE DELETE ON project_events
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER workflow_macro_steps_no_update
    BEFORE UPDATE ON workflow_macro_steps
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER workflow_macro_steps_no_delete
    BEFORE DELETE ON workflow_macro_steps
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER blob_edges_no_update
    BEFORE UPDATE ON blob_edges
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    CREATE TRIGGER blob_edges_no_delete
    BEFORE DELETE ON blob_edges
    BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
    """

    // Development schema 1 installed these journals on open. Preserve any existing entries.
    static let migration2 = """
    CREATE TABLE IF NOT EXISTS native_export_reservations(
        destination_token TEXT PRIMARY KEY,
        job_id TEXT NOT NULL UNIQUE REFERENCES jobs(id),
        bookmark BLOB NOT NULL,
        filename TEXT NOT NULL,
        parent_device INTEGER NOT NULL,
        parent_inode TEXT NOT NULL
    ) STRICT;
    CREATE TABLE IF NOT EXISTS native_export_stages(
        attempt_id TEXT PRIMARY KEY REFERENCES job_attempts(id),
        stage_device INTEGER NOT NULL,
        stage_inode TEXT NOT NULL,
        output_device INTEGER,
        output_inode TEXT,
        output_sha256 TEXT,
        receipt BLOB
    ) STRICT;
    CREATE TABLE IF NOT EXISTS fcpxml_return_publications(
        job_id TEXT PRIMARY KEY REFERENCES jobs(id),
        attempt_id TEXT NOT NULL UNIQUE REFERENCES job_attempts(id),
        parent_bookmark BLOB NOT NULL,
        output_name TEXT NOT NULL,
        stage_name TEXT NOT NULL,
        stage_device INTEGER NOT NULL,
        stage_inode TEXT NOT NULL,
        manifest_sha256 TEXT REFERENCES blob_records(sha256)
    ) STRICT;
    PRAGMA user_version=2;
    """

    static let migration3 = """
    CREATE TABLE managed_copy_retirements(
        command_id TEXT PRIMARY KEY,
        project_id TEXT NOT NULL REFERENCES projects(id),
        source_asset_id TEXT NOT NULL REFERENCES source_assets(id),
        sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
        byte_length INTEGER NOT NULL CHECK(byte_length>=0),
        external_location_id TEXT NOT NULL REFERENCES source_locations(id),
        device INTEGER NOT NULL,
        inode INTEGER NOT NULL,
        birth_seconds INTEGER NOT NULL,
        birth_nanoseconds INTEGER NOT NULL,
        state TEXT NOT NULL CHECK(state IN ('pending','retired','cancelled','reactivated')),
        failure TEXT,
        CHECK((state='cancelled')=(failure IS NOT NULL))
    ) STRICT;
    CREATE UNIQUE INDEX managed_copy_active_retirement ON managed_copy_retirements(sha256)
      WHERE state IN ('pending','retired');
    CREATE TABLE independently_retained_blobs(
        sha256 TEXT PRIMARY KEY REFERENCES blob_records(sha256),
        retained_by TEXT NOT NULL DEFAULT 'artifact' CHECK(retained_by IN ('artifact','legacy_source'))
    ) STRICT;
    CREATE TABLE managed_copy_retirement_origin(
        id INTEGER PRIMARY KEY CHECK(id=1),
        origin TEXT NOT NULL CHECK(origin IN ('fresh','migrated'))
    ) STRICT;
    CREATE VIEW available_blob_records AS
      SELECT b.* FROM blob_records b WHERE NOT EXISTS (
        SELECT 1 FROM managed_copy_retirements r WHERE r.sha256=b.sha256 AND r.state='retired'
      );
    PRAGMA user_version=3;
    """

    /// Named styles learned from a before-and-after picture or saved from a grade (N17). They belong to the
    /// library, not to a project. A removed style keeps its row and its table, because grades may still use it.
    static let migration4 = """
    CREATE TABLE styles(
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 80),
      lut_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
      thumbnail_sha256 TEXT NOT NULL REFERENCES blob_records(sha256),
      details TEXT NOT NULL CHECK(json_valid(details)),
      created_at TEXT NOT NULL,
      removed_at TEXT
    ) STRICT;
    PRAGMA user_version=4;
    """

    /// Recently Deleted (N23). Removing something adds a row to `removals`. Emptying deletes the rows behind it for good,
    /// which the delete guards allow only while `purge_permit` has its row, inside one transaction. Files that nothing
    /// uses any more wait in `blob_sweeps` until they are gone from the disk, so a crash can't lose track of them.
    static var migration5: String {
        let guards = guardedTables.map { table in
            """
            DROP TRIGGER \(table)_no_delete;
            CREATE TRIGGER \(table)_no_delete
            BEFORE DELETE ON \(table) WHEN NOT EXISTS (SELECT 1 FROM purge_permit)
            BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
            """
        } + ["grade_versions", "planner_contexts"].map { table in
            """
            DROP TRIGGER \(table)_no_update;
            CREATE TRIGGER \(table)_no_update
            BEFORE UPDATE ON \(table) WHEN NOT EXISTS (SELECT 1 FROM purge_permit)
            BEGIN SELECT RAISE(ABORT,'IMMUTABLE_ENTITY'); END;
            """
        }
        return """
        CREATE TABLE removals(
          kind TEXT NOT NULL CHECK(kind IN ('project','clip','version','style','theme','lesson')),
          item_id TEXT NOT NULL,
          removed_at TEXT NOT NULL,
          emptied_at TEXT,
          PRIMARY KEY(kind,item_id)
        ) STRICT;
        CREATE TABLE purge_permit(id INTEGER PRIMARY KEY CHECK(id=1)) STRICT;
        CREATE TABLE blob_sweeps(sha256 TEXT PRIMARY KEY, byte_length INTEGER NOT NULL) STRICT;
        CREATE TABLE converted_originals(
          source_asset_id TEXT PRIMARY KEY REFERENCES source_assets(id),
          original_sha256 TEXT NOT NULL CHECK(length(original_sha256)=64),
          byte_length INTEGER NOT NULL CHECK(byte_length>0),
          pixels_sha256 TEXT NOT NULL CHECK(length(pixels_sha256)=64),
          file_extension TEXT NOT NULL,
          bookmark BLOB NOT NULL
        ) STRICT;
        INSERT INTO removals(kind,item_id,removed_at)
          SELECT 'project',id,strftime('%Y-%m-%dT%H:%M:%fZ','now') FROM projects WHERE deleted_at IS NOT NULL AND deleted_at<>created_at
          UNION ALL SELECT 'style',id,strftime('%Y-%m-%dT%H:%M:%fZ','now') FROM styles WHERE removed_at IS NOT NULL
          UNION ALL SELECT 'lesson',target_event_id,strftime('%Y-%m-%dT%H:%M:%fZ','now') FROM feedback_revocations;
        \(guards.joined(separator: "\n"))
        DROP TRIGGER job_attempts_terminal_no_delete;
        CREATE TRIGGER job_attempts_terminal_no_delete
        BEFORE DELETE ON job_attempts
        WHEN OLD.state IN ('succeeded','failed','cancelled','interrupted','stale') AND NOT EXISTS (SELECT 1 FROM purge_permit)
        BEGIN SELECT RAISE(ABORT,'IMMUTABLE_TERMINAL_ATTEMPT'); END;
        CREATE INDEX events_by_project ON project_events(project_id,project_revision);
        CREATE INDEX edges_by_child ON blob_edges(child_sha256);
        PRAGMA user_version=5;
        """
    }

    private static let guardedTables = [
        "theme_versions", "source_assets", "reference_asset_members", "reference_selection_versions",
        "reference_selection_members", "clip_mapping_versions", "shots", "mask_tracks", "mask_revisions",
        "grade_versions", "feedback_events", "comparisons", "feedback_revocations", "approved_examples",
        "theme_example_members", "theme_feedback_members", "theme_rules", "theme_rule_members",
        "preference_models", "planner_contexts", "grade_proposals", "proposal_candidates", "job_events",
        "command_results", "project_events", "workflow_macro_steps", "blob_edges"
    ]
}
