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
            fit_id, describe_id = uid(1001), uid(1002)
            descriptor_scope = scope | {"attempt_id": uid(1003)}
            descriptor_attempt = staged(root, descriptor_scope, [source["artifact"]])
            data = derivatives.data[source["artifact"]["sha256"]]
            (descriptor_attempt / source["artifact"]["relative_path"]).write_bytes(data)
            response = call(
                root,
                request("reference.fit", wrap(scope, payload), fit_id),
                request("analysis.describe", wrap(descriptor_scope, {"image": source}), describe_id),
            )
            self.assertEqual(sha256((attempt / source["artifact"]["relative_path"]).read_bytes()).hexdigest(),
                             source["artifact"]["sha256"])
        self.assertEqual(response[fit_id]["result"]["changed_parameter_paths"], ["/global_ops/0/params/ev"])
        self.assertAlmostEqual(response[fit_id]["result"]["candidate_ops"][0]["params"]["ev"], 0.95, delta=0.08)
        self.assertAlmostEqual(response[describe_id]["result"]["descriptor"]["mean_y"], 0.125, places=6)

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


if __name__ == "__main__":
    unittest.main()
