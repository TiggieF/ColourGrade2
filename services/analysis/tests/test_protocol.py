import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from themegrade_worker.protocol import FrameDecoder, FramingError, pack

ID = "0195ca00-0000-7000-8000-000000000401"
HELLO = {
    "protocol_version": "1.0.0",
    "app_build": "test-build",
    "supported_schema_versions": ["1.0.0"],
    "operation_version": "tg-color-1",
    "capability_limit": 8388608,
}


def uid(index):
    return f"0195ca00-0000-7000-8000-{index:012x}"


def suite_scope():
    return {
        "job_id": uid(0x402), "attempt_id": uid(0x403), "context_id": uid(0x404),
        "project_id": uid(1), "project_revision": "7", "source_asset_id": uid(0x20),
        "source_sha256": "a" * 64, "clip_instance_id": uid(0x30),
        "clip_mapping_version_id": uid(0x31), "base_grade_version_id": uid(0x101),
        "theme_id": uid(0x10), "theme_version_id": uid(0x11), "source_range": None,
    }


def request(method, params, identifier=ID):
    return {"jsonrpc": "2.0", "id": identifier, "method": method, "params": params}


def read_frame(stream):
    line = stream.readline()
    if not line.startswith(b"Content-Length: "):
        raise ValueError(f"unexpected protocol header {line!r}")
    size = int(line.split(b":", 1)[1])
    if stream.readline() != b"\r\n":
        raise ValueError("missing protocol separator")
    return json.loads(stream.read(size))


class FramingTests(unittest.TestCase):
    def test_utf8_message_at_every_split_and_coalesced_frames(self):
        message = request("worker.hello", HELLO | {"app_build": "é 🟩"})
        encoded = pack(message)
        for split in range(len(encoded) + 1):
            decoder = FrameDecoder()
            self.assertEqual(decoder.feed(encoded[:split]) + decoder.feed(encoded[split:]), [message])
            decoder.finish()
        self.assertEqual(FrameDecoder().feed(encoded + encoded), [message, message])

    def test_bad_headers_and_incomplete_stream_fail_closed(self):
        for raw in (
            b"Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}",
            b"Content-Length: -2\r\n\r\n{}",
            b"Content-Length: 8388609\r\n\r\n",
            b"diagnostic accidentally written on stdout\r\n\r\n",
            b"x" * 8193,
            b"Content-Length: 3\r\n\r\n{}",
        ):
            decoder = FrameDecoder()
            with self.assertRaises(FramingError):
                decoder.feed(raw)
                decoder.finish()

    def test_hello_then_unknown_method_returns_typed_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            commands = pack(request("worker.hello", HELLO)) + pack(request("CommitManualGrade", {}, uid(0x405)))
            result = subprocess.run(
                [sys.executable, "-m", "themegrade_worker", "--staging-root", directory],
                input=commands, capture_output=True, check=True, timeout=15,
            )
            self.assertEqual(list(Path(directory).iterdir()), [])
        reader = io.BytesIO(result.stdout)
        hello = read_frame(reader)
        self.assertEqual(hello["result"]["operation_version"], "tg-color-1")
        self.assertIn("reference.fit", hello["result"]["adapter_capabilities"]["methods"])
        self.assertEqual(read_frame(reader)["error"]["code"], -32601)
        self.assertEqual(reader.read(), b"")
        self.assertEqual(result.stderr, b"")

    def test_invalid_connection_does_not_dispatch_following_frame_and_fresh_worker_negotiates(self):
        cases = (
            ("duplicate length", b"Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}", True),
            ("oversized header", b"x" * 8193 + b"\r\n\r\n", True),
            ("oversized body", b"Content-Length: 8388609\r\n\r\n", True),
            ("incomplete body on EOF", b"Content-Length: 3\r\n\r\n{}", False),
        )
        hello = pack(request("worker.hello", HELLO | {"app_build": "é 🟩"}))
        with tempfile.TemporaryDirectory() as directory:
            worker = [sys.executable, "-m", "themegrade_worker", "--staging-root", directory]
            for name, invalid, append_hello in cases:
                with self.subTest(name=name):
                    result = subprocess.run(worker, input=invalid + (hello if append_hello else b""),
                                            capture_output=True, timeout=5)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, b"")
                    self.assertIn(b"framing was invalid", result.stderr)
                    self.assertEqual(list(Path(directory).iterdir()), [])

            fresh = subprocess.run(worker, input=hello, capture_output=True, check=True, timeout=5)
            reader = io.BytesIO(fresh.stdout)
            self.assertEqual(read_frame(reader)["result"]["protocol_version"], "1.0.0")
            self.assertEqual(reader.read(), b"")
            self.assertEqual(fresh.stderr, b"")


if __name__ == "__main__":
    unittest.main()
