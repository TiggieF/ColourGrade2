"""Generate native wire schemas; keep numerical and state semantics in native validators."""
from copy import deepcopy
from pathlib import Path
import argparse
import json
import re

from jsonschema import Draft202012Validator, FormatChecker


root = Path(__file__).resolve().parent.parent
schema = "https://json-schema.org/draft/2020-12/schema"
definitions = {}
entity_id = {"type": "string", "pattern": r"^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"}
digest = {"type": "string", "pattern": "^[a-f0-9]{64}$"}
decimal = {"type": "string", "pattern": "^(0|-?[1-9][0-9]*)$"}
revision = {"type": "string", "pattern": "^(0|[1-9][0-9]*)$"}
version = {"const": "1.0.0"}
profile = {"enum": ["srgb_display_v1", "rec709_bt1886_zero_black_v1"]}


def obj(**properties):
    return {"type": "object", "additionalProperties": False, "required": list(properties), "properties": properties}


def nullable(value):
    return {"anyOf": [value, {"type": "null"}]}


def integer(low, high):
    return {"type": "integer", "minimum": low, "maximum": high}


def num(low, high):
    return {"type": "number", "minimum": low, "maximum": high}


def text(high):
    return {"type": "string", "minLength": 1, "maxLength": high}


def seq(value, maximum, minimum=0):
    return {"type": "array", "minItems": minimum, "maxItems": maximum, "items": value}


def ref(name):
    return {"$ref": "#/$defs/" + name}


def operation(name, **params):
    return obj(op_id={"const": name}, params=obj(**params))


definitions["Time"] = obj(ticks=decimal, timescale=integer(1, 2147483647))
definitions["TimeRange"] = obj(start=ref("Time"), end=ref("Time"))
definitions["LutRef"] = obj(sha256=digest, size={"enum": [17, 33, 65]}, strength=num(0, 1),
                             input_domain={"const": "srgb_encoded_v1"})
definitions["Ops"] = {
    "type": "array", "minItems": 6, "maxItems": 6, "items": False,
    "prefixItems": [
        operation("exposure", ev=num(-4, 4)),
        operation("balance", warmth=num(-1, 1), tint=num(-1, 1)),
        operation("contrast", amount=num(0.5, 1.5)),
        operation("curve", y=seq(num(0, 1), 5, 5)),
        operation("split_tone", shadow_rgb=seq(num(-0.1, 0.1), 3, 3), highlight_rgb=seq(num(-0.1, 0.1), 3, 3)),
        operation("saturation", amount=num(0, 2)),
    ]
}
definitions["GradeAnchor"] = obj(source_time=ref("Time"), ops=ref("Ops"), interpolation={"enum": ["hold", "linear"]})
definitions["LocalLayer"] = obj(
    layer_id=entity_id, mask_track_id=entity_id, mask_revision_digest=digest, source_range=ref("TimeRange"),
    opacity=num(0, 1), ops=ref("Ops"), keyframes=seq(ref("GradeAnchor"), 10000),
)
# Optional extension. Omitting placement retains the original post-grade semantics.
definitions["LocalLayer"]["properties"]["placement"] = {"const": "before_grade"}
definitions["AppearanceLock"] = obj(
    lock_id=entity_id, mask_track_id=entity_id, mask_revision_digest=digest, source_range=ref("TimeRange"),
    baseline_grade_version_id=entity_id, baseline_recipe_digest=digest, enforcement={"const": "restore_baseline"},
)
definitions["Recipe"] = obj(
    schema_version=version, engine_version={"const": "tg-color-1"}, source_asset_id=entity_id, clip_instance_id=entity_id,
    input_profile_id=profile, output_profile_id=profile, working_space_id={"const": "linear_rec709_d65"},
    global_ops=ref("Ops"), global_keyframes=seq(ref("GradeAnchor"), 10000), global_lut=nullable(ref("LutRef")),
    local_layers=seq(ref("LocalLayer"), 8), appearance_locks=seq(ref("AppearanceLock"), 4),
)
# Optional extension. A recipe without it keeps its original document and digest.
definitions["Recipe"]["properties"]["detail"] = obj(
    sharpness=num(0, 1), texture=num(0, 1), blur=num(0, 3), edge=integer(1, 100000), grain=num(0, 1),
    noise=seq(num(0, 1), 8, 8),
)
definitions["Recipe"]["properties"]["finish"] = obj(
    noise=num(0, 1), glow=num(0, 1), soft=num(0, 1), grain=num(0, 1), grain_size=num(0, 1),
)
definitions["Recipe"]["properties"]["frame"] = obj(
    aspect_width=integer(0, 100), aspect_height=integer(0, 100), angle=num(-45, 45), centre_x=num(0, 1), centre_y=num(0, 1),
    scale=num(0.1, 1),
)
definitions["Artifact"] = obj(
    sha256=digest, relative_path=text(4096), byte_length=revision, media_type=text(128),
    role={"enum": ["source", "preview", "reference", "mask", "descriptor", "manifest", "proposal", "metrics", "model"]},
)
definitions["FrameIndex"] = obj(schema_version=version, samples=seq(
    obj(sample_index=integer(0, 108000), pts=ref("Time"), duration=ref("Time"),
        decode_sample_reference=integer(0, 108000), is_sync_sample={"type": "boolean"}), 108000, 1))
definitions["JobScope"] = obj(
    job_id=entity_id, attempt_id=entity_id, context_id=entity_id, project_id=nullable(entity_id),
    project_revision=nullable(revision), source_asset_id=nullable(entity_id), source_sha256=nullable(digest),
    clip_instance_id=nullable(entity_id), clip_mapping_version_id=nullable(entity_id),
    base_grade_version_id=nullable(entity_id), theme_id=nullable(entity_id), theme_version_id=nullable(entity_id),
    source_range=nullable(ref("TimeRange")),
)
planner_doc = (root / "docs/spec/08_AGENT_AND_MODEL_CONTRACTS.md").read_text()
blocks = [json.loads(block) for block in re.findall(r"~~~json\n(.*?)\n~~~", planner_doc, re.S)]
parameters = next(block for block in blocks if isinstance(block, dict) and block.get("title") == "SetParameterV1")
definitions["SetParameter"] = {key: value for key, value in parameters.items() if key != "$schema"}
local_value = {"oneOf": [
    {"type": "number"}, seq({"type": "number"}, 5, 3),
]}
definitions["SetLocalParameter"] = obj(edit_type={"const": "set_local_parameter"}, layer_id=entity_id,
    path={"enum": [path.replace("/global_ops/", "/ops/", 1) for path in parameters["properties"]["path"]["enum"]]},
    value=local_value)
definitions["SetLocalOpacity"] = obj(edit_type={"const": "set_local_opacity"}, layer_id=entity_id, value=num(0, 1))
definitions["AddLocalLayer"] = obj(edit_type={"const": "add_local_layer"}, layer_id=entity_id, mask_track_id=entity_id,
    mask_revision_digest=digest, source_range=ref("TimeRange"), opacity=num(0, 1), ops=ref("Ops"))
definitions["RequestAppearanceLock"] = obj(edit_type={"const": "request_appearance_lock"}, mask_track_id=entity_id,
    mask_revision_digest=digest, source_range=ref("TimeRange"), baseline_grade_version_id=entity_id)
definitions["RegionTarget"] = obj(region_id=entity_id, label=text(120), mask_track_id=entity_id, mask_revision_digest=digest,
    source_range=ref("TimeRange"), editable_layer_ids={**seq(entity_id, 8), "uniqueItems": True},
    new_layer_id=nullable(entity_id), baseline_grade_version_id=nullable(entity_id))
definitions["Edit"] = {"oneOf": [
    ref("SetParameter"), obj(edit_type={"const": "set_global_lut"}, lut=nullable(ref("LutRef"))),
    obj(edit_type={"const": "select_reference"}, approved_example_id=entity_id),
    ref("SetLocalParameter"), ref("SetLocalOpacity"), ref("AddLocalLayer"), ref("RequestAppearanceLock"),
]}
candidate = obj(candidate_id=entity_id, label=text(80), edits=seq(ref("Edit"), 32, 1),
    rationale=obj(summary=text(2000), evidence_ids=seq(entity_id, 16), edit_paths=seq(text(256), 32)))
definitions["GradeProposal"] = obj(schema_version=version, proposal_id=entity_id, context_id=entity_id,
    expected_project_revision=revision, base_grade_version_id=entity_id, theme_id=entity_id,
    theme_version_id=entity_id, source_asset_id=entity_id, clip_instance_id=entity_id,
    status={"enum": ["proposed", "no_change", "needs_input"]}, candidates=seq(candidate, 3),
    needs_input=nullable(obj(reason_code=text(128), question=text(2000), option_ids=seq(entity_id, 4, 2))),
    planner_identity=obj(adapter_id=text(128), model_id=text(128), is_mock={"type": "boolean"}))
definitions["GradeProposal"]["properties"]["explanation"] = text(2000)
definitions["GradeProposal"]["allOf"] = [
    {"if": {"properties": {"status": {"const": "proposed"}}},
     "then": {"properties": {"candidates": {"minItems": 1}, "needs_input": {"type": "null"}}}},
    {"if": {"properties": {"status": {"const": "no_change"}}},
     "then": {"required": ["explanation"], "properties": {"candidates": {"maxItems": 0}, "needs_input": {"type": "null"}}}},
    {"if": {"properties": {"status": {"const": "needs_input"}}},
     "then": {"properties": {"candidates": {"maxItems": 0}, "needs_input": {"type": "object"}}}},
]
options = obj(allowed_facets={**seq({"enum": ["palette", "exposure", "contrast", "shadow_depth", "highlight_softness",
                                            "saturation", "skin_treatment", "shadow_colour"]}, 8, 1), "uniqueItems": True}, strength=num(0, 1))
selected = obj(reference_id=entity_id, origin={"const": "manual_reference"}, source_asset_id=entity_id, source_sha256=digest,
    media_kind={"enum": ["still", "video"]}, interpretation_digest=digest, source_profile_id=profile,
    source_time=nullable(ref("Time")), sample_index=nullable(integer(0, 108000)), frame_index_digest=nullable(digest),
    image_sha256=digest, width=integer(1, 32768), height=integer(1, 32768),
    analysis_profile_id={"const": "srgb_display_v1"}, options=options)
representative = obj(frame_id=entity_id, source_time=nullable(ref("Time")), image_sha256=digest,
                     width=integer(1, 32768), height=integer(1, 32768), analysis_profile_id={"const": "srgb_display_v1"})
definitions["PlanningContext"] = obj(schema_version=version, context_id=entity_id, job_id=entity_id, project_id=entity_id,
    clip_instance_id=entity_id, source_asset_id=entity_id, project_revision=revision, source_sha256=digest,
    clip_mapping_version_id=entity_id, base_grade_version_id=entity_id, base_recipe_sha256=digest,
    theme_id=entity_id, theme_version_id=entity_id, source_range=nullable(ref("TimeRange")), user_feedback_id=entity_id,
    instruction_text=text(16000), requested_scope={"enum": ["region", "shot", "project", "theme"]},
    allowed_targets=seq({"type": "object"}, 128), representative_frames=seq(representative, 8, 1),
    reference_selection_version_id=nullable(entity_id), selected_references=seq(selected, 6),
    approved_examples=seq({"type": "object"}, 3), confirmed_rules=seq({"type": "object"}, 128),
    unresolved_inferences=seq({"type": "object"}, 8),
    current_recipe=ref("Recipe"), operation_schema_version={"const": "tg-color-1"},
    capabilities={"type": "object", "required": ["render_limits"]},
    budget=obj(max_candidates=integer(1, 3), max_edits=integer(1, 32),
               max_output_tokens=integer(1, 4096), deadline_ms=integer(1, 60000)))
definitions["PlanningContext"]["allOf"] = [{
    "if": {"properties": {"requested_scope": {"const": "region"}}},
    "then": {"properties": {"allowed_targets": seq(ref("RegionTarget"), 1, 1), "source_range": ref("TimeRange")}},
}]



def output(name):
    result = {"$schema": schema, "$ref": "#/$defs/" + name, "$defs": {}}
    queue = [name]
    while queue:
        next_name = queue.pop()
        if next_name in result["$defs"]:
            continue
        result["$defs"][next_name] = deepcopy(definitions[next_name])
        queue.extend(re.findall(r"#/\$defs/([A-Za-z]+)", json.dumps(definitions[next_name])))
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    exports = {
        "rational-time-v1": "Time", "recipe-v1": "Recipe", "job-scope-v1": "JobScope",
        "artifact-ref-v1": "Artifact", "frame-index-v1": "FrameIndex", "planner-proposal-v1": "GradeProposal",
        "planning-context-v1": "PlanningContext",
    }
    for filename, name in exports.items():
        filespec = root / "schemas" / (filename + ".schema.json")
        definition = output(name)
        Draft202012Validator.check_schema(definition)
        raw = json.dumps(definition, sort_keys=True, indent=2) + "\n"
        if args.check:
            assert filespec.read_text() == raw, f"Regenerate {filespec.name} after changing the contract generator"
        else:
            filespec.write_text(raw)
    export_doc = (root / "docs/spec/09_DATA_MODEL_AND_STORAGE.md").read_text()
    export_schema = next(json.loads(block) for block in re.findall(r"~~~json\n(.*?)\n~~~", export_doc, re.S)
                         if '"$schema"' in block)
    Draft202012Validator.check_schema(export_schema)
    path = root / "schemas/export-snapshot-v1.schema.json"
    raw = json.dumps(export_schema, sort_keys=True, indent=2) + "\n"
    if args.check:
        assert path.read_text() == raw
    else:
        path.write_text(raw)
    sample = next(block for block in blocks if isinstance(block, dict) and "proposal_id" in block)
    Draft202012Validator(output("GradeProposal"), format_checker=FormatChecker()).validate(sample)
    print(f"Validated {len(exports) + 1} Draft 2020-12 schemas and the canonical proposal fixture")


if __name__ == "__main__":
    main()
