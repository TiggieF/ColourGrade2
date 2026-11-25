from hashlib import sha256
import struct
import unittest

from themegrade_worker.contracts import canonical_digest
from themegrade_worker.reference import fit
from themegrade_worker.retrieval import describe, retrieve
from test_protocol import suite_scope, uid


class InMemoryDerivatives:
    def __init__(self):
        self.data = {}

    def image(self, role, rgb, *, alpha=1, profile="srgb_display_v1"):
        data = struct.pack("<4f", *rgb, alpha)
        digest = sha256(data).hexdigest()
        self.data[digest] = data
        return {
            "artifact": {
                "sha256": digest, "relative_path": f"inputs/{role}.rgba", "byte_length": "16",
                "media_type": "application/x-themegrade-rgbaf32le", "role": role,
            },
            "width": 1, "height": 1, "profile_id": profile, "sample_encoding": "encoded",
        }

    def read(self, reference, **_):
        return self.data[reference["sha256"]]


def no_cancel():
    pass


def make_recipe(scope, exposure=0):
    return {
        "schema_version": "1.0.0",
        "engine_version": "tg-color-1",
        "source_asset_id": scope["source_asset_id"],
        "clip_instance_id": scope["clip_instance_id"],
        "input_profile_id": "srgb_display_v1",
        "working_space_id": "linear_rec709_d65",
        "output_profile_id": "srgb_display_v1",
        "global_ops": [
            {"op_id": "exposure", "params": {"ev": exposure}},
            {"op_id": "balance", "params": {"warmth": 0, "tint": 0}},
            {"op_id": "contrast", "params": {"amount": 1}},
            {"op_id": "curve", "params": {"y": [0, 0.25, 0.5, 0.75, 1]}},
            {"op_id": "split_tone", "params": {"shadow_rgb": [0, 0, 0], "highlight_rgb": [0, 0, 0]}},
            {"op_id": "saturation", "params": {"amount": 1}},
        ],
        "global_keyframes": [], "global_lut": None, "local_layers": [], "appearance_locks": [],
    }


class ReferenceTests(unittest.TestCase):
    def test_exposure_fit_is_real_and_freezes_unselected_values(self):
        scope = suite_scope()
        access = InMemoryDerivatives()
        recipe = make_recipe(scope, exposure=0.25)
        payload = {
            "source_image": access.image("source", (0.388572859, ) * 3),
            "reference_image": access.image("reference", (0.53709873, ) * 3),
            "base_recipe": recipe, "base_recipe_digest": canonical_digest(recipe),
            "reference_id": uid(900), "options": {"allowed_facets": ["exposure"], "strength": 1},
            "fit_bounds": {}, "source_time": {"ticks": "0", "timescale": 1},
            "global_lut_vertices": None,
        }
        result = fit(payload, scope, access, no_cancel)
        self.assertAlmostEqual(result["candidate_ops"][0]["params"]["ev"], 0.95, delta=0.08)
        self.assertEqual(result["candidate_ops"][1:], recipe["global_ops"][1:])
        self.assertEqual(result["changed_parameter_paths"], ["/global_ops/0/params/ev"])
        self.assertLess(result["final_objective"], result["base_objective"])
        self.assertEqual(result, fit(payload, scope, access, no_cancel))

        payload["options"]["strength"] = 0
        unchanged = fit(payload, scope, access, no_cancel)
        self.assertEqual(unchanged["candidate_ops"], recipe["global_ops"])
        self.assertEqual(unchanged["edits"], [])


class RetrievalTests(unittest.TestCase):
    def test_video_descriptor_aggregates_pinned_samples_by_coordinate_median(self):
        scope = suite_scope() | {"source_range": {"start": {"ticks": "0", "timescale": 24},
                                                  "end": {"ticks": "3", "timescale": 24}}}
        access = InMemoryDerivatives()
        frames = [access.image("source", (value,) * 3) | {"source_time": {"ticks": str(index), "timescale": 24}}
                  for index, value in enumerate((0.1, 0.388572859, 0.9))]
        descriptor = describe({"images": frames}, scope, access, no_cancel)["descriptor"]
        self.assertAlmostEqual(descriptor["mean_y"], 0.125, places=6)
        self.assertEqual(descriptor["representative_sample_times"], [frame["source_time"] for frame in frames])
        self.assertEqual(descriptor["luminance_histogram"], [0] * 16)
        self.assertEqual(descriptor["hue_histogram"], [0] * 12)
        self.assertEqual(retrieve({"query_descriptor": descriptor, "examples": [], "selected_example_id": None},
                                  scope, access, no_cancel)["examples"], [])

    def test_neutral_descriptor_and_exact_theme_lexical_tiebreak(self):
        scope = suite_scope()
        access = InMemoryDerivatives()
        image = access.image("source", (0.388572859, ) * 3)
        query = describe({"image": image}, scope, access, no_cancel)["descriptor"]
        self.assertAlmostEqual(query["mean_y"], 0.125, places=6)
        self.assertEqual(query["hue_histogram"], [0] * 12)
        self.assertEqual(query["mean_saturation"], 0)
        self.assertEqual(query["source_mean_luminance_class"], "mid")

        def example(identifier, **kwargs):
            return dict(approved_example_id=uid(identifier), theme_id=scope["theme_id"],
                        theme_version_id=scope["theme_version_id"], explicit_theme_approval=True,
                        revoked=False, available=True, descriptor=query) | kwargs

        examples = [
            example(3), example(2, revoked=True), example(5),
            example(1, theme_id=uid(99), descriptor={"untrusted": "never score this"}),
        ]
        payload = {"query_descriptor": query, "selected_example_id": None, "examples": examples}
        result = retrieve(payload, scope, access, no_cancel)["examples"]
        self.assertEqual([row["approved_example_id"] for row in result], [uid(3), uid(5)])
        self.assertEqual([row["weight"] for row in result], [0.5, 0.5])
        self.assertEqual(retrieve(payload | {"examples": []}, scope, access, no_cancel)["examples"], [])


if __name__ == "__main__":
    unittest.main()
