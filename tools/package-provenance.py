"""Inventory ThemeGrade development package inputs and verify packaged bytes."""
import argparse
import base64
import csv
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import email
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys
import tarfile
import tempfile
from urllib.parse import quote
from uuid import NAMESPACE_URL, uuid5
import zipfile


MANIFEST_PATH = "Contents/Resources/third_party_manifest.json"
MAIN_EXECUTABLE = "Contents/MacOS/ThemeGrade"
CAPABILITY_PATH = "Contents/Resources/NativeCapabilities.json"
ANALYSIS_HOST = "Contents/XPCServices/AnalysisHost.xpc"
ANALYSIS_RESOURCES = f"{ANALYSIS_HOST}/Contents/Resources"
ANALYSIS_EXECUTABLE = f"{ANALYSIS_HOST}/Contents/MacOS/AnalysisHost"
ANALYSIS_PYTHON = f"{ANALYSIS_RESOURCES}/Python/bin/python3.11"
ANALYSIS_DEPENDENCIES = f"{ANALYSIS_RESOURCES}/AnalysisDependencies"
WORKER_PACKAGE_PATH = f"{ANALYSIS_RESOURCES}/Analysis/themegrade_worker"
WORKER_SOURCE_PATH = "services/analysis/themegrade_worker"
MANIFEST_EXCLUSIONS = {MANIFEST_PATH, MAIN_EXECUTABLE, "Contents/_CodeSignature",
                       "Contents/_CodeSignature/CodeResources"}
MACH_O_MAGIC = {bytes.fromhex(value) for value in (
    "feedface", "cefaedfe", "feedfacf", "cffaedfe", "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
)}
CODESIGN = "/usr/bin/codesign"


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def json_bytes(value):
    return (json.dumps(value, indent=2, sort_keys=True) + "\n").encode("utf-8")


def write_bytes(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temporary:
        pending = Path(temporary.name)
    try:
        pending.write_bytes(data)
        pending.chmod(0o644)
        pending.replace(path)
    finally:
        pending.unlink(missing_ok=True)


def inventory(root, excluded=()):
    if root.is_symlink() or not (root / "Contents").is_dir():
        raise ValueError(f"Expected an app bundle: {root}")
    root = root.resolve()
    files = {}
    for path in sorted(root.rglob("*")):
        relative = path.relative_to(root).as_posix()
        if relative in excluded:
            continue
        info = path.lstat()
        mode = stat.S_IMODE(info.st_mode)
        if stat.S_ISLNK(info.st_mode):
            target = os.readlink(path)
            if Path(target).is_absolute() or not path.resolve(strict=True).is_relative_to(root):
                raise ValueError(f"Symlink leaves the bundle: {relative}")
            files[relative] = {"kind": "symlink", "target": target}
        elif stat.S_ISREG(info.st_mode):
            files[relative] = {"kind": "file", "mode": mode, "bytes": info.st_size,
                               "sha256": sha256(path)}
        elif stat.S_ISDIR(info.st_mode):
            files[relative] = {"kind": "directory", "mode": mode}
        else:
            raise ValueError(f"Unexpected file type: {relative}")
    return files


def compare_files(actual, expected):
    changes = []
    for label, names in (
        ("added", actual.keys() - expected.keys()),
        ("missing", expected.keys() - actual.keys()),
        ("changed", {name for name in actual.keys() & expected.keys() if actual[name] != expected[name]}),
    ):
        changes.extend(f"{label}: {name}" for name in sorted(names))
    if changes:
        raise ValueError("Bundle checksum mismatch:\n" + "\n".join(changes[:10]))


def write_checksums(app, destination):
    write_bytes(destination, json_bytes({"format": "themegrade-package-checksums-1",
                                         "files": inventory(app)}))


def verify_checksums(app, catalog):
    document = catalog.read_bytes()
    expected = json.loads(document)
    if expected["format"] != "themegrade-package-checksums-1":
        raise ValueError("Unsupported package checksum format")
    compare_files(inventory(app), expected["files"])
    return expected["files"], hashlib.sha256(document).hexdigest()


def tool_output(*arguments):
    return subprocess.check_output(arguments, text=True).strip()


def sqlite_inputs(root, pin):
    archive = root / ".build/downloads" / pin["archive"]
    actual_digest = sha256(archive)
    if actual_digest != pin["sha256"]:
        raise ValueError("Retained SQLite archive does not match the bootstrap pin")
    directory = archive.stem
    sources = {}
    with zipfile.ZipFile(archive) as zipped:
        for relative in ("sqlite3.c", "include/sqlite3.h", "include/sqlite3ext.h"):
            path = root / "vendor/CSQLite" / relative
            member = f"{directory}/{path.name}"
            digest = hashlib.sha256(zipped.read(member)).hexdigest()
            if digest != sha256(path):
                raise ValueError(f"SQLite build input differs from its archive member: {relative}")
            sources[f"vendor/CSQLite/{relative}"] = {"archiveMember": member, "sha256": digest}
    header = (root / "vendor/CSQLite/include/sqlite3.h").read_text()
    version = re.search(r'^#define SQLITE_VERSION +"([^"]+)"', header, re.MULTILINE)[1]
    source_id = re.search(r'^#define SQLITE_SOURCE_ID +"([^"]+)"', header, re.MULTILINE)[1]
    if version != pin["version"] or source_id != pin["sourceID"]:
        raise ValueError("SQLite version or source ID differs from the packaging pin")
    return {"url": pin["url"], "sha256": actual_digest, "status": "verified-retained-archive",
            "files": sources}


def cpython_archive(root, pin, *, download=False):
    path = root / ".build/downloads" / pin["archive"]
    if not path.is_file() and download:
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temporary:
            pending = Path(temporary.name)
        try:
            subprocess.run(["curl", "--fail", "--location", "--silent", "--show-error",
                            "--output", str(pending), pin["url"]], check=True)
            if sha256(pending) != pin["sha256"]:
                raise ValueError("Downloaded CPython archive differs from the pinned SHA-256")
            pending.replace(path)
        finally:
            pending.unlink(missing_ok=True)
    if not path.is_file():
        raise ValueError("Pinned CPython archive is missing. Run tools/bootstrap.")
    if sha256(path) != pin["sha256"]:
        raise ValueError("Retained CPython archive differs from the pinned SHA-256")
    return path


def locked_distributions(lock):
    packages = {}
    for line in lock.read_text().splitlines():
        match = re.fullmatch(r"([a-z][a-z0-9-]*)==([0-9.]+) \\", line)
        if match:
            name, version = match.groups()
            entry = {"version": version, "allowedArchiveSHA256": []}
            packages[name] = entry
        elif line.lstrip().startswith("--hash=sha256:"):
            entry["allowedArchiveSHA256"].append(line.split("sha256:", 1)[1].split()[0])
    return packages


def wheel_evidence(dependencies, name, pin, lock, downloads):
    distribution = pin["distribution"]
    dist_info = f"{distribution.replace('-', '_')}-{pin['version']}.dist-info"
    metadata = dependencies / dist_info
    entry = lock[distribution]
    if (entry["version"] != pin["version"] or pin["sha256"] not in entry["allowedArchiveSHA256"]
            or f"Tag: {pin['tag']}" not in (metadata / "WHEEL").read_text().splitlines()):
        raise ValueError(f"Staged wheel does not match the platform lock for {distribution}")
    ignored = {f"{dist_info}/{name}" for name in ("INSTALLER", "REQUESTED", "RECORD")}
    recorded = []
    with (metadata / "RECORD").open(newline="") as record:
        for relative, digest, length in csv.reader(record):
            path = Path(relative)
            if path.parts[0] not in (name, dist_info) or relative in ignored:
                continue
            if not digest.startswith("sha256=") or ".." in path.parts:
                raise ValueError(f"Invalid wheel record for {relative}")
            file = dependencies / path
            encoded = base64.urlsafe_b64encode(bytes.fromhex(sha256(file))).decode().rstrip("=")
            if encoded != digest.removeprefix("sha256=") or file.stat().st_size != int(length):
                raise ValueError(f"Wheel file differs from RECORD: {relative}")
            recorded.append([relative, digest, length])
    record_bytes = json.dumps(sorted(recorded), separators=(",", ":")).encode()
    record_digest = hashlib.sha256(record_bytes).hexdigest()
    if record_digest != pin["wheelRecordSHA256"]:
        raise ValueError(f"Wheel RECORD differs from the extracted archive pin for {distribution}")
    staged = {path.relative_to(dependencies).as_posix()
              for directory in (dependencies / name, metadata)
              for path in directory.rglob("*") if path.is_file() or path.is_symlink()}
    if staged - {row[0] for row in recorded} - ignored:
        raise ValueError(f"Unexpected files in staged wheel: {distribution}")

    archive = downloads / pin["url"].split("/")[-1]
    evidence = {"url": pin["url"], "sha256": pin["sha256"], "wheelTag": pin["tag"],
                "extractedWheelRecordSHA256": record_digest,
                "status": "cached-archive-hash-and-verified-wheel-record"}
    if archive.is_file():
        if sha256(archive) != pin["sha256"]:
            raise ValueError(f"Retained wheel archive does not match the lock for {distribution}")
        evidence["status"] = "verified-retained-archive-and-wheel-record"
    return evidence, dist_info


def remove_local_bytecode(dependencies):
    # Some wheels contain bytecode files in RECORD. Preserve these archive members.
    archive_paths = set()
    for record in dependencies.glob("*.dist-info/RECORD"):
        with record.open(newline="") as stream:
            archive_paths.update(row[0] for row in csv.reader(stream))
    for cache in sorted(dependencies.rglob("__pycache__")):
        if cache.is_symlink() or not cache.is_dir():
            continue
        for path in cache.glob("*.pyc"):
            if path.relative_to(dependencies).as_posix() not in archive_paths:
                path.unlink()
        if not any(cache.iterdir()):
            cache.rmdir()


def license_paths(files, prefix):
    return [name for name, item in files.items()
            if name.startswith(prefix + "/") and item["kind"] == "file"
            and (Path(name).name.lower().startswith(("license", "copying", "notice"))
                 or "/licenses/" in name.lower())]


def linked_libraries(app, path):
    output = tool_output("/usr/bin/otool", "-arch", "arm64", "-L", str(app / path))
    # A dylib's own install name precedes its dependency load commands.
    first_load = 2 if path.endswith(".dylib") else 1
    return [line.strip() for line in output.splitlines()[first_load:]]


def strict_native_signature(path):
    result = subprocess.run([CODESIGN, "--verify", "--strict", "--all-architectures", str(path)],
                            check=False, capture_output=True)
    return result.returncode == 0


def sign_missing_leaf_signatures(app, files, verified_wheels):
    roots = tuple(f"{ANALYSIS_DEPENDENCIES}/{name}/" for name in verified_wheels)
    entry_points = {MAIN_EXECUTABLE, ANALYSIS_EXECUTABLE, ANALYSIS_PYTHON}
    changed = {}
    for relative in sorted(set(mach_o_files(app, files)) - entry_points):
        path = app / relative
        if strict_native_signature(path):
            continue
        if not relative.startswith(roots):
            raise ValueError(f"Invalid native signature outside a verified wheel: {relative}")
        subprocess.run([CODESIGN, "--force", "--sign", "-", str(path)], check=True)
        if not strict_native_signature(path):
            raise ValueError(f"Strict native signature verification failed after signing: {relative}")
        changed[relative] = {"inputSHA256": files[relative]["sha256"], "packagedSHA256": sha256(path)}
    return changed


def seal_analysis_host(app, root):
    entitlements = root / "apps/macos/AnalysisHost"
    for relative, profile in ((ANALYSIS_PYTHON, "Python.entitlements"),
                              (ANALYSIS_HOST, "AnalysisHost.entitlements")):
        path = app / relative
        subprocess.run([CODESIGN, "--force", "--sign", "-", "--entitlements", str(entitlements / profile),
                        str(path)], check=True)
        if not strict_native_signature(path):
            raise ValueError(f"Strict nested signature verification failed: {relative}")


def component(category, role, owner, upstream, version, paths, license_id, notices,
              provenance, pending, patches=()):
    return {"category": category, "role": role, "upstreamOwner": owner, "upstreamURL": upstream,
            "version": version, "bundlePaths": paths, "licence": license_id, "licencePaths": notices,
            "architecture": "arm64" if category in {"application", "worker", "native", "python"} else "not-applicable",
            "patches": list(patches), "verification": "tools/themegrade verify-package",
            "redistribution": {"status": "pending", "reason": pending}, "provenance": provenance}


def embedded_manifest(app, root, runtime, configuration, tracking):
    pins = json.loads((root / "tools/package-dependencies.json").read_bytes())
    resources = "Contents/Resources"
    python = f"{ANALYSIS_RESOURCES}/Python"
    sample = f"{resources}/Fixtures/tagged_srgb_2x2.png"
    build = json.loads((app / resources / "BuildInfo.json").read_bytes())
    capabilities_file = f"{resources}/NativeCapabilities.json"
    capabilities = json.loads((app / capabilities_file).read_bytes())
    if (capabilities["buildID"] != build["buildID"] or capabilities["commit"] != build["commit"]
            or sha256(app / MAIN_EXECUTABLE) != build["buildID"]):
        raise ValueError("Capability snapshot differs from the staged native build")

    downloads = root / ".build/downloads"
    archive = sqlite_inputs(root, pins["sqlite"])
    symbols = set(tool_output("/usr/bin/nm", "-gjU", str(app / MAIN_EXECUTABLE)).splitlines())
    if not {"_sqlite3_open_v2", "_sqlite3_libversion"} <= symbols:
        raise ValueError("The staged app lacks the pinned coordinator SQLite symbols")
    if pins["sqlite"]["sourceID"].encode() not in (app / MAIN_EXECUTABLE).read_bytes():
        raise ValueError("The staged app lacks the pinned coordinator SQLite source ID")

    if not tracking and ((app / ANALYSIS_DEPENDENCIES / "cv2").exists()
                         or any((app / ANALYSIS_DEPENDENCIES).glob("opencv_python*.dist-info"))):
        raise ValueError("OpenCV was staged for the core packaging profile")
    lock = locked_distributions(root / "tools/dev-requirements.lock")
    installed_wheels = ("numpy", "cv2") if tracking else ("numpy",)
    wheel_inputs = {
        name: wheel_evidence(app / ANALYSIS_DEPENDENCIES, name, pins["wheels"][name], lock, downloads)
        for name in installed_wheels
    }
    # Verify pristine wheel bytes before sealing the nested helper and inventorying the signed package.
    leaf_signing = sign_missing_leaf_signatures(app, inventory(app, MANIFEST_EXCLUSIONS), wheel_inputs)
    seal_analysis_host(app, root)
    files = inventory(app, MANIFEST_EXCLUSIONS)

    project_notice = "Project owner release terms are pending."
    first_party = {"sourceCommit": build["commit"], "sourceTreeDirty": build["sourceTreeDirty"]}
    parts = {
        "themegrade": component("application", "Native application and renderer", "ThemeGrade",
                                "repository:apps/macos/ThemeGrade", build["commit"],
                                [MAIN_EXECUTABLE, "Contents/Info.plist", f"{resources}/BuildInfo.json",
                                 capabilities_file], "pending", [], first_party, project_notice),
        "analysis-host": component("worker", "Sandboxed XPC bridge for Python analysis", "ThemeGrade",
                                   "repository:apps/macos/AnalysisHost", build["commit"],
                                   [ANALYSIS_EXECUTABLE, f"{ANALYSIS_HOST}/Contents/Info.plist"],
                                   "pending", [], first_party, project_notice),
        "themegrade-worker": component("worker", "Bundled analysis worker source", "ThemeGrade",
                                       "repository:services/analysis/themegrade_worker", build["workerVersion"],
                                       [WORKER_PACKAGE_PATH], "pending", [],
                                       first_party, project_notice),
        "sqlite": component("native", "SQLite statically linked into the native coordinator", "SQLite project",
                            "https://sqlite.org/", pins["sqlite"]["version"], [MAIN_EXECUTABLE],
                            "SQLite public domain dedication", [f"{resources}/Notices/SQLite.txt"],
                            {"archive": archive, "sourceID": pins["sqlite"]["sourceID"],
                             "linkedSymbolCheck": "sqlite3_open_v2, sqlite3_libversion",
                             "hostBinaryInputs": "Package.swift CSQLite target"},
                            "Release verification of the pinned SQLite build is pending."),
        "tagged-srgb-sample": component("sample-media", "Synthetic sRGB onboarding image", "ThemeGrade",
                                       "repository:fixtures/generate_fixture_inputs.py", "tg-fixture-generator-1",
                                       [sample], "pending", [],
                                       {**first_party, "acquisition": "Generated locally from literal RGB pixels",
                                        "generatorSHA256": sha256(root / "fixtures/generate_fixture_inputs.py"),
                                        "namedInput": "source_b", "sha256": files[sample]["sha256"]},
                                       "Owner permission for redistributing the generated sample is pending."),
    }

    python_pin = pins["cpython"]
    runtime_bin = runtime / "bin/python3.11"
    runtime_library = "lib/libpython3.11.dylib"
    if sha256(runtime_bin) != python_pin["archiveExecutableSHA256"]:
        raise ValueError("Staged CPython executable differs from the pinned archive member")
    library_digest = sha256(runtime / runtime_library)
    if (library_digest != python_pin["archiveLibrarySHA256"]
            or files[f"{python}/{runtime_library}"]["sha256"] != library_digest):
        raise ValueError("Staged or bundled CPython library differs from the pinned archive member")
    runtime_probe = tool_output(str(runtime_bin), "-I", "-B", "-c",
                                "import json, platform, pyexpat, sqlite3, ssl, sys, zlib; "
                                "print(json.dumps(dict(version=platform.python_version(), build=sys.version, "
                                "machine=platform.machine(), sqlite=sqlite3.sqlite_version, "
                                "openssl=ssl.OPENSSL_VERSION, expat=pyexpat.EXPAT_VERSION, "
                                "zlib=zlib.ZLIB_RUNTIME_VERSION)))")
    observed = json.loads(runtime_probe)
    if observed["version"] != python_pin["version"] or observed["machine"] != "arm64":
        raise ValueError("Local CPython version or architecture differs from the packaging pin")
    parts["cpython"] = component(
        "python", "Relocatable runtime staged from the verified upstream archive", "Python Software Foundation / Astral",
        "https://github.com/astral-sh/python-build-standalone", python_pin["version"], [python],
        "PSF-2.0 with additional component terms", license_paths(files, python),
        {"revision": python_pin["revision"],
         "archive": {"url": python_pin["url"], "sha256": sha256(cpython_archive(root, python_pin)),
                     "status": "verified-retained-archive"},
         "archiveExecutableSHA256": sha256(runtime_bin), "archiveLibrarySHA256": library_digest,
         "packagedExecutableSHA256": files[ANALYSIS_PYTHON]["sha256"], "localRuntime": observed,
         "sourceURL": f"https://github.com/python/cpython/tree/v{python_pin['version']}"},
        "Full runtime component terms are pending.",
        ["bytecode cache removal", "ad-hoc signing of python3.11 with inherited sandbox entitlements"])
    std_site = app / python / "lib/python3.11/site-packages"
    for dist in sorted(std_site.glob("*.dist-info")):
        metadata = email.message_from_bytes((dist / "METADATA").read_bytes())
        name = metadata["Name"]
        paths = [f"{python}/lib/python3.11/site-packages/{dist.name}",
                 f"{python}/lib/python3.11/site-packages/{name}"]
        parts[f"cpython-{name}"] = component(
            "python", "Installer tooling present in the copied CPython runtime", "Python Packaging Authority",
            f"https://pypi.org/project/{name}/", metadata["Version"], paths,
            metadata.get("License-Expression", "pending"), license_paths(files, paths[0]),
            {"parentComponent": "cpython"}, "Review of bundled installer and vendored components is pending.")

    for name, (evidence, dist_info) in wheel_inputs.items():
        pin = pins["wheels"][name]
        paths = [f"{ANALYSIS_DEPENDENCIES}/{name}", f"{ANALYSIS_DEPENDENCIES}/{dist_info}"]
        notices = [notice for path in paths for notice in license_paths(files, path)]
        if name == "numpy":
            upstream = "https://github.com/numpy/numpy"
            owner, role = "NumPy developers", "Core numerical routines"
            license_id = "BSD-3-Clause with embedded library terms"
            pending = "Review of the bundled OpenBLAS and compiler runtime terms is pending."
        else:
            upstream = "https://github.com/opencv/opencv-python"
            owner, role = "opencv-python maintainers / OpenCV team", "Optional Farneback tracking profile"
            license_id = "MIT packaging and Apache-2.0 OpenCV with third-party terms"
            pending = "Review of the bundled FFmpeg build, codec libraries and other wheel components is pending."
        parts[pin["distribution"]] = component(
            "python", role, owner, upstream, pin["version"], paths, license_id, notices,
            {"archive": evidence}, pending)

    for part in parts.values():
        for path in part["bundlePaths"] + part["licencePaths"]:
            if path != MAIN_EXECUTABLE and path not in files:
                raise ValueError(f"Declared package path missing from staged inventory: {path}")
    mach_o = [MAIN_EXECUTABLE, *mach_o_files(app, files)]
    native_loads = {path: linked_libraries(app, path) for path in mach_o}
    return {
        "format": "themegrade-development-package-1",
        "profile": "development-tracking" if tracking else "development-core",
        "generatedUTC": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "target": {"architecture": "arm64", "minimumMacOS": os.environ["MACOSX_DEPLOYMENT_TARGET"]},
        "toolchain": {"configuration": configuration, "Xcode": tool_output("xcodebuild", "-version"),
                      "Swift": tool_output("xcrun", "swiftc", "--version"),
                      "Clang": tool_output("xcrun", "clang", "--version"),
                      "macOSSDK": tool_output("xcrun", "--sdk", "macosx", "--show-sdk-version"),
                      "buildOS": tool_output("sw_vers"),
                      "swiftPackageManifestSHA256": sha256(root / "Package.swift"),
                      "developmentLockSHA256": sha256(root / "tools/dev-requirements.lock")},
        "signing": {"type": "ad-hoc-development",
                    "nativeLeafSigning": leaf_signing,
                    "analysisHostEntitlementsSHA256": sha256(root / "apps/macos/AnalysisHost/AnalysisHost.entitlements"),
                    "pythonEntitlementsSHA256": sha256(root / "apps/macos/AnalysisHost/Python.entitlements")},
        "build": build,
        "capabilities": {"path": capabilities_file, "schemaVersions": capabilities["schemaVersions"],
                         "databaseSchemaVersion": capabilities["databaseSchemaVersion"],
                         "engineVersions": capabilities["engineVersions"],
                         "trackingPayloadStaged": tracking, "workerRuntimeProbe": "pending in this package check"},
        "releaseChecks": dict.fromkeys(
            ["distributionSigning", "notarization", "cleanMachineInstall", "migrationRollback",
             "minimumTargetRuntime", "redistributionReview"], "pending"),
        "components": parts,
        "linkedNativeLibraries": native_loads,
        "platformLibraries": {"upstreamOwner": "Apple", "role": "macOS system frameworks and libraries",
                              "disposition": "System-provided under Apple platform terms",
                              "paths": sorted({entry.split(" (", 1)[0]
                                               for loads in native_loads.values() for entry in loads
                                               if entry.startswith(("/usr/lib/", "/System/Library/"))})},
        "bundleFiles": files,
        "outerSigningExclusions": sorted(MANIFEST_EXCLUSIONS),
    }


def verify_manifest(app):
    manifest = json.loads((app / MANIFEST_PATH).read_bytes())
    if manifest["format"] != "themegrade-development-package-1":
        raise ValueError("Unsupported package manifest format")
    compare_files(inventory(app, MANIFEST_EXCLUSIONS), manifest["bundleFiles"])
    return manifest


def mach_o_files(app, files):
    for path, record in files.items():
        if record["kind"] != "file":
            continue
        with (app / path).open("rb") as stream:
            if stream.read(4) in MACH_O_MAGIC:
                yield path


def bundled_native_loads(app, native_linkage, files):
    root = app.resolve()
    local_loads = {}
    for path, loads in native_linkage.items():
        directory = (root / path).parent
        runpaths = None
        for entry in loads:
            dependency = entry.partition(" (compatibility version ")[0]
            if dependency.startswith(("/usr/lib/", "/System/Library/")):
                continue
            if dependency.startswith("@loader_path/"):
                candidates = [directory / dependency.removeprefix("@loader_path/")]
            elif dependency.startswith("@rpath/"):
                if runpaths is None:
                    commands = tool_output("/usr/bin/otool", "-arch", "arm64", "-l", str(root / path))
                    names = re.findall(r"(?m)^\s*cmd LC_RPATH\s*\n\s*cmdsize \d+\s*\n"
                                       r"\s*path (.+?) \(offset \d+\)$", commands)
                    if any(not name.startswith("@loader_path/") for name in names):
                        raise ValueError(f"Unsupported non-local Mach-O runpath in {path}")
                    runpaths = [directory / name.removeprefix("@loader_path/") for name in names]
                candidates = [runpath / dependency.removeprefix("@rpath/") for runpath in runpaths]
            else:
                raise ValueError(f"Unsupported Mach-O dependency in {path}: {dependency}")

            targets = set()
            for candidate in candidates:
                resolved = candidate.resolve()
                if not resolved.is_relative_to(root):
                    raise ValueError(f"Mach-O dependency leaves the bundle in {path}: {dependency}")
                relative = resolved.relative_to(root).as_posix()
                if relative in native_linkage:
                    targets.add(relative)
            if len(targets) != 1:
                raise ValueError(f"Expected one inventoried Mach-O target in {path}: {dependency}")
            target = targets.pop()
            local_loads.setdefault(path, {})[dependency] = {
                "path": target, "sha256": files[target]["sha256"],
            }
    return local_loads


def component_notice_evidence(components, files):
    evidence = {}
    for name, component in components.items():
        notices = {}
        supporting_files = []
        for path in component["licencePaths"]:
            file = files[path]
            if file["kind"] != "file" or not file["bytes"]:
                raise ValueError(f"Declared licence path is not a nonempty regular file: {path}")
            if Path(path).suffix in (".py", ".pyc", ".pyo"):
                supporting_files.append(path)
            else:
                notices[path] = {"sha256": file["sha256"], "bytes": file["bytes"]}
        evidence[name] = {
            "declaredLicence": component["licence"], "redistributionReview": component["redistribution"],
            "noticeFiles": notices, "supportingSourceFiles": sorted(supporting_files),
        }
    return evidence


def unique_json_fields(pairs):
    fields = dict(pairs)
    if len(fields) != len(pairs):
        raise ValueError("Repeated JSON field in a packaged capability record")
    return fields


def probe_digest(probe):
    # CapabilityProbe fields are strings, a small integer, a boolean and a
    # string map. CanonicalJSON orders object keys by UTF-16 code units.
    text_fields = {"id", "status", "explanation", "encoder", "decoder", "hardwarePath", "colorProfile"}
    optional = {"encoder", "decoder", "hardwarePath", "colorProfile", "testedBitDepth", "preservesAlpha"}
    required = {"id", "status", "explanation", "evidence"}
    if (not isinstance(probe, dict) or not required <= probe.keys() or probe.keys() - required - optional
            or any(not isinstance(probe[key], str) for key in text_fields & probe.keys())
            or ("testedBitDepth" in probe and
                (type(probe["testedBitDepth"]) is not int or not 1 <= probe["testedBitDepth"] <= 64))
            or ("preservesAlpha" in probe and type(probe["preservesAlpha"]) is not bool)
            or not isinstance(probe["evidence"], dict)
            or any(not isinstance(value, str) for value in probe["evidence"].values())):
        raise ValueError("Invalid packaged capability probe")

    def ordered(mapping):
        return {key: mapping[key] for key in sorted(mapping, key=lambda key: key.encode("utf-16-be"))}

    canonical = json.dumps(ordered({**probe, "evidence": ordered(probe["evidence"])}),
                           ensure_ascii=False, separators=(",", ":")).encode()
    return hashlib.sha256(canonical).hexdigest()


def verify_native_capabilities(app, manifest, info):
    build = json.loads((app / "Contents/Resources/BuildInfo.json").read_bytes(), object_pairs_hook=unique_json_fields)
    snapshot = json.loads((app / CAPABILITY_PATH).read_bytes(), object_pairs_hook=unique_json_fields)
    recorded = manifest["capabilities"]
    target = manifest["target"]
    if (recorded["path"] != CAPABILITY_PATH or build != manifest["build"]
            or any(build[key] != snapshot[key] for key in ("buildID", "commit", "sourceTreeDirty"))
            or snapshot["schemaVersion"] != "1.0.0" or snapshot["probeVersion"] != "tg-native-media-probe-1"
            or snapshot["application"] != "ThemeGrade" or snapshot["appVersion"] != info["CFBundleShortVersionString"]
            or snapshot["build"] != info["CFBundleVersion"]
            or snapshot["deploymentTarget"] != f"macOS {target['minimumMacOS']} {target['architecture']}"
            or any(snapshot[key] != recorded[key]
                   for key in ("schemaVersions", "engineVersions", "databaseSchemaVersion"))):
        raise ValueError("Packaged capability snapshot differs from the build or manifest")

    worker_paths = sorted(Path(path) for path in manifest["bundleFiles"]
                          if path.startswith(WORKER_PACKAGE_PATH + "/") and path.endswith(".py"))
    worker = hashlib.sha256()
    for path in worker_paths:
        file = manifest["bundleFiles"][path.as_posix()]
        digest = file.get("sha256", "")
        if file["kind"] != "file" or not re.fullmatch("[0-9a-f]{64}", digest):
            raise ValueError(f"Invalid inventoried worker source: {path}")
        relative = Path(WORKER_SOURCE_PATH) / path.relative_to(WORKER_PACKAGE_PATH)
        worker.update(relative.as_posix().encode() + b"\0")
        worker.update(bytes.fromhex(digest))
    worker_record = manifest["components"]["themegrade-worker"]
    worker_facts = {"protocol": "1.0.0", "implementation_sha256": worker.hexdigest()}
    if (not worker_paths or worker_record["bundlePaths"] != [WORKER_PACKAGE_PATH]
            or worker_record["version"] != build["workerVersion"]
            or build["workerVersion"] != worker_facts["implementation_sha256"]
            or snapshot["workerVersions"] != worker_facts):
        raise ValueError("Packaged capability worker facts differ from the inventoried worker")

    codecs = {"png16": "still_png16_srgb", "png8": "png8_still_import", "jpeg": "still_jpeg_srgb",
              "tiff": "tiff_still_import", "prores422": "prores422_video_import",
              "prores422hq": "master_prores422hq_709", "h264": "review_h264_709", "hevc": "hevc_main_main10"}
    presets = ["still_png16_srgb", "still_jpeg_srgb", "master_prores422hq_709", "review_h264_709", "lut_cube_global"]
    unverified = {"hevc_main_main10": "unavailable", "anthropic_messages_v1": "installed_unvalidated",
                  "fcpxml_editor_replacements": "unavailable"}
    probe_ids = set(codecs.values()) | set(presets) | set(unverified) | {"render_cpu", "render_metal"}
    digests = {}
    probes = {}
    for probe in snapshot["probes"]:
        digest = probe_digest(probe)
        identifier = probe["id"]
        if identifier in probes:
            raise ValueError(f"Repeated packaged capability probe: {identifier}")
        if (probe["status"] not in {"unavailable", "installed_unvalidated", "validated_experimental"}
                or (identifier in unverified and probe["status"] != unverified[identifier])
                or (probe["status"] == "validated_experimental" and not probe["evidence"])):
            raise ValueError(f"Unsupported development capability status: {identifier}")
        probes[identifier] = probe
        digests[identifier] = digest
    if probes.keys() != probe_ids or digests != snapshot["testReportDigests"]:
        raise ValueError("Packaged capability probe identifiers or digests differ from the snapshot")
    if snapshot["hostProfiles"] != [] or snapshot["optionalModels"] != []:
        raise ValueError("The development capability snapshot declares unverified hosts or models")

    passed = {name for name, probe in probes.items() if probe["status"] == "validated_experimental"}
    declarations = {
        "enabledCodecs": [name for name, probe in codecs.items() if probe in passed],
        "enabledProfiles": sorted({probes[name]["colorProfile"] for name in passed if "colorProfile" in probes[name]}),
        "supportedExportPresets": [preset for preset in presets if preset in passed],
    }
    for name, expected in declarations.items():
        if snapshot[name] != expected:
            raise ValueError(f"The packaged capability declaration {name} differs from the passing probes")
    if set(declarations["enabledProfiles"]) - {"srgb_display_v1", "rec709_bt1886_zero_black_v1"}:
        raise ValueError("The development capability snapshot declares an unknown colour profile")
    return {"path": CAPABILITY_PATH, "sha256": manifest["bundleFiles"][CAPABILITY_PATH]["sha256"],
            "probeVersion": snapshot["probeVersion"],
            "probeHost": {key: snapshot[key] for key in ("osVersion", "osBuild", "machineModel")},
            "probeStatuses": {name: probe["status"] for name, probe in probes.items()},
            "testReportDigests": digests, "workerVersions": worker_facts, "workerSourceFileCount": len(worker_paths),
            **declarations}


def distribution_audit(app, catalog):
    manifest = verify_manifest(app)
    files, catalogue_digest = verify_checksums(app, catalog)
    subprocess.run([CODESIGN, "--verify", "--deep", "--strict", str(app)], check=True)
    helper = app / ANALYSIS_HOST
    interpreter = app / ANALYSIS_PYTHON
    sandbox = "com.apple.security.app-sandbox"
    inherit = "com.apple.security.inherit"
    expected_entitlements = {"helper": {sandbox: True}, "python": {sandbox: True, inherit: True}}
    signatures = {}
    for label, target in (("app", app), ("helper", helper), ("python", interpreter)):
        details = subprocess.run([CODESIGN, "--display", "--verbose=4", str(target)],
                                 check=True, capture_output=True, text=True).stderr
        lines = details.splitlines()
        fields = dict(line.split("=", 1) for line in lines if "=" in line)
        flags = next((line.partition(" flags=")[2].split(" hashes=", 1)[0]
                      for line in lines if line.startswith("CodeDirectory ")), "")
        entitlements = subprocess.run([CODESIGN, "--display", "--entitlements", "-", "--xml", str(target)],
                                      check=True, capture_output=True).stdout
        actual = plistlib.loads(entitlements) if entitlements else {}
        required = expected_entitlements.get(label)
        if required is not None and actual != required:
            raise ValueError(f"The {label} entitlements differ from the audited sandbox profile")
        signatures[label] = {
            "identifier": fields["Identifier"], "adHoc": fields.get("Signature") == "adhoc",
            "developerID": any(line.startswith("Authority=Developer ID Application:") for line in lines),
            "hardenedRuntime": "runtime" in flags,
            "secureTimestampListed": "Timestamp" in fields, "entitlementKeys": sorted(actual),
        }

    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    declared = info["LSMinimumSystemVersion"]
    if declared != manifest["target"]["minimumMacOS"]:
        raise ValueError("The bundle and its manifest declare different macOS minimums")
    capability_snapshot = verify_native_capabilities(app, manifest, info)
    vtool = tool_output("/usr/bin/xcrun", "--find", "vtool")
    native_linkage = manifest["linkedNativeLibraries"]
    compare_files(dict.fromkeys(mach_o_files(app, files)), dict.fromkeys(native_linkage))

    def inspect(path):
        if linked_libraries(app, path) != native_linkage[path]:
            raise ValueError(f"The Mach-O loads differ from the package manifest: {path}")
        load = tool_output(vtool, "-arch", "arm64", "-show-build", str(app / path))
        build = re.search(r"(?m)^\s+platform MACOS\s*\n\s+minos (\d+(?:\.\d+)+)", load)
        if not build and "LC_VERSION_MIN_MACOSX" in load:
            build = re.search(r"(?m)^\s+version (\d+(?:\.\d+)+)$", load)
        if not build:
            raise ValueError(f"The arm64 Mach-O macOS deployment target is unavailable: {path}")
        return path, build[1], strict_native_signature(app / path)

    with ThreadPoolExecutor(max_workers=6) as pool:
        inspected = list(pool.map(inspect, sorted(native_linkage)))
    targets = {path: target for path, target, _ in inspected}
    native_signatures = {path: verified for path, _, verified in inspected}
    failed_signatures = [path for path, verified in native_signatures.items() if not verified]
    changed = manifest["signing"].get("nativeLeafSigning")
    if changed is not None:
        if failed_signatures:
            raise ValueError(f"Strict native signature verification failed: {failed_signatures[0]}")
        for path, digests in changed.items():
            if (path not in native_signatures or not path.startswith(ANALYSIS_DEPENDENCIES + "/")
                    or digests["packagedSHA256"] != files[path]["sha256"]
                    or not re.fullmatch("[0-9a-f]{64}", digests["inputSHA256"])
                    or digests["inputSHA256"] == digests["packagedSHA256"]):
                raise ValueError(f"The signed native leaf differs from the sealed signing record: {path}")

    def version_key(version):
        parts = tuple(int(part) for part in version.split("."))
        return parts + (0,) * (3 - len(parts))

    if not targets or any(version_key(v) > version_key(declared) for v in targets.values()):
        raise ValueError("A packaged Mach-O target exceeds the app's declared macOS minimum")
    pending = sorted(component for component, record in manifest["components"].items()
                     if record["redistribution"]["status"] != "approved")
    audit = {
        "format": "themegrade-static-distribution-audit-1", "build": manifest["build"],
        "catalogueSHA256": catalogue_digest, "strictSignatureAndInventoryVerified": True,
        "signatures": signatures, "declaredMinimumMacOS": declared, "arm64MachOTargets": targets,
        "strictNativeSignatures": native_signatures, "strictEveryNativeSignatureVerified": not failed_signatures,
        "nativeLeafSigning": changed,
        "bundledNativeLoads": bundled_native_loads(app, native_linkage, files),
        "componentNotices": component_notice_evidence(manifest["components"], files),
        "capabilitySnapshot": capability_snapshot,
        "componentRedistributionReviewPending": pending, "recordedReleaseChecks": manifest["releaseChecks"],
    }
    return manifest, files, audit


def audit_distribution(app, catalog, report):
    _, _, audit = distribution_audit(app, catalog)
    write_bytes(report, json_bytes(audit))


def sbom_property(name, value):
    return {"name": f"themegrade:{name}", "value": value}


def sbom_sha256(digest):
    return {"alg": "SHA-256", "content": digest}


def cyclonedx_sbom(manifest, files, audit):
    if set(audit["signatures"]) != {"app", "helper", "python"} or not all(
            record["adHoc"] for record in audit["signatures"].values()):
        raise ValueError("Expected an ad-hoc signed development app, helper and interpreter")
    packages = manifest["components"]
    tracking = "opencv-python-headless" in packages
    if manifest["profile"] != ("development-tracking" if tracking else "development-core"):
        raise ValueError("Package profile differs from the staged OpenCV component")
    package_refs = {name: f"package:{name}" for name in packages}
    package_components = {}
    component_types = {"themegrade": "application", "analysis-host": "application", "tagged-srgb-sample": "data"}
    for name, package in sorted(packages.items()):
        paths = sorted(package["bundlePaths"])
        if any(path not in files for path in paths):
            raise ValueError(f"The {name} component declares a missing bundle path")
        properties = [sbom_property("bundle-path", path) for path in paths]
        properties.extend([sbom_property("declared-license", package["licence"]),
                           sbom_property("redistribution-status", package["redistribution"]["status"]),
                           sbom_property("redistribution-review", package["redistribution"]["reason"])])
        for path, notice in sorted(audit["componentNotices"][name]["noticeFiles"].items()):
            properties.append(sbom_property("license-notice-sha256", f"{notice['sha256']}  {path}"))
        record = {"bom-ref": package_refs[name], "type": component_types.get(name, "library"),
                  "name": name, "version": package["version"], "description": package["role"],
                  "properties": properties}
        if package["upstreamURL"].startswith("https://"):
            record["externalReferences"] = [{"type": "website", "url": package["upstreamURL"]}]
        if archive := package["provenance"].get("archive"):
            record.setdefault("externalReferences", []).append({"type": "distribution", "url": archive["url"],
                                                                 "hashes": [sbom_sha256(archive["sha256"])]})
        if package["upstreamURL"].startswith("https://pypi.org/project/") or name in {"numpy", "opencv-python-headless"}:
            pypi = name.removeprefix("cpython-")
            record["purl"] = f"pkg:pypi/{quote(pypi, safe='-')}@{quote(package['version'], safe='')}"
        package_components[name] = record

    root = package_components.pop("themegrade")
    root["name"] = "ThemeGrade"
    root["hashes"] = [sbom_sha256(files[MAIN_EXECUTABLE]["sha256"])]
    targets = audit["arm64MachOTargets"]
    artefact_refs = {path: f"file:{path}" for path in targets}
    artefacts = []
    for path, minimum in sorted(targets.items()):
        artefacts.append({"type": "file", "bom-ref": artefact_refs[path], "name": Path(path).name,
                          "hashes": [sbom_sha256(files[path]["sha256"])],
                          "properties": [sbom_property("bundle-path", path),
                                         sbom_property("architecture", "arm64"),
                                         sbom_property("minimum-macos", minimum)]})
    dependencies = [{"ref": artefact_refs[path],
                     "dependsOn": sorted({artefact_refs[record["path"]] for record in loads.values()})}
                    for path, loads in audit["bundledNativeLoads"].items()]
    for name, uses in {
        "themegrade": ["analysis-host", "sqlite"],
        "analysis-host": ["cpython", "themegrade-worker"],
        "themegrade-worker": ["numpy"] + (["opencv-python-headless"] if tracking else []),
    }.items():
        dependencies.append({"ref": package_refs[name], "dependsOn": sorted(package_refs[used] for used in uses)})

    catalogue = audit["catalogueSHA256"]
    return {"$schema": "https://cyclonedx.org/schema/bom-1.6.schema.json", "bomFormat": "CycloneDX",
            "specVersion": "1.6", "serialNumber": uuid5(NAMESPACE_URL, f"urn:themegrade:checksums:{catalogue}").urn,
            "version": 1, "metadata": {"component": root, "properties": [
                sbom_property("package-profile", manifest["profile"]),
                sbom_property("signing-profile", manifest["signing"]["type"]),
                sbom_property("catalogue-sha256", catalogue),
                sbom_property("sealed-manifest-sha256", files[MANIFEST_PATH]["sha256"]),
                sbom_property("capability-snapshot-sha256", files[CAPABILITY_PATH]["sha256"]),
                sbom_property("minimum-macos", audit["declaredMinimumMacOS"]),
                sbom_property("native-architecture", manifest["target"]["architecture"]),
                sbom_property("source-tree-dirty", str(manifest["build"]["sourceTreeDirty"]).lower()),
            ]}, "components": [*package_components.values(), *artefacts],
            "dependencies": sorted(dependencies, key=lambda dependency: dependency["ref"]),
            "compositions": [{"aggregate": "incomplete", "assemblies": [root["bom-ref"]]}]}


def sbom_document(app, catalog):
    return json_bytes(cyclonedx_sbom(*distribution_audit(app, catalog)))


def write_sbom(app, catalog, destination):
    output = destination.resolve()
    if output.is_relative_to(app.resolve()) or output == catalog.resolve():
        raise ValueError("Write the SBOM outside the app and its detached checksum catalogue")
    write_bytes(destination, sbom_document(app, catalog))


def verify_sbom(app, catalog, document):
    if document.read_bytes() != sbom_document(app, catalog):
        raise ValueError("SBOM differs from the document derived from the verified signed development bundle")


def development_inventory(root, site, tracking):
    packages = locked_distributions(root / "tools/dev-requirements.lock")
    installed = {dist.metadata["Name"].lower().replace("_", "-"): dist.version
                 for dist in importlib.metadata.distributions(path=[str(site)])}
    for name, record in packages.items():
        record["installedVersion"] = installed.get(name)
        record["matchesPin"] = record["installedVersion"] == record["version"]
        record["bundledFromEnvironment"] = name == "numpy" or (name == "opencv-python-headless" and tracking)
    return {"format": "themegrade-development-environment-1",
            "lockSHA256": sha256(root / "tools/dev-requirements.lock"), "packages": packages,
            "unlockedInstalledPackages": {name: version for name, version in installed.items()
                                          if name not in packages}}


def archive_evidence(app, evidence, root, site, tracking):
    document = json_bytes({"format": "themegrade-package-checksums-1", "files": inventory(app)})
    digest = hashlib.sha256(document).hexdigest()
    output = evidence / f"package-checksums-{digest}.json"
    write_bytes(output, document)
    development = evidence / f"package-development-{digest}.json"
    write_bytes(development, json_bytes(development_inventory(root, site, tracking)))
    print(f"Package checksums: {output}", file=sys.stderr)
    print(f"Development environment: {development}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("checksums", "verify-bytes"):
        subcommand = commands.add_parser(name)
        subcommand.add_argument("app", type=Path)
        subcommand.add_argument("catalog", type=Path)
    commands.add_parser("prune-wheel-bytecode").add_argument("dependencies", type=Path)
    commands.add_parser("verify-inputs").add_argument("root", type=Path)
    commands.add_parser("fetch-cpython").add_argument("root", type=Path)
    stage_python = commands.add_parser("stage-cpython")
    stage_python.add_argument("root", type=Path)
    stage_python.add_argument("destination", type=Path)
    commands.add_parser("verify-manifest").add_argument("app", type=Path)
    audit = commands.add_parser("audit-distribution")
    audit.add_argument("app", type=Path)
    audit.add_argument("catalog", type=Path)
    audit.add_argument("report", type=Path)
    for name in ("sbom", "verify-sbom"):
        subcommand = commands.add_parser(name)
        subcommand.add_argument("app", type=Path)
        subcommand.add_argument("catalog", type=Path)
        subcommand.add_argument("document", type=Path)
    manifest = commands.add_parser("manifest")
    manifest.add_argument("app", type=Path)
    manifest.add_argument("root", type=Path)
    manifest.add_argument("runtime", type=Path)
    manifest.add_argument("configuration")
    manifest.add_argument("tracking", choices=("0", "1"))
    evidence = commands.add_parser("archive-evidence")
    evidence.add_argument("app", type=Path)
    evidence.add_argument("destination", type=Path)
    evidence.add_argument("root", type=Path)
    evidence.add_argument("site", type=Path)
    evidence.add_argument("tracking", choices=("0", "1"))
    args = parser.parse_args()
    if args.command == "checksums":
        write_checksums(args.app, args.catalog)
    elif args.command == "verify-bytes":
        verify_checksums(args.app, args.catalog)
    elif args.command == "verify-manifest":
        verify_manifest(args.app)
    elif args.command == "audit-distribution":
        audit_distribution(args.app, args.catalog, args.report)
    elif args.command == "sbom":
        write_sbom(args.app, args.catalog, args.document)
    elif args.command == "verify-sbom":
        verify_sbom(args.app, args.catalog, args.document)
    elif args.command == "prune-wheel-bytecode":
        remove_local_bytecode(args.dependencies)
    elif args.command in ("verify-inputs", "fetch-cpython", "stage-cpython"):
        pins = json.loads((args.root / "tools/package-dependencies.json").read_bytes())
        archive = cpython_archive(args.root, pins["cpython"], download=args.command == "fetch-cpython")
        if args.command == "verify-inputs":
            sqlite_inputs(args.root, pins["sqlite"])
        elif args.command == "stage-cpython":
            args.destination.mkdir()
            with tarfile.open(archive, "r:gz") as pinned:
                pinned.extractall(args.destination, filter="data")
    elif args.command == "manifest":
        manifest = embedded_manifest(args.app, args.root, args.runtime, args.configuration, args.tracking == "1")
        write_bytes(args.app / MANIFEST_PATH, json_bytes(manifest))
    elif args.command == "archive-evidence":
        archive_evidence(args.app, args.destination, args.root, args.site, args.tracking == "1")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, tarfile.TarError) as error:
        sys.exit(str(error))
