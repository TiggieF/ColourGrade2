"""Worker transport for offline, frozen preference feature manifests."""

from hashlib import sha256

from .artifacts import artifact_ref
from .contracts import SCHEMA, WorkerError, decimal, fields, require, text, uid, version
from .preference import ALGORITHM, MAX_COMPARISONS, SEED, Exclusion, FrozenEvidence, Rejection, SourceGroupSplit, TrainingRow
from .preference_validation import validate_preference
from .protocol import JSONError, unpack

FEATURE_SCHEMA = "tg-pref-features-1"
MAX_EVIDENCE_BYTES = 8 * 1024 * 1024


def _evidence(ref, scope, access):
    artifact_ref(ref)
    size = decimal(ref["byte_length"], 1)
    raw = access.read(ref, expected_size=size, media_type="application/json",
                      roles={"manifest"}, limit=MAX_EVIDENCE_BYTES)
    try:
        manifest = unpack(raw)
    except JSONError as error:
        raise WorkerError("E_SCHEMA", "Preference evidence manifest could not be decoded.") from error
    fields(manifest, {"schema_version", "theme_id", "theme_version_id", "rows", "exclusions", "rejections", "provenance"})
    version(manifest["schema_version"])
    require(uid(manifest["theme_id"]) == scope["theme_id"],
            "Preference evidence belongs to another theme.", "E_OUT_OF_SCOPE", subcode="THEME_MISMATCH")
    require(uid(manifest["theme_version_id"]) == scope["theme_version_id"],
            "Preference evidence belongs to another theme version.", "E_STALE_CONTEXT")
    require(manifest["provenance"] == "direct_feature_fixture",
            "Raw feature manifests are admitted as offline fixtures only.", "E_OUT_OF_SCOPE")

    raw_rows = manifest["rows"]
    require(type(raw_rows) is list, "Preference rows must be an array.")
    require(len(raw_rows) <= MAX_COMPARISONS, "Preference evidence exceeds its training budget.",
            "E_RESOURCE_LIMIT", subcode="TRAINING_BUDGET")
    rows = []
    for row in raw_rows:
        fields(row, {"feedback_id", "source_asset_id", "source_sha256", "difference", "target", "weight"})
        require(type(row["difference"]) is list
                and type(row["target"]) in (int, float) and row["target"] in (0, 0.5, 1)
                and type(row["weight"]) in (int, float) and row["weight"] == (0.5 if row["target"] == 0.5 else 1),
                "Preference difference, target or tie weighting is invalid.", subcode="INVALID_TRAINING_ROW")
        rows.append(TrainingRow(**(row | {"difference": tuple(row["difference"])})))

    raw_exclusions = manifest["exclusions"]
    raw_rejections = manifest["rejections"]
    require(type(raw_exclusions) is list and type(raw_rejections) is list, "Invalid evidence diagnostics.")
    require(len(raw_exclusions) <= MAX_COMPARISONS and len(raw_rejections) <= MAX_COMPARISONS,
            "Preference diagnostics exceed their manifest limit.", "E_RESOURCE_LIMIT")
    exclusions = []
    for row in raw_exclusions:
        fields(row, {"feedback_id", "reason"})
        exclusions.append(Exclusion(uid(row["feedback_id"]), text(row["reason"], 96)))
    rejections = []
    for row in raw_rejections:
        fields(row, {"feedback_id", "grade_id"})
        rejections.append(Rejection(uid(row["feedback_id"]), uid(row["grade_id"])))

    return FrozenEvidence(scope["theme_id"], scope["theme_version_id"], tuple(rows),
                          tuple(exclusions), tuple(rejections))


def _artifact(raw, role):
    # Keep the exact bytes available to the coordinator, independent of the RPC JSON encoder.
    return {"sha256": sha256(raw).hexdigest(), "byte_length": str(len(raw)),
            "media_type": "application/json", "role": role, "utf8": raw.decode("utf-8")}


def train_preference(payload, scope, access, check_cancel):
    fields(payload, {"evidence", "training_config", "split"})
    config = fields(payload["training_config"], {"algorithm", "seed", "feature_schema"})
    require(config == {"algorithm": ALGORITHM, "seed": SEED, "feature_schema": FEATURE_SCHEMA},
            "Unsupported preference training configuration.", "E_VERSION")
    partition = fields(payload["split"], {"train_groups", "validation_groups"})
    for groups in partition.values():
        require(type(groups) is list and len(groups) <= MAX_COMPARISONS, "Invalid preference source split.")
        for group in groups:
            uid(group)
    split = SourceGroupSplit(tuple(partition["train_groups"]), tuple(partition["validation_groups"]))
    evidence = _evidence(payload["evidence"], scope, access)
    result = validate_preference(evidence, split=split, check_cancel=check_cancel)
    check_cancel()
    return {
        "schema_version": SCHEMA,
        "job_id": scope["job_id"],
        "attempt_id": scope["attempt_id"],
        "input_sha256": payload["evidence"]["sha256"],
        "result_status": result.report.result_status,
        "model_artifact": _artifact(result.model.artifact_bytes(), "model"),
        "report_artifact": _artifact(result.report.artifact_bytes(), "metrics"),
    }
