# ThemeGrade — Agent, Planner and Model Contracts

Version: 1.0.0-spec. Normative contracts for P0–P4; research adapters are explicitly gated. The model proposes a bounded edit. The native coordinator owns authorization, version creation, rendering jobs and all database writes.

## 1. Responsibilities and trust boundaries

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

## 2. PlanningContextV1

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

### SelectedReferenceV1 and facet options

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

### Render capability limits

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

## 3. Conversation memory assembly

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

## 4. Bounded edit algebra

A GradeProposal contains candidates, each expressed as edits against the exact base recipe. These are native application operations, not executable code. They apply in listed order to an in-memory copy and are validated as a complete recipe before preview.

### P0/P1 supported edits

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

### P3 supported edits

set_local_parameter includes layer_id and one of the same relative parameter paths under that existing layer's ops. set_local_opacity includes layer_id and a value in [0,1]. add_local_layer includes a coordinator-reserved layer_id, an existing authorized mask_track_id and immutable mask_revision_digest, a bounded source_range, opacity and complete OpsV1. The local array order is explicit and immutable within the proposal.

request_appearance_lock includes an authorized mask revision, source_range and baseline_grade_version_id. The coordinator resolves its baseline recipe digest and verifies the ancestor and profile constraints in 06. An LLM cannot remove, weaken or retarget an existing appearance lock. Unlock is an explicit native user action, outside the planner's tool set.

A request such as “brighten the person” with no unambiguous allowed region returns needs_input with reason TARGET_AMBIGUOUS and candidate target labels. It must not invent a mask track or claim that its rectangle is a finished temporal mask.

## 5. GradeProposalV1 envelope and example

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

## 6. JSON Schema extraction contract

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

## 7. Candidate materialization, application and stale results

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

## 8. Real optional cloud adapter: Anthropic Messages

The concrete first remote adapter is anthropic_messages_v1. It is a design target, not a claim that a key or model is currently configured. Official Messages and Vision documentation describe text/image messages and client-tool input schemas. References: https://platform.claude.com/docs/en/api/messages/create and https://platform.claude.com/docs/en/build-with-claude/vision, checked 2026-11-25.

Transport is HTTPS POST https://api.anthropic.com/v1/messages through native URLSession. Required headers are content-type: application/json, x-api-key from Keychain, and anthropic-version pinned in the model registry. The proposed initial API version is 2026-10-21, as shown by the current API reference; the release capability test MUST confirm it with the configured account before enabling the adapter. No beta features are required.

The request uses the configured model string, max_tokens=4096, a system instruction, user text/image content blocks, one client tool named propose_grade and tool_choice auto. Current Claude models reject a forced tool choice, so the system instruction requires the call. The tool's input_schema is the generated GradeProposalV1 schema narrowed to the request's reserved IDs and available edits. parallel tool use is disabled. No browser, code execution, external URL retrieval or arbitrary tool definitions are supplied.

Preview images are encoded as PNG or JPEG image blocks with source.type=base64, an explicit media_type and native-generated base64 data. This encoding is confined to the external HTTPS request. Internal JSON-RPC continues to use authorized content-addressed file references. Do not expose file paths or security-scoped bookmarks to the provider. The shared request cap is fourteen images, each long edge at most 1024 pixels: at most eight current-source frames, at most three selected reference images, and at most three retrieved source/result pairs. A pair consumes two image slots. Keep current-source frames and selected reference images; admit optional retrieved pairs in retrieval order only while two slots remain, and omit a whole pair rather than separating its original/result. The context records the exact included and omitted IDs. The provider disclosure includes selected reference derivatives as well as source frames. If mandatory images or text exceed the configured capability, return E_RESOURCE_LIMIT instead of silently discarding an explicit reference. This application limit is stricter than the provider's advertised limit.

Parse exactly one tool_use block named propose_grade and validate its input independently. Thinking blocks beside it are ignored. A text-only reply, multiple tool calls, truncation, refusal or unknown tool name cannot become a grade. The adapter may retry once with the validation error and the same frozen context, under the remaining budget. It must not silently fall back to an unrelated model. A text-only reply gets one retry of the same request.

## 9. Registry, credentials and failure modes

A ModelRegistryEntry contains adapter_id, adapter_version, provider, configured_model_id, last_resolved_model_id, api_version, capabilities, maximum image dimensions, validated_at, transport allowlist, request timeout and whether the provider ID is immutable or mutable. Model IDs are not hardcoded into render recipes. If the provider offers no immutable model version, record that limitation; replay still uses the saved grade and never reruns the model.

A capability check sends a small synthetic image and asks for a schema-conforming no_change response. It verifies credentials, vision input and tool-output parsing. A successful check does not demonstrate colour-grading quality. Real grading quality is tested separately on the authorized evaluation corpus.

Secrets use the macOS Keychain service namespace ThemeGrade.Provider and are never written to SQLite, crash reports, bundles, recorded fixtures or subprocess arguments. Context manifests record which media derivatives were included. Raw original video is not uploaded by this adapter.

For HTTP 429, respect Retry-After up to the remaining deadline and retry at most once. For timeouts or 5xx, use one jittered retry with a new provider request correlation ID but the same frozen context. Cancellation cancels URLSession and marks any late reply unusable. Authentication errors return E_PROVIDER_UNAVAILABLE/AUTHENTICATION; unavailable configured models return E_MODEL_UNAVAILABLE; exhausted rate limits return E_RATE_LIMIT. Every failure leaves the previous grade intact.

## 10. P0–P4 completion gates

P0 includes the complete schemas, bounds validator, RecordedPlanner fixtures, idempotency and stale-context checks. P1 produces manual/reference candidates with no credentials. P2 enables the real adapter only after transport and content gates pass; the interface must visibly distinguish a recorded demonstration from a real call. P3 adds authorized existing masks and hard-lock enforcement. P4 verifies operation-equivalent results after host exchange where supported.

Research models such as AceTone, RefRetouch or a custom preference-conditioned model require separate registry entries, license/dependency review, known input/output profiles, frozen checkpoints, measured runtime and held-out evaluation. Their names in the research report are not launch dependencies. JarvisArt [S14, https://arxiv.org/abs/2506.17612] motivates executable editing operations, but this contract does not depend on Lightroom or claim to reproduce that model's training.
