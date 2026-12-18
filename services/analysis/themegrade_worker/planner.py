"""Deterministic recorded examples. The adapter never performs inference."""

import time

from .contracts import (
    ENGINE, SCHEMA, canonical_digest, decimal, digest, fields, integer, number, profile,
    rational_time, recipe, require, source_range, text, uid, version,
)
from .reference import FACETS

ADAPTER_ID = "recorded_mock_v1"
RENDER_LIMITS = {
    "max_local_layers_per_recipe": 8,
    "max_appearance_locks_per_recipe": 4,
    "max_control_keyframes_in_recipe_closure": 10000,
    "max_distinct_recipe_dependencies": 128,
    "max_baseline_depth": 16,
}
IDENTITY = {
    "adapter_id": ADAPTER_ID, "model_id": "recorded-fixture-contrast-001", "is_mock": True,
}
LABEL = "Recorded demo — no AI inference"
FIXTURES = {
    "contrast_single": (("Gentler contrast", 0.9),),
    "contrast_pair": (("Gentler contrast", 0.9), ("Stronger contrast", 1.1)),
    "no_change": (),
    "slow_cancel": (("Gentler contrast", 0.9),),
}
CONTEXT_FIELDS = {
    "schema_version", "context_id", "job_id", "project_id", "clip_instance_id", "source_asset_id",
    "project_revision", "source_sha256", "clip_mapping_version_id", "base_grade_version_id",
    "base_recipe_sha256", "theme_id", "theme_version_id", "source_range", "user_feedback_id",
    "instruction_text", "requested_scope", "allowed_targets", "representative_frames",
    "reference_selection_version_id", "selected_references", "approved_examples", "confirmed_rules",
    "unresolved_inferences", "current_recipe", "operation_schema_version", "capabilities", "budget",
}


def _selected_reference(value):
    fields(value, {
        "reference_id", "origin", "source_asset_id", "source_sha256", "media_kind", "interpretation_digest",
        "source_profile_id", "source_time", "sample_index", "frame_index_digest", "image_sha256", "width",
        "height", "analysis_profile_id", "options",
    })
    uid(value["reference_id"])
    uid(value["source_asset_id"])
    require(value["origin"] == "manual_reference", "Reference origin is not permitted.")
    for key in ("source_sha256", "interpretation_digest", "image_sha256"):
        digest(value[key])
    profile(value["source_profile_id"])
    require(value["analysis_profile_id"] == "srgb_display_v1", "Invalid representative frame profile.")
    integer(value["width"], 1, 32768)
    integer(value["height"], 1, 32768)
    require(value["media_kind"] in ("still", "video"), "Invalid reference media kind.")
    if value["media_kind"] == "still":
        require(all(value[key] is None for key in ("source_time", "sample_index", "frame_index_digest")),
                "A still reference cannot name a presentation frame.")
    else:
        rational_time(value["source_time"])
        integer(value["sample_index"], 0, (2**31) - 1)
        digest(value["frame_index_digest"])
    options = fields(value["options"], {"allowed_facets", "strength"})
    facets = options["allowed_facets"]
    require(type(facets) is list and 1 <= len(facets) <= 8
            and all(type(facet) is str and (facet in FACETS or facet in {"skin_treatment", "shadow_colour"})
                    for facet in facets)
            and len(set(facets)) == len(facets), "Selected reference has invalid facets.")
    number(options["strength"], 0, 1)


def _context(value, scope):
    fields(value, CONTEXT_FIELDS)
    version(value["schema_version"])
    require(value["operation_schema_version"] == ENGINE, "Planner operation version is incompatible.", "E_VERSION")
    uid(value["user_feedback_id"])
    uid(value["clip_mapping_version_id"])
    decimal(value["project_revision"])
    digest(value["base_recipe_sha256"])
    text(value["instruction_text"], 16000)
    require(value["requested_scope"] in ("shot", "project", "theme"),
            "Recorded P0/P1 planner cannot target regions.", "E_OUT_OF_SCOPE")
    guards = (
        "context_id", "job_id", "project_id", "clip_instance_id", "source_asset_id",
        "source_sha256", "base_grade_version_id", "theme_id", "theme_version_id", "source_range",
    )
    require(all(scope[key] == value[key] for key in guards),
            "The recorded planner context is outside the frozen job scope.", "E_OUT_OF_SCOPE")
    require(scope["project_revision"] == value["project_revision"],
            "The project changed before the recorded request.", "E_STALE_CONTEXT",
            subcode="PROJECT_REVISION_CHANGED", user_action="recalculate")
    if scope["clip_mapping_version_id"] is not None:
        require(scope["clip_mapping_version_id"] == value["clip_mapping_version_id"],
                "The clip mapping changed before the recorded request.", "E_STALE_CONTEXT")
    if value["source_range"] is not None:
        source_range(value["source_range"])
    base = recipe(value["current_recipe"])
    require(canonical_digest(base) == value["base_recipe_sha256"], "Recorded planner base digest does not match.")
    require(base["source_asset_id"] == value["source_asset_id"] and base["clip_instance_id"] == value["clip_instance_id"],
            "Planner base recipe does not belong to the requested clip.", "E_OUT_OF_SCOPE")
    arrays = {"allowed_targets": 128, "selected_references": 6, "approved_examples": 3, "confirmed_rules": 128,
              "unresolved_inferences": 8, "representative_frames": 8}
    for key, maximum in arrays.items():
        require(type(value[key]) is list and len(value[key]) <= maximum, "Planner context array exceeds its capacity.")
    require(len(value["representative_frames"]) > 0, "Planner requires a representative frame.")
    for frame in value["representative_frames"]:
        fields(frame, {"frame_id", "source_time", "image_sha256", "width", "height", "analysis_profile_id"})
        uid(frame["frame_id"])
        digest(frame["image_sha256"])
        if frame["source_time"] is not None:
            rational_time(frame["source_time"])
        integer(frame["width"], 1, 32768)
        integer(frame["height"], 1, 32768)
        require(frame["analysis_profile_id"] == "srgb_display_v1", "Invalid representative frame profile.")
    if value["reference_selection_version_id"] is None:
        require(not value["selected_references"], "Selected references lack a frozen selection version.")
    else:
        uid(value["reference_selection_version_id"])
    for reference in value["selected_references"]:
        _selected_reference(reference)
    for example in value["approved_examples"]:
        require(type(example) is dict and example.get("theme_id") == scope["theme_id"],
                "Planner example does not belong to the pinned theme.", "E_OUT_OF_SCOPE")
        if "theme_version_id" in example:
            require(example["theme_version_id"] == scope["theme_version_id"],
                    "Planner example does not belong to the pinned theme version.", "E_OUT_OF_SCOPE")
    budget = fields(value["budget"], {"max_candidates", "max_edits", "max_output_tokens", "deadline_ms"})
    integer(budget["max_candidates"], 1, 3)
    integer(budget["max_edits"], 1, 32)
    integer(budget["max_output_tokens"], 1, 4096)
    integer(budget["deadline_ms"], 1, 60_000)
    capabilities = value["capabilities"]
    require(type(capabilities) is dict, "Invalid planner capabilities.")
    limits = fields(capabilities.get("render_limits"), RENDER_LIMITS)
    for key, maximum in RENDER_LIMITS.items():
        integer(limits[key], 0, maximum)
    return value


def propose(payload, scope, _access, check_cancel):
    fields(payload, {"adapter_id", "context", "fixture_id", "proposal_id", "candidate_ids"})
    require(payload["adapter_id"] == ADAPTER_ID,
            "The requested planner adapter is unavailable.", "E_MODEL_UNAVAILABLE")
    context = _context(payload["context"], scope)
    proposal_id = uid(payload["proposal_id"])
    fixture = payload["fixture_id"]
    require(type(fixture) is str and fixture in FIXTURES,
            "The requested recorded fixture is unavailable.", "E_MODEL_UNAVAILABLE")
    variant = FIXTURES[fixture]
    ids = payload["candidate_ids"]
    require(type(ids) is list and len(ids) == len(variant), "Fixture requires exact reserved candidate IDs.")
    for candidate_id in ids:
        uid(candidate_id)
    require(len(set(ids)) == len(ids) and proposal_id not in ids, "Reserved proposal and candidate IDs must be unique.")
    require(len(ids) <= context["budget"]["max_candidates"], "Recorded fixture exceeds the frozen candidate budget.",
            "E_RESOURCE_LIMIT")
    if fixture == "slow_cancel":
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            check_cancel()
            time.sleep(0.01)
    path = "/global_ops/2/params/amount"
    candidates = [
        {
            "candidate_id": candidate_id, "label": label,
            "edits": [{"edit_type": "set_global_parameter", "path": path, "value": contrast, "purpose": "aesthetic"}],
            "rationale": {
                "summary": f"{LABEL}. Fixture preset: {label.lower()}.",
                "evidence_ids": [context["user_feedback_id"]], "edit_paths": [path],
            },
        }
        for (label, contrast), candidate_id in zip(variant, ids)
    ]
    result = {
        "schema_version": SCHEMA, "proposal_id": proposal_id,
        "context_id": scope["context_id"], "expected_project_revision": scope["project_revision"],
        **{key: scope[key] for key in ("base_grade_version_id", "theme_id", "theme_version_id",
                                       "source_asset_id", "clip_instance_id")},
        "status": "proposed" if candidates else "no_change", "candidates": candidates, "needs_input": None,
        "planner_identity": dict(IDENTITY),
    }
    if not candidates:
        result["explanation"] = f"{LABEL}. This fixture makes no edits."
    check_cancel()
    return result
