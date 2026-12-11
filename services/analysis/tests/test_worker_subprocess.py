from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, replace
from hashlib import sha256
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from themegrade_worker.contracts import canonical_digest
from themegrade_worker.planner import RENDER_LIMITS
from themegrade_worker.protocol import pack
from themegrade_worker.preference import fit_preference
from themegrade_worker.reference import LOOK_FIT_VERSION
from test_preference import direct_feature_fixture
from test_protocol import HELLO, read_frame, request, suite_scope, uid
from test_reference import InMemoryDerivatives, make_recipe


def wrap(scope, payload):
    return {"schema_version": "1.0.0", "scope": scope, "payload": payload}


def call(root, *requests):
    messages = (request("worker.hello", HELLO), *requests)
    process = subprocess.run(
        [sys.executable, "-m", "themegrade_worker", "--staging-root", str(root)],
        input=b"".join(map(pack, messages)), capture_output=True, check=True, timeout=15,
    )
    assert not process.stderr, process.stderr
    stream = io.BytesIO(process.stdout)
    results = []
    while stream.tell() < len(process.stdout):
        results.append(read_frame(stream))
    assert results[0]["result"]["protocol_version"] == "1.0.0"
    return {result["id"]: result for result in results if "id" in result}


def staged(root, scope, refs):
    attempt = root / scope["job_id"] / scope["attempt_id"]
    (attempt / "inputs").mkdir(parents=True)
    (attempt / "outputs").mkdir()
    (attempt / "capability.json").write_text(json.dumps(
        {"schema_version": "1.0.0", "readable_artifacts": refs, "writable_subtree": "outputs"}
    ))
    return attempt


def recorded_context(scope):
    recipe = make_recipe(scope)
    context = {key: value for key, value in scope.items() if key != "attempt_id"}
    return context | {
        "schema_version": "1.0.0", "base_recipe_sha256": canonical_digest(recipe),
        "user_feedback_id": uid(700), "instruction_text": "Warmer but leave source files untouched.",
        "requested_scope": "shot", "allowed_targets": [],
        "representative_frames": [
            {"frame_id": uid(701), "source_time": None, "image_sha256": scope["source_sha256"],
             "width": 1, "height": 1, "analysis_profile_id": "srgb_display_v1"}
        ],
        "reference_selection_version_id": None, "selected_references": [],
        "approved_examples": [], "confirmed_rules": [], "unresolved_inferences": [],
        "current_recipe": recipe, "operation_schema_version": "tg-color-1",
        "capabilities": {"render_limits": RENDER_LIMITS},
        "budget": {"max_candidates": 3, "max_edits": 32, "max_output_tokens": 4096, "deadline_ms": 60000},
    }


class WorkerIntegrationTests(unittest.TestCase):

    def test_recorded_worker_rejects_invalid_schema_fields_ids_and_foreign_theme(self):
        scope = suite_scope()
        context = recorded_context(scope)
        payload = {
            "adapter_id": "recorded_mock_v1", "context": context, "fixture_id": "contrast_single",
            "proposal_id": uid(1600), "candidate_ids": [uid(1601)],
        }
        params = wrap(scope, payload)
        control = wrap(scope | {"attempt_id": uid(1604)}, payload)
        cases = (
            ("unknown schema", params | {"schema_version": "2.0.0"}, "E_VERSION"),
            ("unknown field", params | {"unexpected": True}, "E_SCHEMA"),
            ("invalid candidate ID", wrap(scope, payload | {"candidate_ids": ["not-a-uuid"]}), "E_SCHEMA"),
            ("foreign theme", wrap(scope, payload | {"context": context | {"theme_id": uid(1699)}}), "E_OUT_OF_SCOPE"),
        )
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, invalid, expected_error in cases:
                with self.subTest(name=name):
                    invalid_id, valid_id = uid(1602), uid(1603)
                    response = call(root, request("planner.propose", invalid, invalid_id),
                                    request("planner.propose", control, valid_id))
                    self.assertNotIn("result", response[invalid_id])
                    self.assertEqual(response[invalid_id]["error"]["data"]["code"], expected_error)
                    self.assertEqual(response[valid_id]["result"]["proposal_id"], payload["proposal_id"])
                    self.assertEqual(list(root.iterdir()), [])

    def test_preference_training_uses_frozen_theme_scope_and_content_addressed_results(self):
        scope = suite_scope()
        for key in ("project_id", "project_revision", "source_asset_id", "source_sha256", "clip_instance_id",
                    "clip_mapping_version_id", "base_grade_version_id"):
            scope[key] = None
        evidence = replace(direct_feature_fixture(), theme_id=scope["theme_id"], theme_version_id=scope["theme_version_id"])
        evidence_bytes = json.dumps({"schema_version": "1.0.0", **asdict(evidence)}).encode()
        ref = {
            "relative_path": "inputs/evidence.json", "role": "manifest", "media_type": "application/json",
            "sha256": sha256(evidence_bytes).hexdigest(), "byte_length": str(len(evidence_bytes)),
        }
        payload = {
            "evidence": ref, "split": asdict(fit_preference(evidence).split),
            "training_config": {"algorithm": "tg-pref-logistic-1", "seed": 1729, "feature_schema": "tg-pref-features-1"},
        }
        method = "preference.train"
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            original = staged(root, scope, [ref])
            (original / ref["relative_path"]).write_bytes(evidence_bytes)
            wrong_theme = scope | {"attempt_id": uid(1501), "theme_id": uid(1502)}
            other = staged(root, wrong_theme, [ref])
            (other / ref["relative_path"]).write_bytes(evidence_bytes)
            responses = call(root, request(method, wrap(scope, payload), uid(1503)),
                             request(method, wrap(wrong_theme, payload), uid(1504)))
        result = responses[uid(1503)]["result"]
        for artifact in (result["model_artifact"], result["report_artifact"]):
            encoded = artifact["utf8"].encode()
            self.assertEqual(sha256(encoded).hexdigest(), artifact["sha256"])
            self.assertEqual(str(len(encoded)), artifact["byte_length"])
        report = json.loads(result["report_artifact"]["utf8"])
        self.assertEqual(report["model_sha256"], result["model_artifact"]["sha256"])
        self.assertIn("SYNTHETIC_EVIDENCE", report["failures"])
        self.assertEqual(report["candidate"]["decisive_accuracy"], 1.0)
        self.assertIs(report["activation_eligible"], False)
        self.assertEqual(responses[uid(1504)]["error"]["data"]["subcode"], "THEME_MISMATCH")

    def test_reference_fit_reads_both_allowlisted_derivatives_through_rpc(self):
        scope = suite_scope()
        derivatives = InMemoryDerivatives()
        source = derivatives.image("source", (0.388572859,) * 3)
        reference = derivatives.image("reference", (0.53709873,) * 3)
        artifacts = [source["artifact"], reference["artifact"]]
        recipe = make_recipe(scope)
        payload = {
            "source_image": source, "reference_image": reference, "base_recipe": recipe,
            "base_recipe_digest": canonical_digest(recipe), "reference_id": uid(900),
            "options": {"allowed_facets": ["exposure"], "strength": 1},
            "fit_bounds": {}, "source_time": {"ticks": "0", "timescale": 1}, "global_lut_vertices": None,
        }
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            attempt = staged(root, scope, artifacts)
            for artifact in artifacts:
                (attempt / artifact["relative_path"]).write_bytes(derivatives.data[artifact["sha256"]])
            fit_id, describe_id, look_id = uid(1001), uid(1002), uid(1004)
            descriptor_scope = scope | {"attempt_id": uid(1003)}
            descriptor_attempt = staged(root, descriptor_scope, [source["artifact"]])
            data = derivatives.data[source["artifact"]["sha256"]]
            (descriptor_attempt / source["artifact"]["relative_path"]).write_bytes(data)
            look_scope = scope | {"job_id": uid(1005), "attempt_id": uid(1006)}
            look_attempt = staged(root, look_scope, artifacts)
            for artifact in artifacts:
                (look_attempt / artifact["relative_path"]).write_bytes(derivatives.data[artifact["sha256"]])
            response = call(
                root,
                request("reference.fit", wrap(scope, payload), fit_id),
                request("analysis.describe", wrap(descriptor_scope, {"image": source}), describe_id),
                request("reference.fit", wrap(look_scope, payload | {"fit_version": LOOK_FIT_VERSION}), look_id),
            )
            self.assertEqual(sha256((attempt / source["artifact"]["relative_path"]).read_bytes()).hexdigest(),
                             source["artifact"]["sha256"])
        self.assertEqual(response[fit_id]["result"]["changed_parameter_paths"], ["/global_ops/0/params/ev"])
        self.assertAlmostEqual(response[fit_id]["result"]["candidate_ops"][0]["params"]["ev"], 0.95, delta=0.08)
        self.assertAlmostEqual(response[describe_id]["result"]["descriptor"]["mean_y"], 0.125, places=6)
        self.assertEqual(response[look_id]["result"]["fit_version"], LOOK_FIT_VERSION)
        self.assertEqual(response[look_id]["result"]["fit_status"], "matched")

    def test_staged_artifact_guards_reject_traversal_symlink_and_byte_mismatch(self):
        scope = suite_scope()
        derivatives = InMemoryDerivatives()
        image = derivatives.image("source", (0.25, 0.3, 0.35))
        ref = image["artifact"]
        expected = derivatives.data[ref["sha256"]]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            outside = root / "unrelated.bin"
            outside.write_bytes(expected)
            requests = []
            for index, attack, expected_error in (
                (1, "traversal", "E_OUT_OF_SCOPE"),
                (2, "symlink", "E_IO"),
                (3, "mismatch", "E_IO"),
                (4, "unlisted", "E_OUT_OF_SCOPE"),
            ):
                attempt_scope = scope | {"attempt_id": uid(1100 + index)}
                artifact = dict(ref)
                attempt = staged(root, attempt_scope, [] if attack == "unlisted" else [artifact])
                if attack == "traversal":
                    artifact["relative_path"] = "../source.rgba"
                elif attack == "symlink":
                    (attempt / artifact["relative_path"]).symlink_to(outside)
                elif attack == "mismatch":
                    (attempt / artifact["relative_path"]).write_bytes(b"\0" * len(expected))
                else:
                    (attempt / artifact["relative_path"]).write_bytes(expected)
                identifier = uid(1200 + index)
                message = request("analysis.describe", wrap(attempt_scope, {"image": image | {"artifact": artifact}}),
                                  identifier)
                requests.append((message, expected_error))
            response = call(root, *(message for message, _ in requests))
            self.assertEqual(outside.read_bytes(), expected)
        for message, expected_error in requests:
            error = response[message["id"]]["error"]
            self.assertEqual(error["data"]["code"], expected_error)
            self.assertNotIn("unrelated.bin", json.dumps(error))

    def test_recorded_siblings_are_bound_to_native_ids_and_cancelled_work_never_succeeds(self):
        scope = suite_scope()
        slow_scope = scope | {"attempt_id": uid(1301)}
        stale_scope = scope | {"attempt_id": uid(1302)}
        payload = {
            "adapter_id": "recorded_mock_v1", "context": recorded_context(scope), "fixture_id": "contrast_pair",
            "proposal_id": uid(1303), "candidate_ids": [uid(1304), uid(1305)],
        }
        cancel = {
            "schema_version": "1.0.0", "job_id": slow_scope["job_id"], "attempt_id": slow_scope["attempt_id"],
            "reason": "user_requested",
        }
        pair_id, slow_id, cancel_id, stale_id = map(uid, (1306, 1307, 1308, 1309))
        with tempfile.TemporaryDirectory() as directory:
            response = call(
                Path(directory),
                request("planner.propose", wrap(scope, payload), pair_id),
                request("planner.propose",
                        wrap(slow_scope, payload | {"fixture_id": "slow_cancel", "candidate_ids": [uid(1310)]}), slow_id),
                request("worker.cancel", cancel, cancel_id),
                request("planner.propose",
                        wrap(stale_scope, payload | {"context": recorded_context(scope) | {"project_revision": "6"}}),
                        stale_id),
            )
        pair = response[pair_id]["result"]
        self.assertIs(pair["planner_identity"]["is_mock"], True)
        self.assertEqual(pair["expected_project_revision"], scope["project_revision"])
        self.assertEqual(pair["proposal_id"], payload["proposal_id"])
        self.assertEqual([entry["candidate_id"] for entry in pair["candidates"]], payload["candidate_ids"])
        self.assertEqual([entry["edits"][0]["value"] for entry in pair["candidates"]], [0.9, 1.1])
        self.assertEqual(response[slow_id]["error"]["data"]["code"], "E_CANCELLED")
        self.assertEqual(response[cancel_id]["result"]["already_terminal"], False)
        self.assertEqual(response[cancel_id]["result"]["acknowledged"], True)
        self.assertEqual(response[stale_id]["error"]["data"]["code"], "E_STALE_CONTEXT")

    def test_worker_cancel_after_success_reports_already_terminal(self):
        scope = suite_scope()
        payload = {
            "adapter_id": "recorded_mock_v1", "context": recorded_context(scope), "fixture_id": "contrast_single",
            "proposal_id": uid(1700), "candidate_ids": [uid(1701)],
        }
        cancel = {
            "schema_version": "1.0.0", "job_id": scope["job_id"], "attempt_id": scope["attempt_id"],
            "reason": "user_requested",
        }
        with tempfile.TemporaryDirectory() as directory, ThreadPoolExecutor(max_workers=1) as reader:
            worker = [sys.executable, "-m", "themegrade_worker", "--staging-root", directory]
            with subprocess.Popen(worker, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
                def exchange(message, expects_progress=False):
                    process.stdin.write(pack(message))
                    process.stdin.flush()
                    reply = reader.submit(read_frame, process.stdout).result(timeout=5)
                    if expects_progress:
                        self.assertEqual(reply["method"], "worker.progress")
                        self.assertEqual(reply["params"]["job_id"], scope["job_id"])
                        self.assertEqual(reply["params"]["attempt_id"], scope["attempt_id"])
                        self.assertEqual(reply["params"]["stage"], "compute")
                        self.assertEqual(reply["params"]["event_sequence"], "1")
                        reply = reader.submit(read_frame, process.stdout).result(timeout=5)
                    self.assertEqual(reply["id"], message["id"])
                    return reply["result"]

                try:
                    exchange(request("worker.hello", HELLO))
                    completed = exchange(request("planner.propose", wrap(scope, payload), uid(1702)),
                                         expects_progress=True)
                    self.assertEqual(completed["proposal_id"], payload["proposal_id"])
                    status = exchange(request("worker.cancel", cancel, uid(1703)))
                    self.assertIs(status["already_terminal"], True)
                    self.assertIs(status["acknowledged"], True)
                    process.stdin.close()
                    self.assertEqual(process.wait(timeout=5), 0)
                    self.assertEqual(process.stdout.read(), b"")
                    self.assertEqual(process.stderr.read(), b"")
                finally:
                    if process.poll() is None:
                        process.kill()


if __name__ == "__main__":
    unittest.main()
