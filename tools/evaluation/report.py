"""Rebuild the TG-056 Markdown report from the checked local evidence bundle."""

import json
from pathlib import Path
from tempfile import NamedTemporaryFile

from fixtures import digest, validate_split, write

METHOD_IDS = ("B0", "B1", "B2", "B3", "B4-retrieval", "B4", "B5", "B5-no-temporal", "B5-corrected")
EVIDENCE_VERSION = 1


def write_json(root, path, data):
    serialized = json.dumps(data, indent=2, ensure_ascii=False, sort_keys=True, allow_nan=False) + "\n"
    return write(root, path, serialized.encode())


def evidence_inventory(root):
    artifacts = []
    for path in sorted(root.rglob("*")):
        relative = path.relative_to(root).as_posix()
        if path.is_symlink():
            raise ValueError(f"Symlink in run evidence: {relative}")
        if path.is_file() and relative not in ("evidence.json", "report.md"):
            data = path.read_bytes()
            artifacts.append({"path": relative, "bytes": len(data), "sha256": digest(data)})
    return {"version": EVIDENCE_VERSION, "artifacts": artifacts}


def format_report(results, protocol, indexed_files):
    def metric(value):
        return "unavailable" if value is None else f"{value:.6g}"

    counts = results["test_counts"]
    counts_split = results["split_counts"]
    ranker = results["ranker"]
    performance = results["performance"]
    text = [
        "# TG-056 Synthetic Engineering Evaluation",
        "",
        f"{counts['completed']}/{counts['started']} held-out synthetic clips completed all nine methods "
        f"and controls. Failed clips: {counts['failed']}.",
        "",
        f"The fixture model changed {ranker['changed_held_out_selections']}/{counts['completed']} held-out selections "
        "relative to retrieval-only. The two methods use the same candidates.",
        "",
        "The fixture-trained ranker is inactive. The held-out comparisons use generated exposure targets. "
        "Human acceptance, real moving footage and ranker activation await evidence.",
        "",
        "## Run record",
        "",
        f"- Commit `{results['git_commit']}` (tracked changes: {results['git_tracked_changes']}).",
        f"- {results['hardware']} · {results['os']} · Python {results['python']} · NumPy {results['numpy']} "
        f"· OpenCV {results['opencv']}.",
        f"- Engine `{results['engine']}` · renderer digest `{results['renderer_sha256']}` "
        f"· dependency lock `{results['dependency_lock_sha256']}`.",
        f"- {results['started_utc']} to {results['finished_utc']}.",
        f"- {counts_split['development']} development, {counts_split['validation']} validation and "
        f"{counts_split['test']} held-out source groups, each from a separate generated session.",
        f"- Split SHA-256 `{results['split']['sha256']}`. Inspected {indexed_files} evidence artifacts.",
        f"- CPU, {protocol['source_profile']} into {protocol['display_profile']}, "
        f"{protocol['width']} × {protocol['height']} RGBA float32, "
        f"{protocol['frames_per_source']} frames at {protocol['frames_per_second']} Hz per clip.",
        "",
        "## Matched methods",
        "",
        "- B0 renders the ungraded source. B1 applies the single predeclared fixed LUT.",
        "- B2 fits the same development-only reference at three strengths and selects by fit error.",
        "- B3 takes the closest same-theme development example and applies the pinned exposure rule.",
        "- B4 and B4-retrieval receive the same three fitted candidates in the same order. B4 scores the "
        "rendered features with the fixture model. B4-retrieval uses the retrieval distances.",
        "- B5 and B5-no-temporal use the same B4 global grade and the same tracking planes. B5 smooths the "
        "scripted local exposure schedule and resets at known cuts or tracker-reported loss.",
        "- B5-corrected substitutes analytic masks with the same B5 exposure schedule.",
        "",
        "| Method | Clips | Frames | Newly clipped / eligible pixels | Edit residual, clip macro | Mask IoU, clip macro |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for label in METHOD_IDS:
        row = results["summary"][label]
        text.append(f"| {label} | {row['clips']} | {row['frames']} | "
                    f"{row['newly_clipped_pixels']}/{row['eligible_pixels']} | "
                    f"{metric(row['macro_edit_residual'])} | {metric(row['macro_mask_iou'])} |")
    text += [
        "",
        "Edit residual uses source-generated correspondences and excludes cuts, occluded pixels, and rolled-in "
        "translation edges. Mask IoU excludes correct-empty frames. The measured source, output and edit "
        "residuals and per-frame coverage are in the task rows.",
        "",
        "Each successful candidate pool excluded a closer foreign-theme retrieval canary. "
        "B0 completed its 2e-6 working-linear identity check on each completed clip.",
        "",
        "## Held-out fixture ranking",
        "",
        f"Fixture fit converged: {ranker['converged']}. Coefficients repeated: {ranker['reproducible']} "
        f"(max absolute delta {metric(ranker['coefficient_delta'])}). "
        f"Development and validation comparison counts were {ranker['development_pairs']} and {ranker['validation_pairs']}, "
        f"including {ranker['calibration_decisive_pairs']} decisive comparisons and {ranker['calibration_ties']} ties.",
        "",
        "| Selector | Decisive / total | Log loss ↓ | Brier ↓ | Accuracy ↑ |",
        "|---|---:|---:|---:|---:|",
    ]
    for title, key in (("Fixture model", "held_out_model"), ("Retrieval only", "held_out_retrieval")):
        row = ranker[key]
        text.append(f"| {title} | {row['decisive_pairs']}/{row['all_pairs']} | "
                    f"{metric(row['log_loss'])} | {metric(row['brier'])} | {metric(row['accuracy'])} |")
    coverage = ranker["held_out_model"]
    interval = ranker["log_loss_delta_interval"]
    interval_text = (f"[{metric(interval[0])}, {metric(interval[1])}]" if interval is not None else "unavailable")
    text += [
        "",
        f"Paired log-loss delta interval (model minus retrieval): {interval_text} across "
        f"{sum(row['log_loss_delta'] is not None for row in ranker['paired_by_session'])} synthetic sessions "
        "with decisive comparisons, using exhaustive session resampling. "
        "The interval describes the generated protocol.",
        "",
        f"Held-out binary metrics excluded {coverage['ties']} ties and {coverage['neither']} neither responses.",
        "",
        "Activation gate reasons: " + ", ".join(ranker["failures"]) + ".",
        "",
        "## Tracking and local grading by clip",
        "",
        "| Scenario | Tracked IoU | Ground-truth mask IoU | Track-loss episodes | Outside edit, linear RGB |",
        "|---|---:|---:|---:|---:|",
    ]
    for case in results["cases"]:
        if case["status"] == "completed":
            tracked = case["methods"]["B5"]
            corrected = case["methods"]["B5-corrected"]
            text.append(f"| {case['scenario']} | {metric(tracked['mask']['mean_iou'])} | "
                        f"{metric(corrected['mask']['mean_iou'])} | {tracked['mask']['track_loss_events']} | "
                        f"{metric(tracked['local_change']['outside_change_mean'])} |")
    text += ["", "## Failure catalogue", ""]
    for case in results["cases"]:
        if case["status"] == "failed":
            text.append(f"- {case['scenario']} ({case['source_group_id']}): {case['reason']}")
        else:
            frames = case["methods"]["B5"]["mask"]["frames"]
            lost = [frame["sample_index"] for frame in frames if frame["lost"]]
            false_positive = [frame for frame in frames if frame["false_positive_area_pixels"]]
            if lost or false_positive:
                text.append(f"- {case['scenario']} reported visible-target loss on frames {lost} and "
                            f"{sum(frame['false_positive_area_pixels'] for frame in false_positive)} false-positive pixels "
                            f"across {len(false_positive)} nonempty predictions on empty-truth frames.")
    if text[-1] == "":
        text.append("- All cases completed without tracked loss or false-positive area on empty-truth frames.")
    example = results["representative_example"]
    if example:
        text += [
            "",
            "## Example",
            "",
            f"{protocol['visual_rule']}. Source `{example['source_group_id']}`, frame {example['sample_index']}.",
            "",
            "![Matched method outputs](example.png)",
        ]
    text += [
        "",
        "## Resource scope and open evidence",
        "",
        f"{performance['renderer_commands']} CPU processes, p50 {metric(performance['renderer_wall_p50_ms'])} ms, "
        f"p95 {metric(performance['renderer_wall_p95_ms'])} ms. Python process peak RSS "
        f"{performance['python_peak_rss_bytes']} bytes. {performance['scope']}",
        "",
        "The human study has zero started tasks and zero recorded judgments. Acceptance, preference share, "
        "and workflow effort are undefined.",
        "",
        "Unrun evidence",
        "",
        *(f"- {item}." for item in results["unrun"]),
        "",
        "## Reproduction",
        "",
        "```bash",
        "tools/themegrade benchmark-evaluation",
        "tools/themegrade benchmark-evaluation-report PATH_TO_RUN",
        "```",
        "",
        "The split, protocol, model, calibration rows, task results, recipes, frames and tracking outputs are "
        "covered by [evidence.json](evidence.json). A repeated run records fresh timestamps and timings. "
        "Regenerating this report from the same verified run is byte reproducible.",
        "",
    ]
    return "\n".join(text)


def regenerate(root: Path):
    declared = json.loads((root / "evidence.json").read_bytes())
    actual = evidence_inventory(root)
    if declared != actual:
        expected = {row["path"]: row for row in declared.get("artifacts", [])}
        received = {row["path"]: row for row in actual["artifacts"]}
        differences = sorted(key for key in expected.keys() | received.keys()
                             if expected.get(key) != received.get(key))
        target = ", ".join(differences[:5]) or "inventory metadata"
        raise ValueError(f"Evidence digest, size or membership mismatch for {target}")
    indexed = {row["path"]: row for row in actual["artifacts"]}
    results = json.loads((root / "results.json").read_bytes())
    for entry in (results["split"], results["protocol"]):
        if indexed.get(entry["path"]) != entry:
            raise ValueError(f"Invalid report evidence reference {entry['path']}")
    split = json.loads((root / results["split"]["path"]).read_bytes())
    validate_split(split["sources"])
    protocol = json.loads((root / results["protocol"]["path"]).read_bytes())
    report = format_report(results, protocol, len(indexed)).encode()
    destination = root / "report.md"
    with NamedTemporaryFile(dir=root, prefix=".report-", delete=False) as stream:
        temporary = Path(stream.name)
        try:
            stream.write(report)
            stream.close()
            temporary.replace(destination)
        finally:
            temporary.unlink(missing_ok=True)
    return destination
