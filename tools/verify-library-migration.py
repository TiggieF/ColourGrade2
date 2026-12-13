"""Verify a packaged upgrade and rollback using a newly generated archived library."""

import argparse
from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import sys


DATABASE = "themegrade.sqlite3"
EXPECTATION = "replay-expectation.json"
EXECUTABLE = "Contents/MacOS/ThemeGrade"
COMMAND = Path(__file__).resolve().with_name("themegrade")


def sha256(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def run(command, log, environment, *, expected=None, rejection=None):
    with log.open("x") as output:
        result = subprocess.run(command, cwd=log.parent, env=environment, stdout=output, stderr=subprocess.STDOUT, timeout=120)
    text = log.read_text()
    passed = result.returncode == 0 and (expected is None or expected in text.splitlines())
    if rejection is not None:
        passed = result.returncode > 0 and rejection in text.splitlines()
    if not passed:
        raise ValueError(f"Unexpected result from {log.name} (exit {result.returncode}). See {log}")


def verify_package(app, catalogue, log):
    run([COMMAND, "verify-package", catalogue], log, {**os.environ, "THEMEGRADE_APP_BUNDLE": str(app)})


def library_records(root):
    database = (root / DATABASE).as_uri()
    with closing(sqlite3.connect(f"{database}?mode=ro", uri=True)) as db:
        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)] or db.execute("PRAGMA foreign_key_check").fetchone():
            raise ValueError(f"SQLite checks failed at {root}")
        schema, = db.execute("PRAGMA user_version").fetchone()
        objects = dict(db.execute("SELECT sha256, byte_length FROM blob_records"))
    return schema, objects


def database_digests(root):
    digests = {DATABASE: sha256(root / DATABASE)}
    journal = root / f"{DATABASE}-wal"
    if journal.exists() and journal.stat().st_size:
        digests[journal.name] = sha256(journal)
    return digests


def verify_objects(root, objects):
    for digest, length in objects.items():
        if not re.fullmatch("[0-9a-f]{64}", digest):
            raise ValueError(f"Invalid object digest in {root}")
        object_path = root / "objects/sha256" / digest[:2] / digest[2:4] / digest
        if object_path.is_symlink() or object_path.stat().st_size != length or sha256(object_path) != digest:
            raise ValueError(f"Object differs from its record: {object_path}")


def verify_backup(root, schema, objects):
    manifest = json.loads((root / "backup-manifest.json").read_bytes())
    backup_records = {item["sha256"]: item["byteLength"] for item in manifest["objects"]}
    if (manifest["format"] != "themegrade-library-backup-1"
            or manifest["databaseSchemaVersion"] != schema
            or manifest["databaseSHA256"] != sha256(root / DATABASE)
            or backup_records != objects or len(manifest["objects"]) != len(objects)
            or library_records(root) != (schema, objects)):
        raise ValueError(f"Published backup does not describe the original library: {root}")
    verify_objects(root, objects)
    return manifest["databaseSHA256"]


def verify_migration(archived, old_catalogue, candidate, new_catalogue, trial):
    if any(trial.iterdir()):
        raise ValueError(f"Expected an empty evidence directory: {trial}")
    verify_package(archived, old_catalogue, trial / "archived-package.log")
    verify_package(candidate, new_catalogue, trial / "candidate-package.log")
    home = trial / "home"
    temporary = trial / "tmp"
    home.mkdir()
    temporary.mkdir()
    environment = {"HOME": str(home), "TMPDIR": str(temporary), "PATH": "/usr/bin:/bin"}

    original = trial / "Archived Library"
    original.mkdir()
    run([archived / EXECUTABLE, "--verify-still-workflow", original], trial / "create-archived.log", environment)
    replay = json.loads((original / EXPECTATION).read_bytes())
    recipe = replay["recipe_sha256"]
    render = replay["render_sha256"]
    replay_line = f"Verified separate-process offline replay, recipe {recipe}, render {render}"
    run([archived / EXECUTABLE, "--verify-reopen", original], trial / "reopen-archived.log", environment,
        expected=replay_line)
    old_schema, objects = library_records(original)
    if old_schema < 1 or not objects:
        raise ValueError("The archived app did not create a versioned library with content objects")
    original_digests = database_digests(original)

    upgraded = trial / "Upgraded Library"
    shutil.copytree(original, upgraded)
    run([candidate / EXECUTABLE, "--verify-reopen", upgraded], trial / "upgrade.log", environment, expected=replay_line)
    new_schema, upgraded_objects = library_records(upgraded)
    declared_schema = json.loads((candidate / "Contents/Resources/NativeCapabilities.json").read_bytes())["databaseSchemaVersion"]
    if new_schema <= old_schema or declared_schema != new_schema or not objects.items() <= upgraded_objects.items():
        raise ValueError("The candidate did not upgrade to its declared schema with original object records")
    backups = sorted((upgraded / ".migration-backups").glob(f"schema-{old_schema}-*"))
    if len(backups) != 1:
        raise ValueError(f"Expected one backup of the original schema, found {len(backups)}")
    backup_digest = verify_backup(backups[0], old_schema, objects)

    restored = trial / "Restored Library"
    shutil.copytree(backups[0], restored)
    shutil.copy2(original / EXPECTATION, restored / EXPECTATION)
    run([archived / EXECUTABLE, "--verify-reopen", restored], trial / "restore.log", environment, expected=replay_line)
    if library_records(restored) != (old_schema, objects):
        raise ValueError("The archived app did not reopen its original schema and object records")

    upgraded_digests = database_digests(upgraded)
    run([archived / EXECUTABLE, "--verify-reopen", upgraded], trial / "reject-downgrade.log", environment,
        rejection=f"Verification failed: Database version {new_schema} requires a compatible app. This database was left unchanged.")
    if database_digests(upgraded) != upgraded_digests or database_digests(original) != original_digests:
        raise ValueError("The replay changed the archived or downgrade-rejected database bytes")
    verify_objects(original, objects)
    verify_objects(upgraded, objects)
    verify_objects(restored, objects)
    verify_package(archived, old_catalogue, trial / "archived-package-after.log")
    verify_package(candidate, new_catalogue, trial / "candidate-package-after.log")

    def package_evidence(app, catalogue):
        return {"build": json.loads((app / "Contents/Resources/BuildInfo.json").read_bytes()),
                "catalogueSHA256": sha256(catalogue)}

    return {"format": "themegrade-packaged-migration-1",
            "archived": package_evidence(archived, old_catalogue), "candidate": package_evidence(candidate, new_catalogue),
            "archivedSchema": old_schema, "candidateSchema": new_schema, "backupDatabaseSHA256": backup_digest,
            "verifiedOriginalObjectsPerLibrary": len(objects), "replay": replay,
            "downgradeDatabaseDigests": upgraded_digests}

def require_verification_modes(bundle):
    info = bundle / "Contents/Resources/BuildInfo.json"
    if info.is_file() and json.loads(info.read_bytes()).get("verificationModes") is False:
        raise ValueError(f"{bundle} is a public package without verification modes. "
                         "Build a development package with tools/themegrade package.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("archived", "archived_checksums", "candidate", "candidate_checksums", "evidence"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    trial = args.evidence.resolve(strict=True)
    require_verification_modes(args.archived)
    require_verification_modes(args.candidate)
    report = verify_migration(args.archived.resolve(strict=True), args.archived_checksums.resolve(strict=True),
                              args.candidate.resolve(strict=True), args.candidate_checksums.resolve(strict=True), trial)
    (trial / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, sqlite3.Error, subprocess.TimeoutExpired) as error:
        sys.exit(str(error))
