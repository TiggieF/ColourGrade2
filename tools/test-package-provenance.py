"""Test the package byte-verification command with a small bundle."""
from copy import deepcopy
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch


TOOL = Path(__file__).with_name("package-provenance.py")
SPEC = importlib.util.spec_from_file_location("package_provenance", TOOL)
PROVENANCE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PROVENANCE)


class PackageProvenanceTests(unittest.TestCase):
    def run_tool(self, *args):
        return subprocess.run([sys.executable, TOOL, *args], capture_output=True, text=True)

    def test_checksums_cover_payload_modes_links_and_added_files(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            app = root / "ThemeGrade.app"
            resources = app / "Contents/Resources"
            resources.mkdir(parents=True)
            payload = resources / "sample.png"
            payload.write_bytes(b"example")
            link = resources / "sample-link"
            link.symlink_to(payload.name)
            checksums = root / "checksums.json"

            captured = self.run_tool("checksums", app, checksums)
            self.assertEqual(captured.returncode, 0, captured.stderr)
            files = json.loads(checksums.read_text())["files"]
            self.assertEqual(files["Contents/Resources/sample.png"]["sha256"],
                             "50d858e0985ecc7f60418aaf0cc5ab587f42c2570a884095a9e8ccacd0f6545c")
            self.assertEqual(files["Contents/Resources/sample-link"]["target"], "sample.png")
            verified = self.run_tool("verify-bytes", app, checksums)
            self.assertEqual(verified.returncode, 0, verified.stderr)

            payload.chmod(0o755)
            self.assertIn("changed: Contents/Resources/sample.png",
                          self.run_tool("verify-bytes", app, checksums).stderr)
            payload.chmod(0o644)
            payload.write_bytes(b"changed")
            self.assertNotEqual(self.run_tool("verify-bytes", app, checksums).returncode, 0)
            payload.write_bytes(b"example")
            link.unlink()
            link.symlink_to("./sample.png")
            self.assertIn("changed: Contents/Resources/sample-link",
                          self.run_tool("verify-bytes", app, checksums).stderr)
            link.unlink()
            link.symlink_to(payload.name)
            unexpected = resources / "unrecorded.dat"
            unexpected.touch()
            self.assertIn("added: Contents/Resources/unrecorded.dat",
                          self.run_tool("verify-bytes", app, checksums).stderr)


    def test_cpython_staging_checks_archive_before_extraction(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            downloads = root / ".build/downloads"
            downloads.mkdir(parents=True)
            tools = root / "tools"
            tools.mkdir()
            fixture = root / "fixture"
            fixture.write_bytes(b"upstream interpreter")
            archive = downloads / "runtime.tar.gz"
            with tarfile.open(archive, "w:gz") as tar:
                tar.add(fixture, arcname="python/bin/python3.11")
            (tools / "package-dependencies.json").write_text(json.dumps({
                "cpython": {"archive": archive.name, "sha256": hashlib.sha256(archive.read_bytes()).hexdigest()}
            }))

            accepted = root / "accepted"
            result = self.run_tool("stage-cpython", root, accepted)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((accepted / "python/bin/python3.11").read_bytes(), fixture.read_bytes())

            archive.write_bytes(archive.read_bytes() + b"tampered")
            rejected = root / "rejected"
            result = self.run_tool("stage-cpython", root, rejected)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("pinned SHA-256", result.stderr)
            self.assertFalse(rejected.exists())


    def test_pruning_keeps_bytecode_shipped_in_wheel_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            dependencies = Path(temporary)
            cache = dependencies / "example/__pycache__"
            cache.mkdir(parents=True)
            wheel_bytecode = cache / "from-wheel.pyc"
            wheel_bytecode.touch()
            local_bytecode = cache / "local.pyc"
            local_bytecode.touch()
            metadata = dependencies / "example-1.0.dist-info"
            metadata.mkdir()
            (metadata / "RECORD").write_text("example/__pycache__/from-wheel.pyc,sha256=example,0\n")

            result = self.run_tool("prune-wheel-bytecode", dependencies)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(wheel_bytecode.exists())
            self.assertFalse(local_bytecode.exists())

    def test_bundled_loads_resolve_runpath_and_symlink_to_the_inventoried_file(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary)
            framework = app / "Contents/Frameworks"
            framework.mkdir(parents=True)
            library = "Contents/Frameworks/Preview (arm64).dylib"
            (app / library).touch()
            alias = framework / "Alias.dylib"
            alias.symlink_to((app / library).name)
            loader = "Contents/MacOS/ThemeGrade"
            loads = {
                loader: [
                    "@loader_path/../Frameworks/Alias.dylib (compatibility version 0.0.0, current version 0.0.0)",
                    "@rpath/Preview (arm64).dylib (compatibility version 0.0.0, current version 0.0.0)",
                    "/usr/lib/libSystem.B.dylib",
                ],
                library: [],
            }
            commands = "     cmd LC_RPATH\n cmdsize 40\n    path @loader_path/../Frameworks (offset 12)"
            with patch.object(PROVENANCE, "tool_output", return_value=commands):
                targets = PROVENANCE.bundled_native_loads(app, loads, {library: {"sha256": "digest"}})
            expected = {"path": library, "sha256": "digest"}
            self.assertEqual(targets, {loader: {
                "@loader_path/../Frameworks/Alias.dylib": expected,
                "@rpath/Preview (arm64).dylib": expected,
            }})

    def test_bundled_loads_reject_missing_and_external_dependencies(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / "ThemeGrade.app"
            loader = "Contents/MacOS/ThemeGrade"
            for dependency, reason in (
                ("@loader_path/Preview.dylib", "one inventoried Mach-O target"),
                ("@loader_path/../../../Preview.dylib", "leaves the bundle"),
                ("/opt/Preview.dylib", "Unsupported Mach-O dependency"),
            ):
                with self.subTest(dependency=dependency), self.assertRaisesRegex(ValueError, reason):
                    PROVENANCE.bundled_native_loads(app, {loader: [dependency]}, {})

    def test_slimming_reports_a_pattern_that_no_longer_matches(self):
        payload = PROVENANCE.package_payload
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "core/tests").mkdir(parents=True)
            (root / "core/tests/test_a.py").write_text("12345")
            (root / "core/kept.py").write_text("kept")
            record = payload._remove(root, {"tests": ("*/tests",)})
            self.assertEqual(record, {"tests": {"paths": ["*/tests"], "bytes": 5}})
            self.assertEqual([path.name for path in (root / "core").iterdir()], ["kept.py"])
            with self.assertRaisesRegex(ValueError, "Nothing matches"):
                payload._remove(root, {"tests": ("*/tests",)})

    def test_maths_names_map_to_the_64_bit_system_routines(self):
        names = PROVENANCE.package_payload.accelerate_names({"_cblas_dgemm64_", "_dgesv_64_", "_cblas_zdotc_sub64_"})
        self.assertEqual(names, {"_cblas_dgemm64_": "_cblas_dgemm$NEWLAPACK$ILP64",
                                 "_cblas_zdotc_sub64_": "_cblas_zdotc_sub$NEWLAPACK$ILP64",
                                 "_dgesv_64_": "_dgesv$NEWLAPACK$ILP64"})
        with self.assertRaisesRegex(ValueError, "unexpected"):
            PROVENANCE.package_payload.accelerate_names({"_openblas_get_config"})

    @unittest.skipUnless(sys.platform == "darwin", "macOS codesign is required")
    def test_leaf_signing_preserves_verified_bytes_and_seals_a_missing_universal_signature(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            app = root / "ThemeGrade.app"
            wheel = app / PROVENANCE.ANALYSIS_DEPENDENCIES / "numpy"
            wheel.mkdir(parents=True)
            source = root / "fixture.c"
            source.write_text("int fixture(void) { return 7; }\n")
            signed, unsigned = wheel / "signed.dylib", wheel / "unsigned.dylib"
            sdk = subprocess.check_output(["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
            subprocess.run(["/usr/bin/xcrun", "clang", "-arch", "arm64", "-arch", "x86_64",
                            "-isysroot", sdk, "-mmacosx-version-min=14.0", "-dynamiclib", str(source),
                            "-o", str(signed)], check=True)
            subprocess.run([PROVENANCE.CODESIGN, "--force", "--sign", "-", str(signed)], check=True)
            original = signed.read_bytes()
            unsigned.write_bytes(original)
            subprocess.run([PROVENANCE.CODESIGN, "--remove-signature", str(unsigned)], check=True)
            bytecode = wheel / "fixture.pyc"
            bytecode.write_bytes(b"\xA7\x0D\x0D\x0A" + bytes(16))
            files = PROVENANCE.inventory(app)
            path = unsigned.relative_to(app).as_posix()
            self.assertTrue(PROVENANCE.strict_native_signature(signed))
            self.assertFalse(PROVENANCE.strict_native_signature(unsigned))
            with self.assertRaisesRegex(ValueError, "outside a verified wheel"):
                PROVENANCE.sign_missing_leaf_signatures(app, files, ())
            self.assertFalse(PROVENANCE.strict_native_signature(unsigned))

            signing = PROVENANCE.sign_missing_leaf_signatures(app, files, ("numpy",))
            self.assertEqual(signing, {
                path: {"inputSHA256": files[path]["sha256"], "packagedSHA256": PROVENANCE.sha256(unsigned)},
            })
            self.assertNotEqual(signing[path]["inputSHA256"], signing[path]["packagedSHA256"])
            self.assertTrue(PROVENANCE.strict_native_signature(unsigned))
            self.assertEqual(signed.read_bytes(), original)
            self.assertEqual(bytecode.read_bytes(), b"\xA7\x0D\x0D\x0A" + bytes(16))

    def test_release_preflight_checks_clean_source_and_exact_installed_identity(self):
        root = Path("/source")
        with self.assertRaisesRegex(ValueError, "Developer ID Application certificate"):
            PROVENANCE.developer_id("Developer ID Application", "THEME12345")
        identity = PROVENANCE.developer_id("a" * 40, "THEME12345")
        install = f'  1) {"A" * 40} "Developer ID Application: Example Team (THEME12345)"\n  1 valid identities found'
        with patch.object(PROVENANCE, "tool_output", side_effect=["", "b" * 40, install]) as command:
            self.assertEqual(PROVENANCE.release_preflight(root, "release", identity), "b" * 40)
            self.assertEqual(command.call_args.args, ("/usr/bin/security", "find-identity", "-p", "codesigning", "-v"))
        for wrong in (install.replace("THEME12345", "THEME67890"),
                      install.replace("Developer ID Application", "Apple Development"),
                      install.replace("A" * 40, "C" * 40)):
            with self.subTest(wrong=wrong), patch.object(PROVENANCE, "tool_output", side_effect=["", "b" * 40, wrong]):
                with self.assertRaisesRegex(ValueError, "identity for that Team ID is unavailable"):
                    PROVENANCE.release_preflight(root, "release", identity)
        with patch.object(PROVENANCE, "tool_output", return_value=" M Package.swift") as command:
            with self.assertRaisesRegex(ValueError, "clean source checkout"):
                PROVENANCE.release_preflight(root, "release", identity)
            self.assertEqual(command.call_count, 1)
        with self.assertRaisesRegex(ValueError, "release build configuration"):
            PROVENANCE.release_preflight(root, "debug", identity)
        with patch.object(PROVENANCE, "tool_output", side_effect=["", "b" * 40]):
            with self.assertRaisesRegex(ValueError, "source commit changed"):
                PROVENANCE.clean_release_head(root, "release", "c" * 40)

    def test_developer_id_signing_uses_timestamp_and_executable_entitlements_only(self):
        identity = PROVENANCE.developer_id("a" * 40, "THEME12345")
        with patch.object(PROVENANCE.subprocess, "run") as command:
            PROVENANCE.sign_developer_code(Path("/app/leaf.dylib"), identity, identifier="test.leaf")
            self.assertEqual(command.call_args.args[0], [PROVENANCE.CODESIGN, "--force", "--sign", "A" * 40,
                             "--timestamp", "--identifier", "test.leaf", "/app/leaf.dylib"])
            PROVENANCE.sign_developer_code(Path("/app/python"), identity, executable=True,
                                          entitlements=Path("/repo/Python.entitlements"), identifier="test.python")
            self.assertEqual(command.call_args.args[0], [PROVENANCE.CODESIGN, "--force", "--sign", "A" * 40,
                             "--timestamp", "--options", "runtime", "--entitlements", "/repo/Python.entitlements",
                             "--identifier", "test.python", "/app/python"])

    def test_release_verification_requires_trust_and_checks_every_signed_slice(self):
        identity = PROVENANCE.developer_id("a" * 40, "THEME12345")
        good = {"adHoc": False, "developerID": True, "teamID": "THEME12345", "secureTimestampListed": True,
                "hardenedRuntime": True}
        target = Path("/app/python")
        for alternative in ({"teamID": "THEME67890"}, {"secureTimestampListed": False},
                            {"hardenedRuntime": False}, {"developerID": False}, {"adHoc": True}):
            with self.subTest(alternative=alternative), patch.object(PROVENANCE.subprocess, "run") as required, \
                    patch.object(PROVENANCE, "tool_output", return_value="arm64 x86_64"), \
                    patch.object(PROVENANCE, "mach_o_types", return_value={"EXECUTE"}), \
                    patch.object(PROVENANCE, "read_code_signature",
                                 side_effect=[(good, {}), ({**good, **alternative}, {})]) as displayed:
                with self.assertRaisesRegex(ValueError, "x86_64"):
                    PROVENANCE.verify_developer_code(target, identity, {}, executable=True)
                self.assertEqual([call.args for call in displayed.call_args_list], [(target, "arm64"), (target, "x86_64")])
                invocation = required.call_args.args[0]
                self.assertIn("--all-architectures", invocation)
                requirement = invocation[invocation.index("--test-requirement") + 1]
                for term in ("anchor apple generic", "100.6.2.6", "100.6.1.13", "THEME12345", "A" * 40):
                    self.assertIn(term, requirement)
        with patch.object(PROVENANCE.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "codesign")), \
                patch.object(PROVENANCE, "read_code_signature") as displayed:
            with self.assertRaises(subprocess.CalledProcessError):
                PROVENANCE.verify_developer_code(target, identity, {}, executable=True)
            displayed.assert_not_called()

    def test_release_manifest_and_explicit_identity_are_bound(self):
        identity = PROVENANCE.developer_id("a" * 40, "THEME12345")
        manifest = {
            "format": "themegrade-release-package-1", "toolchain": {"configuration": "release"},
            "build": {"sourceTreeDirty": False},
            "signing": {"type": PROVENANCE.DEVELOPER_ID_PROFILE, "certificateSHA1": "A" * 40, "teamID": "THEME12345"},
        }
        self.assertEqual(PROVENANCE.manifest_developer_id(manifest), identity)
        with patch.object(PROVENANCE, "verify_manifest", return_value=manifest), \
                patch.object(PROVENANCE, "sign_developer_code") as signer:
            other = PROVENANCE.developer_id("b" * 40, "THEME12345")
            with self.assertRaisesRegex(ValueError, "differs from the staged release manifest"):
                PROVENANCE.sign_release_app(Path("/app"), other)
            with self.assertRaisesRegex(ValueError, "detached checksum catalogue"):
                PROVENANCE.verify_package(Path("/app"), None)
            signer.assert_not_called()
        manifest["build"]["sourceTreeDirty"] = True
        with self.assertRaisesRegex(ValueError, "clean Developer ID release"):
            PROVENANCE.manifest_developer_id(manifest)

    def test_stapling_only_allows_one_new_nonempty_ticket_file(self):
        path = PROVENANCE.STAPLED_TICKET_PATH
        source = {"Contents/Resources/Data": {"kind": "file", "sha256": "original", "bytes": 7}}
        ticket = {"kind": "file", "sha256": "ticket", "bytes": 4}
        self.assertEqual(PROVENANCE.verify_stapling_delta(source, {**source, path: ticket}), ticket)
        for supplied in ({}, {path: {"kind": "symlink", "target": "Resources/Data"}},
                         {path: {**ticket, "bytes": 0}}):
            with self.subTest(supplied=supplied), self.assertRaisesRegex(ValueError, "nonempty regular stapled ticket"):
                PROVENANCE.verify_stapling_delta(source, {**source, **supplied})
        with self.assertRaisesRegex(ValueError, "already contains a stapled ticket"):
            PROVENANCE.verify_stapling_delta({**source, path: ticket}, {**source, path: ticket})
        with self.assertRaisesRegex(ValueError, "changed: Contents/Resources/Data"):
            PROVENANCE.verify_stapling_delta(source, {path: ticket, "Contents/Resources/Data": {**ticket, "bytes": 7}})
        with self.assertRaisesRegex(ValueError, "added: Contents/CodeResources.extra"):
            PROVENANCE.verify_stapling_delta(source, {**source, path: ticket, path + ".extra": ticket})

    def test_stapled_evidence_requires_release_and_keeps_apple_validation_explicit(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            app = root / "ThemeGrade.app"
            manifest_path = app / PROVENANCE.MANIFEST_PATH
            manifest_path.parent.mkdir(parents=True)
            (manifest_path.parent / "fixture.txt").write_text("Example fixture payload\n")
            manifest = {
                "format": "themegrade-release-package-1", "toolchain": {"configuration": "release"},
                "build": {"sourceTreeDirty": False},
                "signing": {"type": PROVENANCE.DEVELOPER_ID_PROFILE, "certificateSHA1": "A" * 40, "teamID": "THEME12345"},
                "bundleFiles": PROVENANCE.inventory(app, PROVENANCE.MANIFEST_EXCLUSIONS),
            }
            manifest_path.write_bytes(PROVENANCE.json_bytes(manifest))
            before = root / "before.json"
            PROVENANCE.write_checksums(app, before)
            ticket_path = app / PROVENANCE.STAPLED_TICKET_PATH
            ticket_path.write_bytes(b"Unsigned structural test fixture")
            with self.assertRaisesRegex(ValueError, "added: Contents/CodeResources"):
                PROVENANCE.verify_manifest(app)
            self.assertEqual(PROVENANCE.verify_manifest(app, stapled=True), manifest)
            self.assertNotEqual(PROVENANCE.inventory(app), PROVENANCE.read_checksum_catalogue(before)[0])

            def signature_audit(package, catalogue, *, stapled):
                self.assertEqual(package, app)
                self.assertTrue(stapled)
                files, exact_digest = PROVENANCE.verify_checksums(package, catalogue)
                return manifest, files, {"catalogueSHA256": exact_digest, "recordedReleaseChecks": {"notarization": "pending"}}

            with patch.object(PROVENANCE, "distribution_audit", side_effect=signature_audit), \
                    patch.object(PROVENANCE, "cyclonedx_sbom", return_value={"fixture": "structural only"}), \
                    patch.object(PROVENANCE.subprocess, "run") as system:
                evidence = root / "structural"
                PROVENANCE.verify_stapled_release(app, before, evidence)
                system.assert_not_called()
                audit = json.loads((evidence / "distribution-audit.json").read_text())
                self.assertEqual(audit["stapling"]["ticketValidation"], "not-run")
                self.assertEqual(audit["recordedReleaseChecks"]["notarization"], "pending")
                self.assertEqual(audit["stapling"]["ticketSHA256"], PROVENANCE.sha256(ticket_path))
                self.assertEqual(audit["stapling"]["signedCatalogueSHA256"], PROVENANCE.sha256(before))
                self.assertEqual(audit["catalogueSHA256"], PROVENANCE.sha256(evidence / "checksums.json"))
                final_files, _ = PROVENANCE.verify_checksums(app, evidence / "checksums.json")
                self.assertEqual(final_files[PROVENANCE.STAPLED_TICKET_PATH]["sha256"], audit["stapling"]["ticketSHA256"])
                self.assertTrue((evidence / "ThemeGrade.cdx.json").is_file())
                with self.assertRaisesRegex(ValueError, "new evidence directory"):
                    PROVENANCE.verify_stapled_release(app, before, evidence)
                system.side_effect = subprocess.CalledProcessError(1, "stapler")
                refused = root / "refused"
                with self.assertRaises(subprocess.CalledProcessError):
                    PROVENANCE.verify_stapled_release(app, before, refused, validate_ticket=True)
                system.assert_called_once_with(["/usr/bin/xcrun", "stapler", "validate", str(app)], check=True)
                self.assertFalse(refused.exists())
                system.side_effect = None
                accepted = root / "stub-validator-pass"
                PROVENANCE.verify_stapled_release(app, before, accepted, validate_ticket=True)
                accepted_audit = json.loads((accepted / "distribution-audit.json").read_text())
                self.assertEqual(accepted_audit["stapling"]["ticketValidation"], "validated-by-stapler")
                changed = root / "changed-during-validation"
                system.side_effect = lambda *args, **kwargs: ticket_path.write_bytes(b"Replaced ticket fixture")
                with self.assertRaisesRegex(ValueError, "changed: Contents/CodeResources"):
                    PROVENANCE.verify_stapled_release(app, before, changed, validate_ticket=True)
                self.assertFalse(changed.exists())

            manifest.update(format="themegrade-development-package-1", signing={"type": "ad-hoc-development"})
            manifest_path.write_bytes(PROVENANCE.json_bytes(manifest))
            with self.assertRaisesRegex(ValueError, "requires a Developer ID release manifest"):
                PROVENANCE.verify_stapled_release(app, before, root / "development")

    def test_sbom_verifies_catalogue_bound_components_and_native_files(self):
        main = PROVENANCE.MAIN_EXECUTABLE
        numpy = "Contents/Resources/numpy"
        binary = f"{numpy}/library.dylib"
        notice = f"{numpy}/LICENSE.txt"
        digest = "a" * 64
        files = {name: {"sha256": digest} for name in
                 (main, numpy, binary, notice, PROVENANCE.MANIFEST_PATH, PROVENANCE.CAPABILITY_PATH)}
        packages = {name: {"bundlePaths": [numpy] if name == "numpy" else [main], "licence": "pending",
                           "redistribution": {"status": "pending", "reason": "Development review"},
                           "version": "1.0", "role": name, "upstreamURL": "repository:Source", "provenance": {}}
                    for name in ("themegrade", "analysis-host", "sqlite", "cpython", "themegrade-worker", "numpy")}
        manifest = {"components": packages, "profile": "development", "signing": {"type": "ad-hoc-development"},
                    "target": {"architecture": "arm64"}, "build": {"sourceTreeDirty": False}}
        audit = {"signatures": {name: {"adHoc": True} for name in ("app", "helper", "python")},
                 "catalogueSHA256": digest, "declaredMinimumMacOS": "14.0",
                 "componentNotices": {name: {"noticeFiles": {}} for name in packages},
                 "arm64MachOTargets": {main: "14.0", binary: "11.0"},
                 "bundledNativeLoads": {main: {"@rpath/library.dylib": {"path": binary}}},
                 "capabilitySnapshot": {"probeHost": {"machineModel": "local-host-canary"}}}
        audit["componentNotices"]["numpy"]["noticeFiles"][notice] = {"sha256": digest}
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            app, catalogue, path = root / "ThemeGrade.app", root / "checksums.json", root / "package.cdx.json"
            with patch.object(PROVENANCE, "distribution_audit", return_value=(manifest, files, audit)):
                PROVENANCE.write_sbom(app, catalogue, path)
                PROVENANCE.verify_sbom(app, catalogue, path)
                data = path.read_text()
                document = json.loads(data)
                self.assertEqual(document["bomFormat"], "CycloneDX")
                self.assertEqual(document["compositions"][0]["aggregate"], "incomplete")
                self.assertNotIn("local-host-canary", data)
                components = {c["bom-ref"]: c for c in document["components"]}
                self.assertEqual(components["package:numpy"]["purl"], "pkg:pypi/numpy@1.0")
                self.assertIn({"name": "themegrade:license-notice-sha256", "value": f"{digest}  {notice}"},
                              components["package:numpy"]["properties"])
                self.assertEqual(components[f"file:{binary}"]["hashes"], [{"alg": "SHA-256", "content": digest}])
                self.assertIn({"ref": f"file:{main}", "dependsOn": [f"file:{binary}"]}, document["dependencies"])
                path.write_text(data.replace('"version": "1.0"', '"version": "2.0"', 1))
                with self.assertRaisesRegex(ValueError, "SBOM differs"):
                    PROVENANCE.verify_sbom(app, catalogue, path)
                for target in (app / "Contents/Resources/package.cdx.json", catalogue):
                    with self.assertRaisesRegex(ValueError, "Write the SBOM outside"):
                        PROVENANCE.write_sbom(app, catalogue, target)
                signed_manifest = {**manifest, "profile": "release",
                                   "signing": {"type": PROVENANCE.DEVELOPER_ID_PROFILE}}
                stapled_audit = {**audit, "strictEveryNativeSignatureVerified": True,
                                 "developerIDSigning": {"teamID": "THEME12345"},
                                 "stapling": {"signedCatalogueSHA256": "b" * 64, "ticketSHA256": "c" * 64,
                                              "ticketPath": PROVENANCE.STAPLED_TICKET_PATH, "ticketValidation": "not-run"}}
                stapled_sbom = PROVENANCE.cyclonedx_sbom(signed_manifest, files, stapled_audit)
                properties = {item["name"]: item["value"] for item in stapled_sbom["metadata"]["properties"]}
                self.assertEqual(properties["themegrade:stapled-ticket-sha256"], "c" * 64)
                self.assertEqual(properties["themegrade:stapler-validation"], "not-run")
                packages["numpy"]["bundlePaths"] = ["Contents/Missing"]
                with self.assertRaisesRegex(ValueError, "declares a missing bundle path"):
                    PROVENANCE.write_sbom(app, catalogue, path)

    def test_probe_digest_uses_native_canonical_json(self):
        probe = {"id": "render_cpu", "status": "validated_experimental", "testedBitDepth": 16,
                 "explanation": "One / two\n", "preservesAlpha": True, "evidence": {"\ue000": "x", "😀": "y"}}
        canonical = ('{"evidence":{"😀":"y","":"x"},"explanation":"One / two\\n","id":"render_cpu",'
                     '"preservesAlpha":true,"status":"validated_experimental","testedBitDepth":16}')
        self.assertEqual(PROVENANCE.probe_digest(probe), hashlib.sha256(canonical.encode()).hexdigest())

    def test_capability_snapshot_verifies_probes_declarations_and_worker(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary)
            snapshot_path = app / PROVENANCE.CAPABILITY_PATH
            snapshot_path.parent.mkdir(parents=True)
            source = b"worker implementation\n"
            source_hash = hashlib.sha256(source)
            worker_digest = hashlib.sha256(
                b"services/analysis/themegrade_worker/__init__.py\0" + source_hash.digest()
            ).hexdigest()
            build = {"buildID": "a" * 64, "sourceTreeDirty": False, "commit": "b" * 40, "workerVersion": worker_digest}
            (snapshot_path.parent / "BuildInfo.json").write_bytes(PROVENANCE.json_bytes(build))
            info = {"CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "1"}
            schema = {"databaseSchemaVersion": 3, "engineVersions": ["tg-color-1"], "schemaVersions": ["1.0.0"]}
            worker = {"protocol": "1.0.0", "implementation_sha256": worker_digest}
            statuses = dict.fromkeys(("still_png16_srgb", "still_jpeg_srgb", "png8_still_import", "tiff_still_import",
                                      "lut_cube_global", "render_cpu", "render_metal", "prores422_video_import",
                                      "master_prores422hq_709", "review_h264_709", "review_hevc_709", "hevc_main_main10",
                                      "prores_family_video_import",
                                      "fcpxml_editor_replacements"), "unavailable")
            statuses.update(still_png16_srgb="validated_experimental", anthropic_messages_v1="installed_unvalidated")
            probes = [{"id": name, "status": status, "explanation": "Fixture", "evidence": {}}
                      for name, status in statuses.items()]
            scopes = ["srgb_display_v1"]
            probes[0].update(colorProfile=scopes[0], evidence={"pixel_sha256": "f" * 64})

            def digests(records):
                return {probe["id"]: hashlib.sha256(
                    json.dumps(probe, sort_keys=True, separators=(",", ":")).encode()
                ).hexdigest() for probe in records}

            snapshot = {
                **{key: build[key] for key in ("buildID", "commit", "sourceTreeDirty")}, **schema,
                "application": "ThemeGrade", "schemaVersion": "1.0.0", "probeVersion": "tg-native-media-probe-2",
                "appVersion": "0.1.0", "build": "1", "deploymentTarget": "macOS 14.0 arm64",
                "osVersion": "14.0", "osBuild": "fixture-os", "machineModel": "fixture-machine",
                "hostProfiles": [], "optionalModels": [], "workerVersions": worker,
                "supportedExportPresets": ["still_png16_srgb"], "enabledProfiles": scopes, "enabledCodecs": ["png16"],
                "probes": probes, "testReportDigests": digests(probes),
            }
            worker_path = PROVENANCE.WORKER_PACKAGE_PATH
            manifest = {"build": build, "target": {"minimumMacOS": "14.0", "architecture": "arm64"},
                        "capabilities": {"path": PROVENANCE.CAPABILITY_PATH, **schema},
                        "components": {"themegrade-worker": {"bundlePaths": [worker_path], "version": worker_digest}},
                        "bundleFiles": {worker_path + "/__init__.py": {"kind": "file", "sha256": source_hash.hexdigest()}}}

            def audit(candidate, inventory=manifest):
                data = PROVENANCE.json_bytes(candidate)
                snapshot_path.write_bytes(data)
                inventory["bundleFiles"][PROVENANCE.CAPABILITY_PATH] = {"sha256": hashlib.sha256(data).hexdigest()}
                return PROVENANCE.verify_native_capabilities(app, inventory, info)

            observed = audit(snapshot)
            self.assertEqual(observed["workerVersions"], worker)
            self.assertEqual(observed["workerSourceFileCount"], 1)
            self.assertEqual(observed["probeStatuses"], statuses)
            self.assertEqual(observed["testReportDigests"], snapshot["testReportDigests"])

            for key, value, reason in (
                ("enabledCodecs", ["png16", "hevc"], "enabledCodecs"),
                ("supportedExportPresets", ["review_h264_709"], "supportedExportPresets"),
                ("hostProfiles", ["fcpxml_1_10_cuts_v1"], "unverified hosts"),
                ("buildID", "c" * 64, "differs from the build"),
                ("testReportDigests", {}, "probe identifiers or digests"),
            ):
                with self.subTest(key=key), self.assertRaisesRegex(ValueError, reason):
                    audit({**snapshot, key: value})
            bogus = deepcopy(snapshot)
            bogus["probes"][0]["status"] = "release_supported"
            bogus["testReportDigests"] = digests(bogus["probes"])
            with self.assertRaisesRegex(ValueError, "Unsupported development capability status"):
                audit(bogus)
            replacement = deepcopy(manifest)
            replacement["bundleFiles"][worker_path + "/__init__.py"]["sha256"] = "d" * 64
            with self.assertRaisesRegex(ValueError, "worker facts"):
                audit(snapshot, replacement)


if __name__ == "__main__":
    unittest.main()
