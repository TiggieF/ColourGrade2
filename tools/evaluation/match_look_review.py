"""Pack blinded Match Look media or summarize observations against the frozen pack."""

import argparse
from collections import Counter, defaultdict
from contextlib import suppress
from hashlib import sha256
import json
import math
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from match_look import MEDIA, VERSIONS, digest_field, hash_file, prepare, read_json, require, text_field
from metrics import distribution, pairwise


SIDES = ("left", "right")
METHODS = tuple(VERSIONS)
OUTCOMES = {"left", "right", "tie", "neither"}
SOURCE_EXTENSIONS = {
    "photo": {".png", ".jpg", ".jpeg", ".tif", ".tiff"},
    "video": {".mp4", ".m4v", ".mov"},
}


def json_bytes(document):
    return (json.dumps(document, indent=2, sort_keys=True, allow_nan=False) + "\n").encode()


def copy_verified(source, destination, expected):
    shutil.copyfile(source, destination)
    require(hash_file(destination) == expected, f"Media changed while preparing {destination.name}.")


def reference_object(candidate, digest):
    library = Path(candidate["evidence_path"]).parent / "Library"
    return library / "objects" / "sha256" / digest[:2] / digest[2:4] / digest


def pack_review(manifest, destination, partition):
    require(partition in {"development", "held_out"}, "Choose a review partition.")
    with TemporaryDirectory(prefix=".match-look-", dir=destination.parent) as temporary:
        stage = Path(temporary) / "study"
        prepare(manifest, stage)
        audit, _ = read_json(stage / "private-audit.json")
        sheet, _ = read_json(stage / "comparison-sheet.json")
        by_pair = {row["pair_id"]: row for row in audit["pairs"] if row["partition"] == partition}
        require(by_pair, f"No cases in the {partition} partition.")
        review = stage / "review"
        cases = []
        for pair in sheet["pairs"]:
            pair_id = pair["pair_id"]
            if pair_id not in by_pair:
                continue
            row = by_pair[pair_id]
            relative = Path("media") / pair_id
            target = review / relative
            target.mkdir(parents=True)
            source = Path(row["source_path"])
            source_extension = source.suffix.lower()
            require(source_extension in SOURCE_EXTENSIONS[pair["source_kind"]], f"Unsupported review source suffix for {pair_id}.")
            names = {"source": "source" + source_extension, "reference": "reference.png"}
            copy_verified(source, target / names["source"], digest_field(row, "source_sha256"))
            reference = digest_field(row["reference_sample"], "frame_sha256")
            fixed_frame = reference_object(row["candidate_key"][pair["left"]], reference)
            copy_verified(fixed_frame, target / "reference.png", reference)
            with (target / "reference.png").open("rb") as stream:
                require(stream.read(8) == b"\x89PNG\r\n\x1a\n", f"Invalid saved reference image for {pair_id}.")
            candidate_extension = Path(MEDIA[pair["source_kind"]][0]).suffix
            for side in SIDES:
                candidate = row["candidate_key"][pair[side]]
                names[side] = side + candidate_extension
                copy_verified(Path(candidate["export_path"]), target / names[side], digest_field(candidate, "export_sha256"))
            cases.append({**pair, "files": {role: (relative / name).as_posix() for role, name in names.items()},
                          "reference_time": row["reference_sample"]["time"]})
        review_manifest = {"version": 1, "study_id": audit["study_id"], "partition": partition,
                           "conditions": sheet["conditions"], "pairs": cases}
        document = json_bytes(review_manifest)
        commitment = sha256(document).hexdigest()
        (review / "review.json").write_bytes(document)
        template = {"version": 1, "study_id": audit["study_id"], "review_sha256": commitment,
                    "data_kind": "human", "participant_id": "",
                    "observations": [{key: row[key] for key in ("pair_id", *SIDES)} |
                                     {"choice": None, "active_seconds": None, "left_usable": None, "right_usable": None}
                                     for row in cases]}
        (review / "responses-template.json").write_bytes(json_bytes(template))
        audit["review_pack"] = {"partition": partition, "review_sha256": commitment}
        (stage / "private-audit.json").write_bytes(json_bytes(audit))
        # Reserve the destination and replace only the empty directory created here.
        destination.mkdir()
        try:
            stage.rename(destination)
        except OSError:
            with suppress(OSError):
                destination.rmdir()
            raise
    return len(cases)


def checked_review(study):
    audit, audit_digest = read_json(study / "private-audit.json")
    review_dir = (study / "review").resolve()
    review, commitment = read_json(review_dir / "review.json")
    frozen = audit["review_pack"]
    require(type(review.get("version")) is int and review["version"] == 1 and review["study_id"] == audit["study_id"] and
            review["partition"] == frozen["partition"] and commitment == digest_field(frozen, "review_sha256"),
            "Review manifest does not match the frozen study.")
    private = {row["pair_id"]: row for row in audit["pairs"] if row["partition"] == review["partition"]}
    pairs = {row["pair_id"]: row for row in review["pairs"]}
    require(len(pairs) == len(review["pairs"]) and pairs.keys() == private.keys(), "Review pack has different pairs.")
    for pair_id, case in pairs.items():
        row = private[pair_id]
        methods = {item["fitter"] for item in row["candidate_key"].values()}
        require(set(row["candidate_key"]) == {case[side] for side in SIDES} and methods == set(VERSIONS.values()),
                f"Candidate mapping changed for {pair_id}.")
        expected = {"source": digest_field(row, "source_sha256"),
                    "reference": digest_field(row["reference_sample"], "frame_sha256")}
        expected.update({side: digest_field(row["candidate_key"][case[side]], "export_sha256") for side in SIDES})
        require(case["files"].keys() == expected.keys(), f"Media roles changed for {pair_id}.")
        for role, digest in expected.items():
            file = (review_dir / text_field(case["files"], role)).resolve(strict=True)
            require(file.is_relative_to(review_dir) and hash_file(file) == digest, f"Review media changed for {pair_id} ({role}).")
    return audit, audit_digest, review, commitment, private, pairs


def seconds(value):
    return type(value) in (int, float) and 0 <= value < math.inf


def read_observations(paths, study_id, commitment, pairs, private, conditions):
    records, file_digests, seen = [], [], set()
    kinds = set()
    methods = {version: method for method, version in VERSIONS.items()}
    for path in paths:
        response, digest = read_json(path)
        require(type(response.get("version")) is int and response["version"] == 1 and response.get("study_id") == study_id and
                response.get("review_sha256") == commitment, f"{path}: response belongs to another review pack.")
        participant = text_field(response, "participant_id")
        kind = response.get("data_kind")
        require(kind in ("human", "synthetic"), f"{path}: declare human or synthetic observations.")
        kinds.add(kind)
        file_digests.append(digest)
        items = response.get("observations")
        require(isinstance(items, list), f"{path}: observations must be a list.")
        for item in items:
            require(isinstance(item, dict), f"{path}: invalid observation.")
            pair_id = text_field(item, "pair_id")
            require(pair_id in pairs and (participant, pair_id) not in seen, f"{path}: unknown or duplicate observation for {pair_id}.")
            seen.add((participant, pair_id))
            candidates = private[pair_id]["candidate_key"]
            order = {side: text_field(item, side) for side in SIDES}
            require(set(order.values()) == set(candidates), f"{path}: candidates do not match {pair_id}.")
            choice, follow_up = item.get("choice"), item.get("follow_up")
            if choice is None:
                require(all(item.get(key) is None for key in ("active_seconds", "left_usable", "right_usable", "follow_up")),
                        f"{path}: fill in the choice for the partially recorded {pair_id}.")
                continue
            require(isinstance(choice, str) and choice in OUTCOMES and seconds(item.get("active_seconds")) and
                    all(type(item.get(side + "_usable")) is bool for side in SIDES),
                    f"{path}: invalid preference, time or usability for {pair_id}.")
            medium = pairs[pair_id]["source_kind"]
            if follow_up is not None:
                require(isinstance(follow_up, dict), f"{path}: invalid follow-up for {pair_id}.")
                picked = text_field(follow_up, "candidate_id")
                elapsed, revisions = follow_up.get("elapsed_seconds"), follow_up.get("revisions")
                require(picked in candidates and follow_up.get("status") in ("approved", "crash", "abandoned", "timeout") and
                        seconds(elapsed) and elapsed <= conditions[medium]["edit_budget_seconds"] and
                        type(revisions) is int and revisions >= 0, f"{path}: invalid follow-up for {pair_id}.")
                follow_up = {"method": methods[candidates[picked]["fitter"]], "status": follow_up["status"],
                             "elapsed_seconds": elapsed, "revisions": revisions}
            records.append({"pair_id": pair_id, "participant": participant, "medium": medium,
                            "choice": choice, "active_seconds": item["active_seconds"], "follow_up": follow_up,
                            "method": {side: methods[candidates[order[side]]["fitter"]] for side in SIDES},
                            "usable": {side: item[side + "_usable"] for side in SIDES}})
    require(len(kinds) == 1, "Score human and synthetic observations separately.")
    records.sort(key=lambda row: (row["participant"], row["pair_id"]))
    return records, sorted(file_digests), kinds.pop()


def summarize_medium(rows, packed_count, private, conditions):
    pairs = pairwise([{"choice": row["choice"], "left_method": "A" if row["method"]["left"] == "enhanced" else "B"}
                      for row in rows])
    pairs["enhanced_wins"] = pairs.pop("A_wins")
    pairs["baseline_wins"] = pairs.pop("B_wins")
    pairs["enhanced_preference_share"] = pairs.pop("A_preference_share")
    usable = Counter(row["method"][side] for row in rows for side in SIDES if row["usable"][side])
    follow_up = {method: [] for method in METHODS}
    for row in rows:
        if item := row["follow_up"]:
            follow_up[item["method"]].append(item)
    edits = {}
    for method, items in follow_up.items():
        approved = [item for item in items if item["status"] == "approved"]
        edits[method] = {"started": len(items), "approved": len(approved),
                         "other_outcomes": dict(Counter(item["status"] for item in items if item["status"] != "approved")),
                         "approved_elapsed_seconds": distribution([item["elapsed_seconds"] for item in approved]),
                         "approved_revisions": distribution([item["revisions"] for item in approved]),
                         "unfinished_elapsed_seconds": [item["elapsed_seconds"] for item in items if item["status"] != "approved"]}
    pair_ids = {row["pair_id"] for row in rows}
    return {"packed_pairs": packed_count, "rated_pairs": len(pair_ids),
            "participants": len({row["participant"] for row in rows}),
            "recording_sessions": len({(private[key]["creator_id"], private[key]["session_id"]) for key in pair_ids}),
            "held_out_case_target": conditions["held_out_case_target"], "participant_target": conditions["participant_target"],
            "minimum_preference_share": conditions["minimum_preference_share"],
            "uncertainty_rule": conditions["uncertainty_rule"], "comparison": pairs,
            "active_seconds": distribution([row["active_seconds"] for row in rows]),
            "usability": {method: {"usable": usable[method], "reviewed": len(rows)} for method in METHODS},
            "edit_follow_up": edits}


def score_review(study, paths):
    audit, audit_digest, review, commitment, private, pairs = checked_review(study)
    conditions = audit["conditions"]
    rows, digests, kind = read_observations(paths, audit["study_id"], commitment, pairs, private, conditions)
    by_kind = defaultdict(list)
    for row in rows:
        by_kind[row["medium"]].append(row)
    return {"version": 1, "study_id": audit["study_id"], "review_sha256": commitment,
            "private_audit_sha256": audit_digest, "response_sha256": digests, "partition": review["partition"],
            "data_kind": kind, "observation_count": len(rows),
            "acceptance": "pending_uncertainty_analysis" if rows and kind == "human" and review["partition"] == "held_out" else "unmeasured",
            "media": {medium: summarize_medium(by_kind[medium], sum(pair["source_kind"] == medium for pair in pairs.values()),
                                               private, conditions[medium]) for medium in MEDIA}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="command", required=True)
    pack = modes.add_parser("pack", help="verify a study and copy exact media into a blinded review folder")
    pack.add_argument("manifest", type=Path)
    pack.add_argument("--partition", choices=("development", "held_out"), required=True)
    pack.add_argument("--out", type=Path, required=True, help="new study output directory")
    score = modes.add_parser("score", help="verify submitted observations and report descriptive metrics")
    score.add_argument("study", type=Path)
    score.add_argument("responses", type=Path, nargs="+")
    score.add_argument("--out", type=Path, required=True, help="new private report file")
    args = parser.parse_args()
    try:
        if args.command == "pack":
            count = pack_review(args.manifest.resolve(strict=True), args.out.resolve(), args.partition)
            print(f"Prepared {count} blinded pairs. Share only the review folder.")
        else:
            report = score_review(args.study.resolve(strict=True), args.responses)
            with args.out.open("xb") as output:
                output.write(json_bytes(report))
            print(f"Summarized {report['observation_count']} observations.")
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Match Look review: {error}\n")


if __name__ == "__main__":
    main()
