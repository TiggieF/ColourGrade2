"""Verify paired Match Look exports and prepare a blinded comparison sheet."""

import argparse
from fractions import Fraction
from hashlib import file_digest, sha256
import json
import math
from pathlib import Path
import re
import sys

from match_look_statistics import METHOD


VERSIONS = {"baseline": "deterministic_reference_fit_v1", "enhanced": "deterministic_reference_fit_v2"}
MEDIA = {"photo": ("matched.png", "full_resolution_still"), "video": ("matched.mov", "full_at_source_cadence")}
PROFILE_FIELDS = ("engine_version", "input_profile_id", "working_space_id", "output_profile_id")
COMMON_FACETS = {"exposure", "palette", "contrast", "shadow_depth", "highlight_softness", "saturation"}
STARTER_NAME = "starter.themegrade"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique_object(entries):
    result = dict(entries)
    require(len(result) == len(entries), "JSON object contains duplicate fields.")
    return result


def reject_constant(value):
    raise ValueError(f"Nonfinite JSON number: {value}.")


def finite_float(value):
    result = float(value)
    require(math.isfinite(result), f"Nonfinite JSON number: {value}.")
    return result


def read_json(path):
    data = path.read_bytes()
    try:
        value = json.loads(data, object_pairs_hook=unique_object, parse_constant=reject_constant, parse_float=finite_float)
        require(isinstance(value, dict), "Expected a JSON object.")
    except ValueError as error:
        raise ValueError(f"{path}: {error}") from error
    return value, sha256(data).hexdigest()


def text_field(data, name):
    value = data.get(name)
    require(isinstance(value, str) and bool(value.strip()), f"{name} must be nonempty text.")
    return value


def digest_field(data, name):
    value = text_field(data, name)
    require(re.fullmatch(r"[0-9a-f]{64}", value), f"{name} must be a SHA-256 digest.")
    return value


def input_path(root, data, name):
    return (root / text_field(data, name)).resolve(strict=True)


def hash_file(path):
    require(path.is_file(), f"Expected a file: {path}.")
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def verify_editable_starter(bundle, binding, source_digest, reference_digest):
    require(bundle.is_dir() and not bundle.is_symlink(), "Missing editable starter bundle.")
    paths, directories = set(), set()
    for path in bundle.rglob("*"):
        require(not path.is_symlink() and (path.is_file() or path.is_dir()),
                f"Unsupported editable starter member: {path.name}.")
        collection = paths if path.is_file() else directories
        collection.add(path.relative_to(bundle).as_posix())
    checksums, digest = read_json(bundle / "checksums.json")
    require(digest == digest_field(binding, "checksums_sha256"), "Editable starter checksum catalogue changed.")
    members = checksums.get("files")
    require(checksums.get("schema_version") == "1.0.0" and isinstance(members, dict)
            and {"manifest.json", "entities.json"} <= members.keys() and paths == members.keys() | {"checksums.json"},
            "Editable starter contents differ from its checksum catalogue.")
    expected_dirs = {parent.as_posix() for name in members for parent in Path(name).parents}
    require(directories <= expected_dirs, "The editable starter contains an unlisted directory.")
    for name in sorted(members):
        expected = digest_field(members, name)
        object_path = f"objects/sha256/{expected[:2]}/{expected[2:4]}/{expected}"
        require(name in {"manifest.json", "entities.json", object_path} and hash_file(bundle / name) == expected,
                f"Editable starter member changed: {name}.")
    manifest, manifest_digest = read_json(bundle / "manifest.json")
    entities, entities_digest = read_json(bundle / "entities.json")
    require(manifest_digest == members["manifest.json"] and entities_digest == members["entities.json"],
            "Editable starter metadata changed during verification.")
    originals = {item["asset_id"]: item["sha256"] for item in manifest["originals"]}
    recipe_digest = digest_field(binding, "recipe_sha256")
    object_digests = set(manifest["object_digests"])
    require(manifest["kind"] == "project" and manifest["media_policy"] == "include_sources"
            and set(originals.values()) == {source_digest, reference_digest}
            and {source_digest, reference_digest, recipe_digest} <= object_digests <= set(members.values()),
            "Editable starter does not include the frozen media and recipe.")
    tables = entities["tables"]
    clips = [clip for clip in tables["clip_instances"] if clip["id"] in manifest["selected_clip_ids"]]
    grades = [grade for grade in tables["grade_versions"] if grade["id"] == binding["grade_id"]]
    require(len(clips) == len(grades) == 1 and clips[0]["working_grade_version_id"] == binding["grade_id"]
            and originals.get(clips[0]["source_asset_id"]) == source_digest and grades[0]["recipe_sha256"] == recipe_digest,
            "Editable starter working grade differs from the frozen candidate.")


def check_conditions(conditions):
    require(isinstance(conditions, dict) and conditions.keys() == MEDIA.keys(),
            "Declare separate photo and video conditions.")
    for medium, (_, presentation) in MEDIA.items():
        rule = conditions[medium]
        require(isinstance(rule, dict), f"{medium} conditions must be a JSON object.")
        require(rule.get("presentation_mode") == presentation, f"{medium} requires {presentation} presentation.")
        for name in ("display_conditions", "uncertainty_rule", "exclusion_rule"):
            text_field(rule, name)
        for name in ("held_out_case_target", "participant_target"):
            require(type(rule.get(name)) is int and rule[name] > 0, f"{medium} {name} must be a positive integer.")
        budget = rule.get("edit_budget_seconds")
        require(type(budget) is int and budget >= 0, f"{medium} edit budget must be a nonnegative second count.")
        share = rule.get("minimum_preference_share")
        require(type(share) in (int, float) and 0.5 < share <= 1,
                f"{medium} minimum preference share must be above 0.5 and at most 1.")
        if "maximum_unavailable_fraction" in rule:
            limit = rule["maximum_unavailable_fraction"]
            require(type(limit) in (int, float) and 0 <= limit <= 1,
                    f"{medium} maximum unavailable fraction must be between 0 and 1.")
        if "preference_analysis" in rule:
            plan = rule["preference_analysis"]
            fields = {"method", "confidence_level", "resamples", "seed", "minimum_media_clusters", "maximum_empty_fraction"}
            require(isinstance(plan, dict) and plan.keys() == fields and plan["method"] == METHOD,
                    f"{medium} requires a complete {METHOD} preference analysis plan.")
            require(type(plan["seed"]) is int and plan["seed"] >= 0 and
                    type(plan["resamples"]) is int and 1000 <= plan["resamples"] <= 50000 and
                    type(plan["minimum_media_clusters"]) is int and plan["minimum_media_clusters"] >= 2,
                    f"{medium} preference analysis needs a nonnegative seed, 1,000–50,000 draws and at least two media clusters.")
            require(type(plan["confidence_level"]) in (int, float) and 0 < plan["confidence_level"] < 1 and
                    type(plan["maximum_empty_fraction"]) in (int, float) and 0 <= plan["maximum_empty_fraction"] < 1,
                    f"{medium} confidence level or empty-resample fraction is out of range.")


def reference_time(value, kind):
    if kind == "photo":
        require(value is None, "A photo reference must have a null reference time.")
        return None
    return presentation_time(value, "Video reference")


def presentation_time(value, label):
    require(isinstance(value, dict) and value.keys() == {"ticks", "timescale"},
            f"{label} needs a rational presentation time.")
    ticks, timescale = value["ticks"], value["timescale"]
    require(isinstance(ticks, str) and re.fullmatch(r"0|-?[1-9][0-9]*", ticks)
            and type(timescale) is int and timescale > 0, f"Invalid {label.lower()} presentation time.")
    rational = Fraction(int(ticks), timescale)
    return {"ticks": str(rational.numerator), "timescale": rational.denominator}


def output_shape(evidence, source_kind, export_digest):
    output = evidence.get("output")
    require(isinstance(output, dict), "Missing native output details.")
    if source_kind == "photo":
        keys = ("width", "height")
        require(all(type(output.get(key)) is int and output[key] > 0 for key in keys),
                "Missing photo export dimensions.")
        return {key: output[key] for key in keys}
    require(digest_field(output, "output_sha256") == export_digest, "The video receipt names another export.")
    frames = output.get("frame_count")
    require(type(frames) is int and frames > 0, "Missing video frame count.")
    require("audio_samples" in output, "Missing video audio disposition.")
    samples = output["audio_samples"]
    require(samples is None or (isinstance(samples, str) and re.fullmatch(r"0|[1-9][0-9]*", samples)),
            "Invalid video audio sample count.")
    return {"frame_count": frames, "audio_samples": samples}


def verify_study_fit(directory, evidence, version, source_kind, reference_kind, source_digest):
    study = evidence["study_fit"]
    require(isinstance(study, dict), f"{directory}: invalid native study evidence.")
    case_path = directory.parent / "case-request.json"
    case, case_digest = read_json(case_path)
    require(type(case.get("version")) is int and case["version"] == 1
            and case_digest == digest_field(study, "case_sha256"), f"{directory}: study request digest mismatch.")
    editable = case.get("editable_follow_up", False)
    require(type(editable) is bool, f"{directory}: editable_follow_up must be a Boolean.")
    samples = {}
    for role, kind in (("source", source_kind), ("reference", reference_kind)):
        media = case.get(role)
        key = role + "_sample_index"
        require(isinstance(media, dict) and media.get("kind") == kind and key in study,
                f"{directory}: study {role} kind or sample metadata mismatch.")
        sample = study[key]
        require((sample is None if kind == "photo" else type(sample) is int and sample >= 0)
                and sample == media.get("sample_index"), f"{directory}: study {role} sample index mismatch.")
        samples[key] = sample
    facets = case.get("allowed_facets")
    strength = case.get("strength")
    require(isinstance(facets, list) and facets and all(isinstance(facet, str) for facet in facets)
            and len(set(facets)) == len(facets) and set(facets) <= COMMON_FACETS
            and type(strength) in (int, float) and 0 <= strength <= 1,
            f"{directory}: invalid common fitter options.")
    options = {"allowed_facets": sorted(facets), "strength": strength}
    source_time = presentation_time(study.get("source_time"), "Study source")
    result_path = directory / "fit-result.json"
    result, result_digest = read_json(result_path)
    require(result_digest == digest_field(study, "worker_result_sha256"),
            f"{directory}: fit result digest mismatch.")
    require(result.get("source_sha256") == source_digest and result.get("options") == study.get("options") == options
            and presentation_time(result.get("source_time"), "Fit result") == source_time,
            f"{directory}: fit result differs from the study media or options.")
    status = result.get("fit_status")
    require("worker_fit_status" in study and study["worker_fit_status"] == status
            and result.get("fit_version") == (None if version == VERSIONS["baseline"] else version),
            f"{directory}: fit result version or status mismatch.")
    outcome = study.get("outcome")
    changes = result.get("changed_parameter_paths")
    require(isinstance(changes, list) and outcome == ("applied" if changes else "kept_base")
            and (version == VERSIONS["baseline"] and status is None or version == VERSIONS["enhanced"]
                 and status in ({"matched"} if changes else {"kept_base_zero_strength", "kept_base_weak_evidence",
                                                            "kept_base_no_improvement"})),
            f"{directory}: fit result does not support the recorded outcome.")
    return (
        {"case_sha256": case_digest, "options": options, "source_time": source_time,
         "editable_follow_up": editable, **samples},
        {"case_path": str(case_path), "result_path": str(result_path), "result_sha256": result_digest,
         "outcome": outcome, "status": status},
    )


def verify_candidate(directory, version, source_kind, reference_kind, source_digest, reference_digest):
    evidence, evidence_digest = read_json(directory / "evidence.json")
    require(evidence.get("fit_version") == version, f"{directory}: expected fitter {version}.")
    require(digest_field(evidence, "source_sha256") == source_digest, f"{directory}: source digest mismatch.")
    require(digest_field(evidence, "reference_sha256") == reference_digest, f"{directory}: reference digest mismatch.")
    require("reference_time" in evidence, f"{directory}: missing reference time field.")
    fixed_reference = {"frame_sha256": digest_field(evidence, "reference_frame_sha256"),
                       "time": reference_time(evidence["reference_time"], reference_kind)}
    export_path = directory / MEDIA[source_kind][0]
    export_digest = hash_file(export_path)
    require(export_digest == digest_field(evidence, "export_sha256"), f"{export_path}: export digest mismatch.")
    recipe, recipe_digest = read_json(directory / "recipe.json")
    require(recipe_digest == digest_field(evidence, "recipe_sha256"), f"{directory}: recipe digest mismatch.")
    build = evidence.get("build_info")
    if build is not None:
        require(isinstance(build, dict) and type(build.get("sourceTreeDirty")) is bool and
                re.fullmatch(r"(?:[a-f0-9]{40}|[a-f0-9]{64})", text_field(build, "commit")),
                f"{directory}: invalid packaged build metadata.")
        for name in ("buildID", "workerVersion"):
            digest_field(build, name)
    conditions = {"recipe_profiles": {key: text_field(recipe, key) for key in PROFILE_FIELDS},
                  "native_output": output_shape(evidence, source_kind, export_digest), "build_info": build}
    artifact = {"fitter": version, "grade_id": text_field(evidence, "grade"),
                "evidence_path": str(directory / "evidence.json"), "evidence_sha256": evidence_digest,
                "recipe_path": str(directory / "recipe.json"), "recipe_sha256": recipe_digest,
                "export_path": str(export_path), "export_sha256": export_digest}
    if "study_fit" in evidence:
        study, study_artifact = verify_study_fit(directory, evidence, version, source_kind, reference_kind, source_digest)
        conditions["study_fit"] = study
        artifact["study_fit"] = study_artifact
        starter = evidence.get("editable_starter")
        require(isinstance(starter, dict) if study["editable_follow_up"] else starter is None,
                f"{directory}: unexpected or missing editable starter receipt.")
        if starter is not None:
            bundle = directory / STARTER_NAME
            binding = {"grade_id": artifact["grade_id"], "recipe_sha256": recipe_digest,
                       "checksums_sha256": digest_field(starter, "checksums_sha256"),
                       "replay_export_sha256": digest_field(starter, "replay_export_sha256")}
            if source_kind == "photo":
                require(binding["replay_export_sha256"] == export_digest, f"{directory}: editable PNG16 replay differs.")
            verify_editable_starter(bundle, binding, source_digest, reference_digest)
            artifact["editable_starter"] = {"path": str(bundle), **binding}
    return fixed_reference, conditions, artifact


def prepare(manifest, destination):
    request, request_digest = read_json(manifest)
    require(type(request.get("version")) is int and request["version"] == 1, "Unknown Match Look study manifest version.")
    study_id = text_field(request, "study_id")
    seed = text_field(request, "seed")
    holdout_unit = request.get("holdout_unit")
    require(holdout_unit in ("source_group", "creator"), "Holdout unit must be source_group or creator.")
    conditions = request.get("conditions")
    check_conditions(conditions)
    cases = request.get("cases")
    require(isinstance(cases, list) and cases, "Declare at least one comparison case.")
    task_ids, partitions, source_groups = set(), {}, {}
    counts = {kind: {"development": 0, "held_out": 0} for kind in MEDIA}
    audit, sheet, unavailable = [], [], []
    evaluation_build = None
    for case in cases:
        require(isinstance(case, dict), "Each case must be a JSON object.")
        task = text_field(case, "task_id")
        require(task not in task_ids, f"Duplicate task: {task}.")
        task_ids.add(task)
        group = text_field(case, "source_group")
        creator = text_field(case, "creator_id")
        session = text_field(case, "session_id")
        partition = case.get("partition")
        require(partition in ("development", "held_out"), f"{task}: invalid partition.")
        if partition == "held_out":
            require(case.get("rights_cleared") is True, f"{task}: declare held-out media rights clearance.")
        unit_ids = [("source_group", group), ("session", creator, session)]
        if holdout_unit == "creator":
            unit_ids.append(("creator", creator))
        for unit in unit_ids:
            require(partitions.setdefault(unit, partition) == partition, f"{task}: {unit[0]} crosses partitions.")
        kinds = (text_field(case, "source_kind"), text_field(case, "reference_kind"))
        require(all(kind in MEDIA for kind in kinds), f"{task}: unsupported source/reference media kind.")
        source_kind, reference_kind = kinds
        scene_type = text_field(case, "scene_type") if "scene_type" in case else None
        brief = case.get("brief")
        require(isinstance(brief, dict), f"{task}: missing comparison brief.")
        brief = {key: text_field(brief, key) for key in ("match", "preserve")}
        reason = text_field(case, "unavailable_reason") if "unavailable_reason" in case else None
        if reason is None:
            source = input_path(manifest.parent, case, "source")
            reference = input_path(manifest.parent, case, "reference")
            source_digest, reference_digest = hash_file(source), hash_file(reference)
        else:
            source = (manifest.parent / text_field(case, "source")).resolve()
            reference = (manifest.parent / text_field(case, "reference")).resolve()
            source_digest = hash_file(source) if source.is_file() else None
            reference_digest = hash_file(reference) if reference.is_file() else None
        source_group = (group, creator, session)
        if source_digest is not None:
            require(source_groups.setdefault(source_digest, source_group) == source_group,
                    f"{task}: identical source bytes assigned to different source groups, creators or sessions.")
        identity = {"task_id": task, "source_group": group, "session_id": session, "scene_type": scene_type,
                    "creator_id": creator, "partition": partition, "source_path": str(source), "source_sha256": source_digest,
                    "reference_path": str(reference), "reference_sha256": reference_digest}
        if reason is not None:
            unavailable.append({**identity, "source_kind": source_kind, "reference_kind": reference_kind,
                                "brief": brief, "reason": reason})
            continue
        pair = [
            verify_candidate(input_path(manifest.parent, case, method), version, *kinds, source_digest, reference_digest)
            for method, version in VERSIONS.items()
        ]
        require(pair[0][0] == pair[1][0], f"{task}: candidates use different reference frames or times.")
        require(pair[0][1] == pair[1][1],
                f"{task}: candidates have different recorded build, profiles, fit options or output conditions.")
        if partition == "held_out" and "preference_analysis" in conditions[source_kind]:
            build = pair[0][1]["build_info"]
            require(build and not build["sourceTreeDirty"], f"{task}: held-out preference analysis requires a clean packaged build.")
            if evaluation_build is None:
                evaluation_build = build
            require(evaluation_build == build, f"{task}: the held-out analysis must use the same packaged build.")

        randomization = sha256(json.dumps([seed, task], ensure_ascii=False).encode()).hexdigest()
        pair_id = randomization[:24]
        if int(randomization[-1], 16) % 2:
            pair.reverse()
        sides = {side: f"{pair_id}-{side}" for side in ("left", "right")}
        counts[source_kind][partition] += 1
        sheet.append({"pair_id": pair_id, "source_kind": source_kind, "reference_kind": reference_kind,
                      "brief": brief, **sides})
        audit.append({"pair_id": pair_id, **identity,
                      "reference_sample": pair[0][0], "candidate_conditions": pair[0][1],
                      "identical_exports": pair[0][2]["export_sha256"] == pair[1][2]["export_sha256"],
                      "candidate_key": {candidate_id: item[2] for candidate_id, item in zip(sides.values(), pair)}})
    report = {"version": 1, "study_id": study_id, "input_manifest_sha256": request_digest, "holdout_unit": holdout_unit,
              "conditions": conditions, "pair_counts": counts, "judgment_count": 0, "acceptance": "unmeasured",
              "evaluation_build": evaluation_build, "pairs": sorted(audit, key=lambda row: row["pair_id"]),
              "unavailable_cases": sorted(unavailable, key=lambda row: row["task_id"])}
    presentation = {kind: {key: rule[key] for key in ("display_conditions", "presentation_mode")}
                    for kind, rule in conditions.items()}
    destination.mkdir()
    for name, value in (("private-audit.json", report),
                        ("comparison-sheet.json", {"version": 1, "study_id": study_id, "conditions": presentation,
                                                   "pairs": sorted(sheet, key=lambda row: row["pair_id"])})):
        with (destination / name).open("x", encoding="utf-8") as stream:
            json.dump(value, stream, indent=2, sort_keys=True, allow_nan=False)
            stream.write("\n")
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--out", type=Path, required=True, help="new directory for the audit and comparison sheet")
    options = parser.parse_args()
    try:
        counts = prepare(options.manifest.resolve(strict=True), options.out.resolve())
    except (OSError, ValueError) as error:
        parser.exit(1, f"Match Look study: {error}\n")
    print(f"Prepared {sum(sum(count.values()) for count in counts.values())} pairs. No customer judgments collected.")


if __name__ == "__main__":
    main()
