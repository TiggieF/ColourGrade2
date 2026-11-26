#!/usr/bin/env python3
"""Build and replay the synthetic P0 reference fixture catalogue."""
import argparse
import copy
import hashlib
import json
import math
import os
import platform
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
CASE_IDS = [f"TG-F{index:03d}" for index in range(1, 7)]
CAPABILITIES = {"strict_wire_v1", "rational_time_v1", "cpu_renderer_v1", "sqlite_grade_v1"}
OPERATIONS = {
    "inspect": {"validate_uuid", "validate_digest", "parse_time", "select_sample"},
    "render": {"render"},
    "sql_mutation": {"immutability"},
}


def command(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def file_digest(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def source_context(excluded):
    source_hash = hashlib.sha256()
    paths = command("git", "ls-files", "-co", "--exclude-standard", "-z").split("\0")
    for path in sorted(set(paths)):
        full_path = ROOT / path
        if path and full_path.is_file() and not full_path.is_relative_to(excluded):
            source_hash.update(path.encode() + b"\0" + bytes.fromhex(file_digest(full_path)))
    return {"commit": command("git", "rev-parse", "HEAD"), "tree": command("git", "rev-parse", "HEAD^{tree}"),
            "dirty": bool(command("git", "status", "--porcelain")), "worktree_sha256": source_hash.hexdigest()}


def generate_inputs(out):
    subprocess.run([sys.executable, ROOT / "fixtures/generate_fixture_inputs.py", "--out", out],
                   cwd=ROOT, check=True)
    manifest_file = out / "fixture-inputs.json"
    manifest = json.loads(manifest_file.read_bytes())
    for ref in manifest["artifacts"]:
        file = out / ref["relative_path"]
        if str(file.stat().st_size) != ref["byte_length"] or file_digest(file) != ref["sha256"]:
            raise ValueError(f"Fixture bytes do not match {ref['relative_path']}")

    catalogue_inputs = copy.deepcopy(manifest)
    for ref in catalogue_inputs["named_inputs"].values():
        if ref not in manifest["artifacts"]:
            raise ValueError("Named fixture lacks a verified artifact")
        ref["path"] = str(out / ref["relative_path"])
    recipes = {}
    for key in ("identity_recipe", "exposure_recipe"):
        recipes[key] = json.loads(Path(catalogue_inputs["named_inputs"][key]["path"]).read_bytes())
    exposure_rec709 = copy.deepcopy(recipes["exposure_recipe"])
    exposure_rec709["output_profile_id"] = "rec709_bt1886_zero_black_v1"
    recipes["exposure_rec709_recipe"] = exposure_rec709
    for key in ("nonmonotone_curve", "missing_saturation", "reordered_ops"):
        recipes[key] = copy.deepcopy(recipes["identity_recipe"])
    recipes["nonmonotone_curve"]["global_ops"][3]["params"]["y"] = [0, 0.5, 0.4, 0.75, 1]
    recipes["missing_saturation"]["global_ops"].pop()
    reordered = recipes["reordered_ops"]["global_ops"]
    reordered[0], reordered[2] = reordered[2], reordered[0]
    catalogue_inputs["recipes"] = recipes
    return catalogue_inputs, file_digest(manifest_file)


def pointer(value, path):
    if path == "":
        return value
    if not path.startswith("/"):
        raise ValueError("Fixture paths must be JSON pointers")
    for segment in path[1:].split("/"):
        key = segment.replace("~1", "/").replace("~0", "~")
        value = value[int(key)] if isinstance(value, list) else value[key]
    return value


def resolve(value, captures):
    if isinstance(value, list):
        return [resolve(item, captures) for item in value]
    if isinstance(value, dict):
        if value.keys() == {"capture", "path"}:
            return pointer(captures[value["capture"]], value["path"])
        return {key: resolve(item, captures) for key, item in value.items()}
    return value


def bind(binary, payload):
    sent = json.dumps(payload, allow_nan=False, sort_keys=True, separators=(",", ":"))
    result = subprocess.run([binary], input=sent, check=False, capture_output=True, text=True, timeout=30)
    if result.returncode != 0:
        raise RuntimeError(f"Binding exited {result.returncode}: {result.stderr.strip()}")
    return json.loads(result.stdout), sha256(sent.encode())


def check(assertion, captures):
    capture = captures[assertion["capture"]]
    path = assertion["path"]
    kind = assertion["kind"]
    if kind == "absent":
        try:
            pointer(capture, path)
        except (KeyError, IndexError):
            return {"kind": kind, "capture": assertion["capture"], "path": path, "pass": True}
        return {"kind": kind, "capture": assertion["capture"], "path": path, "pass": False}
    actual = pointer(capture, path)
    expected = resolve(assertion["expected"], captures)
    result = {"kind": kind, "capture": assertion["capture"], "path": assertion["path"],
              "actual": actual, "expected": expected}
    if kind == "numeric_abs_error":
        if assertion["channels"] != "rgba_repeated_rgb_alpha_1" or len(expected) != 3:
            raise ValueError("Invalid RGB oracle")
        rgba = [*expected, 1] * assertion["pixel_count"]
        errors = [abs(value - reference) for value, reference in zip(actual, rgba)]
        maximum = max(errors, default=None)
        result.update(max_abs_error=maximum, tolerance=assertion["tolerance"])
        result["pass"] = (len(actual) == len(rgba) and all(map(math.isfinite, errors))
                          and maximum is not None and maximum <= assertion["tolerance"])
    elif kind in {"equals", "error_code", "row_unchanged", "digest_equals", "count_equals"}:
        result["pass"] = type(actual) is type(expected) and actual == expected
    else:
        raise ValueError(f"Unbound assertion kind {kind}")
    return result


def replay(case, inputs, binary):
    captures = {"fixture": inputs}
    outcome = {"id": case["id"], "description": case["description"], "assertions": [], "steps": []}
    unavailable = set(case["required_capabilities"]) - CAPABILITIES
    if unavailable:
        return outcome | {"status": "skipped_with_reason", "reason": f"Unbound capabilities: {sorted(unavailable)}"}
    try:
        if not case["steps"] or not case["assertions"]:
            raise ValueError("Fixture requires steps and assertions")
        for step in case["steps"]:
            name = step["capture"]
            payload = resolve(step["payload"], captures)
            if name in captures or payload["operation"] not in OPERATIONS.get(step["action_type"], {}):
                raise ValueError(f"Invalid fixture binding for {name}")
            captures[name], payload_digest = bind(binary, payload)
            outcome["steps"].append({"capture": name, "payload_sha256": payload_digest})
        for assertion in case["assertions"]:
            outcome["assertions"].append(check(assertion, captures))
        outcome["status"] = "pass" if all(item["pass"] for item in outcome["assertions"]) else "fail"
    except (KeyError, TypeError, IndexError, ValueError, RuntimeError, OSError, subprocess.SubprocessError) as failure:
        outcome.update(status="fail", reason=str(failure))
    return outcome


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True, help="New evidence directory")
    parser.add_argument("--configuration", choices=("debug", "release"), default="release")
    args = parser.parse_args()
    out = args.out.resolve()
    context = source_context(out)
    out.mkdir(parents=True, exist_ok=False)
    catalogue = ROOT / "fixtures/cases.json"
    build = ["xcrun", "swift", "build", "-c", args.configuration, "--jobs", "4",
             "--product", "ReferenceFixtureBindings"]
    report = {"schema_version": "1.0.0", "scope": "synthetic TG-F001 to TG-F006",
              "source": context, "catalogue_sha256": file_digest(catalogue),
              "build": {"configuration": args.configuration, "command": build},
              "platform": {"os": platform.platform(), "macos": command("sw_vers", "-buildVersion"),
                           "hardware_model": command("sysctl", "-n", "hw.model"),
                           "cpu": command("sysctl", "-n", "machdep.cpu.brand_string")},
              "skipped_reason": None}
    try:
        cases = json.loads(catalogue.read_bytes())
        if cases["schema_version"] != "1.0.0" or [case["id"] for case in cases["cases"]] != CASE_IDS:
            raise ValueError("Missing, duplicate or unsupported P0 reference fixture cases")
        inputs, report["fixture_manifest_sha256"] = generate_inputs(out / "inputs")
        report["fixture_artifacts"] = inputs["artifacts"]
        report["build"].update(
            swift=command("xcrun", "swift", "--version"), clang=command("xcrun", "clang++", "--version"),
            sdk=command("xcrun", "--sdk", "macosx", "--show-sdk-version"),
            deployment_target=os.environ.get("MACOSX_DEPLOYMENT_TARGET"),
            package_manifest_sha256=file_digest(ROOT / "Package.swift"),
            dev_dependency_lock_sha256=file_digest(ROOT / "tools/dev-requirements.lock"),
            sqlite_sources_sha256={
                path: file_digest(ROOT / "vendor/CSQLite" / path)
                for path in ("sqlite3.c", "include/sqlite3.h", "include/sqlite3ext.h")
            },
            python=platform.python_version(),
        )
        with (out / "build.log").open("w") as build_log:
            subprocess.run(build, cwd=ROOT, stdout=build_log, stderr=subprocess.STDOUT, check=True)
        binary = Path(command(*build[:5], "--show-bin-path")) / "ReferenceFixtureBindings"
        if source_context(out)["worktree_sha256"] != context["worktree_sha256"]:
            raise ValueError("Worktree sources changed while building the fixture bindings")
        report["build"]["binary_sha256"] = file_digest(binary)
        report["versions"], _ = bind(binary, {"schema_version": "1.0.0", "operation": "versions", "input": {}})
        report["versions"].update(engine="tg-color-1", backend="cpu", provider=None)
        report["cases"] = [replay(case, inputs, binary) for case in cases["cases"]]
    except (KeyError, ValueError, RuntimeError, OSError, subprocess.SubprocessError) as failure:
        report["skipped_reason"] = str(failure)
        report["cases"] = [{"id": id, "status": "skipped_with_reason", "reason": str(failure)} for id in CASE_IDS]
    succeeded = all(case["status"] == "pass" for case in report["cases"])
    report["status"] = "pass" if succeeded else "fail"
    report_file = out / "report.json"
    report_file.write_text(json.dumps(report, indent=2, sort_keys=True, allow_nan=False) + "\n")
    print(report_file)
    return 0 if succeeded else 1


if __name__ == "__main__":
    sys.exit(main())
