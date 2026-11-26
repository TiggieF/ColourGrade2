"""Test the package byte-verification command with a small bundle."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest


TOOL = Path(__file__).with_name("package-provenance.py")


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


if __name__ == "__main__":
    unittest.main()
