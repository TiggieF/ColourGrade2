"""Pack blinded Match Look media or summarize observations against the frozen pack."""

import argparse
from collections import Counter, defaultdict
from contextlib import suppress
from hashlib import sha256
from hmac import digest as hmac_digest
import json
import math
from pathlib import Path
from secrets import token_hex
import shutil
from tempfile import TemporaryDirectory

from match_look import (MEDIA, STARTER_NAME, VERSIONS, digest_field, hash_file, prepare, read_json, require,
                        text_field, verify_editable_starter)
from match_look_statistics import analyze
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


def copy_starter(source, destination, binding, case):
    shutil.copytree(source, destination, symlinks=True)
    verify_editable_starter(destination, binding, case["source_sha256"], case["reference_sha256"])


def publish_directory(stage, destination):
    # Reserve the destination and replace only the empty directory created here.
    destination.mkdir()
    try:
        stage.rename(destination)
    except OSError:
        with suppress(OSError):
            destination.rmdir()
        raise


def reference_object(candidate, digest):
    library = Path(candidate["evidence_path"]).parent / "Library"
    return library / "objects" / "sha256" / digest[:2] / digest[2:4] / digest


def response_template(study_id, commitment, cases, participant=""):
    return {"version": 1, "study_id": study_id, "review_sha256": commitment, "data_kind": "human",
            "participant_id": participant,
            "observations": [{key: row[key] for key in ("pair_id", *SIDES)} |
                             {"choice": None, "active_seconds": None, "left_usable": None, "right_usable": None}
                             for row in cases]}


def write_presentations(review, roster, study_id, partition, conditions, cases):
    roster_data, _ = read_json(roster)
    seed = text_field(roster_data, "seed")
    participants = roster_data.get("participant_ids")
    require(isinstance(participants, list) and participants and
            all(isinstance(item, str) and item.strip() and item == item.strip() for item in participants),
            "The review roster needs a list of nonempty participant pseudonyms.")
    require(len(set(participants)) == len(participants), "The review roster contains duplicate pseudonyms.")

    def order_key(*identifiers):
        return sha256(json_bytes([seed, study_id, partition, *identifiers])).digest()

    by_reviewer = {participant: [] for participant in sorted(participants)}
    for pair in cases:
        pair_id = pair["pair_id"]
        ranked = sorted(by_reviewer, key=lambda participant: order_key("side", pair_id, participant))
        # Split uneven rosters between the two orders without a fixed odd seat.
        split = (len(ranked) + (order_key("odd", pair_id)[0] & 1)) // 2
        for index, participant in enumerate(ranked):
            order = SIDES if index < split else tuple(reversed(SIDES))
            files = {**pair["files"], **{side: pair["files"][assigned] for side, assigned in zip(SIDES, order)}}
            by_reviewer[participant].append({**pair, **{side: pair[assigned] for side, assigned in zip(SIDES, order)}, "files": files})

    presentations = {}
    for index, (participant, assigned) in enumerate(by_reviewer.items(), start=1):
        assigned.sort(key=lambda pair: order_key("trial", participant, pair["pair_id"]))
        path = Path("presentations") / f"reviewer-{index:04}"
        (review / path).mkdir(parents=True)
        document = json_bytes({"version": 1, "study_id": study_id, "partition": partition, "participant_id": participant,
                               "conditions": conditions, "trials": assigned})
        (review / path / "presentation.json").write_bytes(document)
        presentations[participant] = {"folder": path.as_posix(), "sha256": sha256(document).hexdigest()}
    return presentations


def pack_review(manifest, destination, partition, roster=None):
    require(partition in {"development", "held_out"}, "Choose a review partition.")
    with TemporaryDirectory(prefix=".match-look-", dir=destination.parent) as temporary:
        stage = Path(temporary) / "study"
        prepare(manifest, stage)
        audit, _ = read_json(stage / "private-audit.json")
        sheet, _ = read_json(stage / "comparison-sheet.json")
        by_pair = {row["pair_id"]: row for row in audit["pairs"] if row["partition"] == partition}
        unavailable = [row for row in audit["unavailable_cases"] if row["partition"] == partition]
        require(by_pair or unavailable, f"No enrolled cases in the {partition} partition.")
        review = stage / "review"
        review.mkdir()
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
                if starter := candidate.get("editable_starter"):
                    relative_starter = Path("private-starters") / pair[side] / STARTER_NAME
                    starter_destination = stage / relative_starter
                    starter_destination.parent.mkdir(parents=True)
                    copy_starter(Path(starter["path"]), starter_destination, starter, row)
                    starter["packed_path"] = relative_starter.as_posix()
            cases.append({**pair, "files": {role: (relative / name).as_posix() for role, name in names.items()},
                          "reference_time": row["reference_sample"]["time"]})
        audit["review_nonce"] = token_hex(32)
        if roster is not None:
            audit["presentations"] = write_presentations(review, roster, audit["study_id"], partition, sheet["conditions"], cases)
        review_manifest = {"version": 2, "study_id": audit["study_id"], "partition": partition,
                           "conditions": sheet["conditions"], "pairs": cases,
                           "private_plan_sha256": sha256(json_bytes(audit)).hexdigest()}
        document = json_bytes(review_manifest)
        commitment = sha256(document).hexdigest()
        (review / "review.json").write_bytes(document)
        if roster is None:
            (review / "responses-template.json").write_bytes(json_bytes(response_template(audit["study_id"], commitment, cases)))
        else:
            for participant, presentation in audit["presentations"].items():
                folder = review / presentation["folder"]
                assignment, _ = read_json(folder / "presentation.json")
                template = response_template(audit["study_id"], commitment, assignment["trials"], participant)
                template["presentation_sha256"] = presentation["sha256"]
                (folder / "responses-template.json").write_bytes(json_bytes(template))
        audit["review_pack"] = {"partition": partition, "review_sha256": commitment}
        (stage / "private-audit.json").write_bytes(json_bytes(audit))
        publish_directory(stage, destination)
    return len(cases)


def checked_review(study):
    audit, audit_digest = read_json(study / "private-audit.json")
    review_dir = (study / "review").resolve()
    review, commitment = read_json(review_dir / "review.json")
    frozen = audit["review_pack"]
    require(type(review.get("version")) is int and review["version"] in (1, 2) and review["study_id"] == audit["study_id"] and
            review["partition"] == frozen["partition"] and commitment == digest_field(frozen, "review_sha256"),
            "Review manifest does not match the frozen study.")
    if review["version"] == 2:
        plan = {key: value for key, value in audit.items() if key != "review_pack"}
        require(sha256(json_bytes(plan)).hexdigest() == digest_field(review, "private_plan_sha256"),
                "Private analysis plan or candidate mapping changed after the review was packed.")
    else:
        require(all("preference_analysis" not in rule for rule in audit["conditions"].values()),
                "Preference analysis must be frozen in a version 2 review pack.")
        require(not audit.get("unavailable_cases")
                and all("maximum_unavailable_fraction" not in rule for rule in audit["conditions"].values()),
                "Enrollment and technical exclusions must be frozen in a version 2 review pack.")
        require(not any("editable_starter" in candidate for row in audit["pairs"] for candidate in row["candidate_key"].values()),
                "Editable starter assignments must be frozen in a version 2 review pack.")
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


def first_pass_digest(response):
    items = [{key: value for key, value in item.items() if key != "follow_up"} for item in response["observations"]]
    return sha256(json_bytes({**response, "observations": items})).hexdigest()


def starter_receipt(nonce, commitment, first_pass, participant, pair_id, candidate_id, binding, budget):
    body = {"version": 1, "review_sha256": commitment, "first_pass_sha256": first_pass, "participant_id": participant,
            "pair_id": pair_id, "candidate_id": candidate_id, "starter_checksums_sha256": binding["checksums_sha256"],
            "edit_budget_seconds": budget}
    require(isinstance(nonce, str), "The review does not have a frozen starter authorization key.")
    key = bytes.fromhex(nonce)
    require(len(key) == 32, "The review starter authorization key is invalid.")
    return {**body, "authorization": hmac_digest(key, json_bytes(body), "sha256").hex()}


def read_observations(paths, study_id, commitment, pairs, private, conditions, presentations, nonce=None,
                      first_pass_only=False):
    records, file_digests, seen = [], [], set()
    kinds = set()
    methods = {version: method for method, version in VERSIONS.items()}
    for path in paths:
        response, digest = read_json(path)
        require(type(response.get("version")) is int and response["version"] == 1 and response.get("study_id") == study_id and
                response.get("review_sha256") == commitment, f"{path}: response belongs to another review pack.")
        participant = text_field(response, "participant_id")
        assignment = None
        if presentations is not None:
            assignment = presentations.get(participant)
            require(assignment is not None and response.get("presentation_sha256") == assignment[0],
                    f"{path}: response does not match a frozen presentation for {participant}.")
        kind = response.get("data_kind")
        require(kind in ("human", "synthetic"), f"{path}: declare human or synthetic observations.")
        kinds.add(kind)
        file_digests.append(digest)
        items = response.get("observations")
        require(isinstance(items, list) and all(isinstance(item, dict) for item in items),
                f"{path}: observations must be a list of objects.")
        first_pass = first_pass_digest(response)
        for item in items:
            pair_id = text_field(item, "pair_id")
            require(pair_id in pairs and (participant, pair_id) not in seen, f"{path}: unknown or duplicate observation for {pair_id}.")
            seen.add((participant, pair_id))
            candidates = private[pair_id]["candidate_key"]
            order = {side: text_field(item, side) for side in SIDES}
            require(set(order.values()) == set(candidates), f"{path}: candidates do not match {pair_id}.")
            if assignment is not None:
                require(order == assignment[1][pair_id], f"{path}: submitted sides differ from the frozen presentation for {pair_id}.")
            choice, follow_up = item.get("choice"), item.get("follow_up")
            require(not first_pass_only or follow_up is None, f"{path}: use the response captured before editing.")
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
                if starter := candidates[picked].get("editable_starter"):
                    expected = starter_receipt(nonce, commitment, first_pass, participant, pair_id, picked,
                                               starter, conditions[medium]["edit_budget_seconds"])
                    require(follow_up.get("starter_receipt") == expected,
                            f"{path}: editable follow-up is not bound to the frozen first pass and starter for {pair_id}.")
                follow_up = {"method": methods[candidates[picked]["fitter"]], "status": follow_up["status"],
                             "elapsed_seconds": elapsed, "revisions": revisions}
            records.append({"pair_id": pair_id, "participant": participant, "medium": medium,
                            "choice": choice, "active_seconds": item["active_seconds"], "follow_up": follow_up,
                            "method": {side: methods[candidates[order[side]]["fitter"]] for side in SIDES},
                            "usable": {side: item[side + "_usable"] for side in SIDES}})
    require(len(kinds) == 1, "Score human and synthetic observations separately.")
    records.sort(key=lambda row: (row["participant"], row["pair_id"]))
    return records, sorted(file_digests), kinds.pop()


def summarize_scenes(rows, medium_pair_ids, private, unavailable):
    packed = Counter(private[pair_id].get("scene_type") for pair_id in medium_pair_ids)
    failed = Counter(case.get("scene_type") for case in unavailable)
    rated = defaultdict(set)
    observations, neither, unusable = Counter(), Counter(), Counter()
    for row in rows:
        pair_id = row["pair_id"]
        scene = private[pair_id].get("scene_type")
        rated[scene].add(pair_id)
        observations[scene] += 1
        neither[scene] += row["choice"] == "neither"
        unusable.update((scene, row["method"][side]) for side in SIDES if not row["usable"][side])
    return [{"scene_type": scene, "enrolled_cases": packed[scene] + failed[scene], "unavailable_cases": failed[scene],
             "packed_pairs": packed[scene], "rated_pairs": len(rated[scene]),
             "observations": observations[scene], "neither": neither[scene],
             "unusable": {method: unusable[scene, method] for method in METHODS}}
            for scene in sorted(packed.keys() | failed.keys(), key=lambda name: name or "")]


def summarize_medium(rows, medium_pair_ids, private, conditions, holdout_unit, held_out_human, unavailable=()):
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
    enrolled = len(medium_pair_ids) + len(unavailable)
    limit = conditions.get("maximum_unavailable_fraction")
    fraction = len(unavailable) / enrolled if enrolled else None
    if not enrolled:
        coverage = "no_enrollment"
    elif not unavailable:
        coverage = "complete"
    elif limit is None:
        coverage = "missing_limit"
    else:
        coverage = "within_limit" if fraction <= limit else "above_limit"
    result = {"enrolled_cases": enrolled, "unavailable_cases": len(unavailable),
            "packed_pairs": len(medium_pair_ids), "rated_pairs": len(pair_ids),
            "unrated_pairs": len(medium_pair_ids) - len(pair_ids),
            "technical_coverage": {"status": coverage, "unavailable_fraction": fraction,
                                   "maximum_unavailable_fraction": limit},
            "participants": len({row["participant"] for row in rows}),
            "recording_sessions": len({(private[key]["creator_id"], private[key]["session_id"]) for key in pair_ids}),
            "held_out_case_target": conditions["held_out_case_target"], "participant_target": conditions["participant_target"],
            "minimum_preference_share": conditions["minimum_preference_share"],
            "uncertainty_rule": conditions["uncertainty_rule"], "comparison": pairs,
            "active_seconds": distribution([row["active_seconds"] for row in rows]),
            "usability": {method: {"usable": usable[method], "reviewed": len(rows)} for method in METHODS},
            "edit_follow_up": edits, "scene_outcomes": summarize_scenes(rows, medium_pair_ids, private, unavailable)}
    if "preference_analysis" in conditions:
        analysis = analyze(rows, private, conditions, holdout_unit, held_out_human)
        if held_out_human and coverage in ("missing_limit", "above_limit"):
            analysis["preference_criterion"] = "insufficient_technical_coverage"
        result["preference_analysis"] = analysis
    return result


def verified_presentations(study, audit, review, pairs):
    if "presentations" not in audit:
        return None
    require(review["version"] == 2, "Counterbalanced orders need a version 2 review pack.")
    presentations = {}
    review_dir = (study / "review").resolve()
    for participant, info in audit["presentations"].items():
        path = (review_dir / info["folder"] / "presentation.json").resolve(strict=True)
        require(path.is_relative_to(review_dir), f"Frozen presentation is outside the review pack for {participant}.")
        document, digest = read_json(path)
        require(digest == digest_field(info, "sha256") and document["participant_id"] == participant,
                f"Frozen presentation changed for {participant}.")
        order = {trial["pair_id"]: {side: trial[side] for side in SIDES} for trial in document["trials"]}
        require(order.keys() == pairs.keys(), f"Frozen presentation has different pairs for {participant}.")
        presentations[participant] = digest, order
    return presentations


def prepare_follow_up(study, response_path, pair_id, candidate_id, destination):
    audit, _, review, commitment, private, pairs = checked_review(study)
    require(not destination.resolve().is_relative_to((study / "review").resolve()),
            "Keep editable follow-up artifacts outside the first-pass review folder.")
    presentations = verified_presentations(study, audit, review, pairs)
    rows, file_digests, kind = read_observations([response_path], audit["study_id"], commitment, pairs, private,
                                                 audit["conditions"], presentations, first_pass_only=True)
    require(kind == "human" or review["partition"] == "development",
            "An editable held-out follow-up requires a human first-pass response.")
    row = next((item for item in rows if item["pair_id"] == pair_id), None)
    require(row is not None, "Complete the frozen first-pass judgment for the selected pair.")
    case = private[pair_id]
    candidate = case["candidate_key"].get(candidate_id)
    require(candidate is not None and "editable_starter" in candidate,
            "The selected candidate has no editable starter in this review.")
    binding = candidate["editable_starter"]
    packed_root = (study / "private-starters").resolve(strict=True)
    source = study / text_field(binding, "packed_path")
    require(source.resolve(strict=True).is_relative_to(packed_root), "The editable starter is outside the private pack.")
    response, digest = read_json(response_path)
    require(file_digests == [digest], "The first-pass response changed while preparing the follow-up.")
    receipt = starter_receipt(audit.get("review_nonce"), commitment, first_pass_digest(response), row["participant"], pair_id,
                              candidate_id, binding, audit["conditions"][row["medium"]]["edit_budget_seconds"])
    with TemporaryDirectory(prefix=".match-look-follow-up-", dir=destination.parent) as temporary:
        stage = Path(temporary) / "follow-up"
        stage.mkdir()
        copy_starter(source, stage / STARTER_NAME, binding, case)
        (stage / "starter-receipt.json").write_bytes(json_bytes(receipt))
        publish_directory(stage, destination)


def score_review(study, paths):
    audit, audit_digest, review, commitment, private, pairs = checked_review(study)
    conditions = audit["conditions"]
    unavailable = [row for row in audit.get("unavailable_cases", []) if row["partition"] == review["partition"]]
    presentations = verified_presentations(study, audit, review, pairs)
    if paths:
        rows, digests, kind = read_observations(paths, audit["study_id"], commitment, pairs, private, conditions,
                                               presentations, nonce=audit.get("review_nonce"))
    else:
        require(not pairs and unavailable, "Response files are required for a study with reviewable pairs.")
        rows, digests, kind = [], [], None
    by_kind = defaultdict(list)
    for row in rows:
        by_kind[row["medium"]].append(row)
    held_out_human = bool(rows) and kind == "human" and review["partition"] == "held_out"
    media = {medium: summarize_medium(by_kind[medium], {key for key, pair in pairs.items() if pair["source_kind"] == medium},
                                     private, conditions[medium], audit["holdout_unit"], held_out_human,
                                     [row for row in unavailable if row["source_kind"] == medium])
             for medium in MEDIA}
    acceptance = "unmeasured"
    if held_out_human:
        if any(result["technical_coverage"]["status"] in ("missing_limit", "above_limit") for result in media.values()):
            acceptance = "pending_technical_coverage"
        elif any("preference_analysis" in rule for rule in conditions.values()):
            acceptance = "pending_customer_acceptance"
        else:
            acceptance = "pending_uncertainty_analysis"
    return {"version": 1, "study_id": audit["study_id"], "review_sha256": commitment,
            "private_audit_sha256": audit_digest, "response_sha256": digests, "partition": review["partition"],
            "data_kind": kind, "observation_count": len(rows), "evaluation_build": audit.get("evaluation_build"),
            "acceptance": acceptance, "counterbalanced_roster_size": len(presentations) if presentations is not None else None,
            "unavailable_cases": unavailable, "media": media}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="command", required=True)
    pack = modes.add_parser("pack", help="verify a study and copy exact media into a blinded review folder")
    pack.add_argument("manifest", type=Path)
    pack.add_argument("--partition", choices=("development", "held_out"), required=True)
    pack.add_argument("--out", type=Path, required=True, help="new study output directory")
    pack.add_argument("--roster", type=Path, help="freeze counterbalanced trial orders using a seed and participant pseudonyms")
    follow_up = modes.add_parser("prepare-follow-up", help="deliver one editable candidate after verifying the first pass")
    follow_up.add_argument("study", type=Path)
    follow_up.add_argument("first_pass", type=Path)
    follow_up.add_argument("--pair-id", required=True)
    follow_up.add_argument("--candidate-id", required=True)
    follow_up.add_argument("--out", type=Path, required=True, help="new follow-up folder outside the first-pass review")
    score = modes.add_parser("score", help="verify submitted observations and report descriptive metrics")
    score.add_argument("study", type=Path)
    score.add_argument("responses", type=Path, nargs="*", help="response files for reviewable pairs")
    score.add_argument("--out", type=Path, required=True, help="new private report file")
    args = parser.parse_args()
    try:
        if args.command == "pack":
            count = pack_review(args.manifest.resolve(strict=True), args.out.resolve(), args.partition, args.roster)
            if not count:
                details = "No cases are ready for review. Score enrollment without response files."
            elif args.roster:
                details = "Use the shared media and each reviewer's assigned presentation."
            else:
                details = "Share only the review folder."
            print(f"Prepared {count} blinded pairs. {details}")
        elif args.command == "prepare-follow-up":
            prepare_follow_up(args.study.resolve(strict=True), args.first_pass, args.pair_id, args.candidate_id,
                              args.out.resolve())
            print("Prepared the assigned editable starter and its receipt.")
        else:
            report = score_review(args.study.resolve(strict=True), args.responses)
            with args.out.open("xb") as output:
                output.write(json_bytes(report))
            print(f"Summarized {report['observation_count']} observations.")
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Match Look review: {error}\n")


if __name__ == "__main__":
    main()
