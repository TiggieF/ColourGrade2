from hashlib import sha256
from math import log2
import struct
import unittest
from unittest import mock

from themegrade_worker.contracts import WorkerError, canonical_digest, operations
from themegrade_worker.contracts import recipe as check_recipe
from themegrade_worker import reference
from themegrade_worker.reference import LOOK_FIT_VERSION, SCENE_FIT_VERSION, fit
from themegrade_worker.retrieval import describe, retrieve
from test_protocol import suite_scope, uid


class InMemoryDerivatives:
    def __init__(self):
        self.data = {}

    def image(self, role, rgb, *, alpha=1, profile="srgb_display_v1"):
        return self.rgba(role, [(*rgb, alpha)], 1, 1, profile=profile)

    def rgba(self, role, samples, width, height, *, profile="srgb_display_v1"):
        data = b"".join(struct.pack("<4f", *sample) for sample in samples)
        digest = sha256(data).hexdigest()
        self.data[digest] = data
        return {
            "artifact": {
                "sha256": digest, "relative_path": f"inputs/{role}.rgba", "byte_length": str(len(data)),
                "media_type": "application/x-themegrade-rgbaf32le", "role": role,
            },
            "width": width, "height": height, "profile_id": profile, "sample_encoding": "encoded",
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
        self.assertNotIn("fit_version", result)

        payload["options"]["strength"] = 0
        unchanged = fit(payload, scope, access, no_cancel)
        self.assertEqual(unchanged["candidate_ops"], recipe["global_ops"])
        self.assertEqual(unchanged["edits"], [])


class ClearerPhotoTests(unittest.TestCase):
    """N21: a photo's own sharpening travels in its recipe. The worker checks it and plans colour as before."""

    def test_optional_detail_is_checked(self):
        detail = {"sharpness": 1, "texture": 0.5, "blur": 1.25, "edge": 4000, "grain": 0.004, "noise": [0.004] * 8}
        recipe = {**make_recipe(suite_scope()), "detail": detail}
        self.assertIs(check_recipe(recipe), recipe)
        for change in ({"blur": 4}, {"edge": 0}, {"edge": 10.5}, {"noise": [0.004]}, {"noise": [2] * 8}, {"texture": None}, {"extra": 1}):
            with self.assertRaises(Exception, msg=str(change)):
                check_recipe({**recipe, "detail": {**detail, **change}})
        with self.assertRaises(Exception):
            check_recipe({**recipe, "detail": None})


class StrengthBlendTests(unittest.TestCase):
    """N11-T01: the app shows strength live by blending the full-strength fit itself.
    That is only honest if the worker's fit at strength s is exactly base + s * (fit(1) - base)."""

    CONTROLS = [(0, "ev", None), (1, "warmth", None), (1, "tint", None), (2, "amount", None),
                (3, "y", 1), (3, "y", 3), (4, "shadow_rgb", 0), (4, "shadow_rgb", 1), (4, "shadow_rgb", 2),
                (5, "amount", None)]

    def value(self, ops, control):
        index, name, component = control
        values = ops[index]["params"][name]
        return values if component is None else values[component]

    def check(self, payload, scope, access):
        base = payload["base_recipe"]["global_ops"]
        payload["options"]["strength"] = 1
        full = fit(payload, scope, access, no_cancel)["candidate_ops"]
        self.assertTrue(any(self.value(full, c) != self.value(base, c) for c in self.CONTROLS))
        for strength in (0.4, 0.7):
            payload["options"]["strength"] = strength
            blended = fit(payload, scope, access, no_cancel)["candidate_ops"]
            for control in self.CONTROLS:
                low, high = self.value(base, control), self.value(full, control)
                self.assertAlmostEqual(self.value(blended, control), low + strength * (high - low), delta=1e-12,
                                       msg=f"{control} at {strength}")

    def test_baseline_fit_blends_linearly(self):
        scope = suite_scope()
        access = InMemoryDerivatives()
        recipe = make_recipe(scope, exposure=0.25)
        recipe["global_ops"][2]["params"]["amount"] = 1.1
        source = access.rgba("source", [(0.2 + 0.6 * (i % 8) / 7, 0.35, 0.3 + 0.2 * (i % 3) / 2, 1) for i in range(256)],
                             16, 16)
        reference = access.rgba("reference", [(0.45, 0.4 + 0.5 * (i % 8) / 7, 0.6, 1) for i in range(256)], 16, 16)
        payload = {
            "source_image": source, "reference_image": reference,
            "base_recipe": recipe, "base_recipe_digest": canonical_digest(recipe),
            "reference_id": uid(900),
            "options": {"allowed_facets": ["contrast", "exposure", "palette", "saturation"], "strength": 1},
            "fit_bounds": {}, "source_time": {"ticks": "0", "timescale": 1}, "global_lut_vertices": None,
        }
        self.check(payload, scope, access)

    def test_look_fit_blends_linearly(self):
        scope = suite_scope()
        access = InMemoryDerivatives()
        recipe = make_recipe(scope)
        source = access.rgba("source", [(0.15 + 0.7 * (i % 16) / 15, 0.3 + 0.4 * (i % 5) / 4, 0.35, 1)
                                        for i in range(4096)], 64, 64)
        reference = access.rgba("reference", [(0.3, 0.2 + 0.6 * (i % 16) / 15, 0.55 + 0.3 * (i % 7) / 6, 1)
                                              for i in range(4096)], 64, 64)
        payload = {
            "source_image": source, "reference_image": reference,
            "base_recipe": recipe, "base_recipe_digest": canonical_digest(recipe),
            "reference_id": uid(900),
            "options": {"allowed_facets": ["contrast", "exposure", "palette", "saturation", "shadow_colour"],
                        "strength": 1},
            "fit_bounds": {}, "source_time": {"ticks": "0", "timescale": 1}, "global_lut_vertices": None,
            "fit_version": LOOK_FIT_VERSION,
        }
        self.check(payload, scope, access)

    def test_scene_fit_blends_linearly(self):
        scope = suite_scope()
        access = InMemoryDerivatives()
        recipe = make_recipe(scope, exposure=0.25)
        payload = scene_payload(access, recipe, ["contrast", "exposure", "palette", "saturation", "shadow_colour"])
        self.check(payload, scope, access)


def scene_payload(access, recipe, facets, *, strength=1, source=None, reference=None):
    """Two gradients that share no colours: the reference is dark, strong and blue, the source light and warm."""
    source = source or access.rgba("source", [(0.35 + 0.5 * (i % 64) / 63, 0.3 + 0.45 * (i // 64) / 63, 0.3, 1)
                                              for i in range(4096)], 64, 64)
    reference = reference or access.rgba("reference", [(0.02 + 0.1 * (i % 64) / 63, 0.05 + 0.2 * (i // 64) / 63,
                                                        0.1 + 0.35 * (i // 64) / 63, 1) for i in range(4096)], 64, 64)
    return {
        "source_image": source, "reference_image": reference, "base_recipe": recipe,
        "base_recipe_digest": canonical_digest(recipe), "reference_id": uid(900),
        "options": {"allowed_facets": facets, "strength": strength}, "fit_bounds": {},
        "source_time": {"ticks": "0", "timescale": 1}, "global_lut_vertices": None, "fit_version": SCENE_FIT_VERSION,
    }


class SceneFitTests(unittest.TestCase):
    """N14: the look of a photo of something else."""

    ALL = ["contrast", "exposure", "highlight_softness", "palette", "saturation", "shadow_colour", "shadow_depth"]

    def setUp(self):
        self.scope = suite_scope()
        self.access = InMemoryDerivatives()
        self.recipe = make_recipe(self.scope)

    def run_fit(self, payload):
        return fit(payload, self.scope, self.access, no_cancel)

    def test_a_different_scene_is_not_copied_tone_for_tone(self):
        payload = scene_payload(self.access, self.recipe, self.ALL)
        result = self.run_fit(payload)
        self.assertEqual((result["fit_version"], result["fit_status"]), (SCENE_FIT_VERSION, "matched"))
        self.assertLess(result["fit_same_scene"], 0.05)
        self.assertLess(result["candidate_ops"][0]["params"]["ev"], 0)
        compared = self.run_fit(payload | {"fit_version": LOOK_FIT_VERSION})
        # A direct comparison turns the light, warm picture as dark and blue as its limits allow.
        self.assertLess(compared["candidate_ops"][1]["params"]["warmth"], -0.3)
        self.assertGreater(result["candidate_ops"][1]["params"]["warmth"], -0.15)
        self.assertEqual(result, self.run_fit(payload))

    def test_the_same_picture_is_still_compared_directly(self):
        def picture(gain):
            return [tuple(min(1, gain * channel) for channel in
                          (0.15 + 0.5 * (i % 64) / 63, 0.2 + 0.4 * (i // 64) / 63, 0.25 + 0.2 * ((i // 8) % 8) / 7)) + (1,)
                    for i in range(4096)]

        payload = scene_payload(self.access, self.recipe, self.ALL, source=self.access.rgba("source", picture(1), 64, 64),
                                reference=self.access.rgba("reference", picture(1.2), 64, 64))
        result = self.run_fit(payload)
        compared = self.run_fit(payload | {"fit_version": LOOK_FIT_VERSION})
        self.assertGreater(result["fit_same_scene"], 0.9)
        self.assertAlmostEqual(result["candidate_ops"][0]["params"]["ev"], compared["candidate_ops"][0]["params"]["ev"], delta=0.05)

    def test_only_chosen_parts_and_bounds_change(self):
        everything = self.run_fit(scene_payload(self.access, self.recipe, self.ALL))
        payload = scene_payload(self.access, self.recipe, ["exposure"])
        result = self.run_fit(payload)
        self.assertEqual(result["candidate_ops"][1:], self.recipe["global_ops"][1:])
        self.assertEqual(result["changed_parameter_paths"], ["/global_ops/0/params/ev"])
        # The look is read whole, so choosing one part gives that part of the whole answer.
        self.assertAlmostEqual(result["candidate_ops"][0]["params"]["ev"], everything["candidate_ops"][0]["params"]["ev"])
        payload["fit_bounds"] = {"/global_ops/0/params/ev": [-0.05, 0.05]}
        self.assertEqual(self.run_fit(payload)["candidate_ops"][0]["params"]["ev"], -0.05)

    def test_other_readings_are_offered_only_for_another_scene(self):
        """N31: one photo of another scene can't settle the look, so readings that differ clearly come with it."""
        shown = self.run_fit(scene_payload(self.access, self.recipe, self.ALL))
        self.assertTrue(shown["fit_alternatives"] and shown["fit_choice_reason"] in ("warmth", "strength"))
        # Every reading is made; only those that look clearly different are offered.
        with mock.patch.object(reference, "CHOICE_DIFFERENCE", 0):
            result = self.run_fit(scene_payload(self.access, self.recipe, self.ALL))
        kinds = [item["kind"] for item in result["fit_alternatives"]]
        self.assertEqual(kinds, ["careful", "stronger", "warmth_is_light", "warmth_is_edit"])
        self.assertEqual(result["fit_choice_reason"], "warmth")
        self.assertLess(len(shown["fit_alternatives"]), len(kinds))
        for item in result["fit_alternatives"]:
            self.assertNotEqual(item["candidate_ops"], result["candidate_ops"])
            operations(item["candidate_ops"])
        light = next(item for item in result["fit_alternatives"] if item["kind"] == "warmth_is_light")
        self.assertEqual(light["candidate_ops"][1], self.recipe["global_ops"][1])
        edit = next(item for item in result["fit_alternatives"] if item["kind"] == "warmth_is_edit")
        compared = self.run_fit(scene_payload(self.access, self.recipe, self.ALL) | {"fit_version": LOOK_FIT_VERSION})
        # Taking the warmth as part of the edit copies the reference's colour as a direct comparison would.
        self.assertAlmostEqual(edit["candidate_ops"][1]["params"]["warmth"], compared["candidate_ops"][1]["params"]["warmth"],
                               delta=0.05)
        self.assertEqual(shown, self.run_fit(scene_payload(self.access, self.recipe, self.ALL)))
        # Without the palette there is no question about warmth, and unchosen parts never move.
        exposure = self.run_fit(scene_payload(self.access, self.recipe, ["exposure"]))
        for item in exposure.get("fit_alternatives", []):
            self.assertNotIn(item["kind"], ("warmth_is_light", "warmth_is_edit"))
            self.assertEqual(item["candidate_ops"][1:], self.recipe["global_ops"][1:])
        # Strength applies to every reading as it does to the first.
        with mock.patch.object(reference, "CHOICE_DIFFERENCE", 0):
            half = self.run_fit(scene_payload(self.access, self.recipe, self.ALL, strength=0.5))
        for item in half["fit_alternatives"]:
            full = next(other for other in result["fit_alternatives"] if other["kind"] == item["kind"])
            self.assertAlmostEqual(item["candidate_ops"][0]["params"]["ev"], 0.5 * full["candidate_ops"][0]["params"]["ev"])

    def test_the_same_scene_needs_no_choice(self):
        def picture(gain):
            return [tuple(min(1, gain * channel) for channel in
                          (0.15 + 0.5 * (i % 64) / 63, 0.2 + 0.4 * (i // 64) / 63, 0.25 + 0.2 * ((i // 8) % 8) / 7)) + (1,)
                    for i in range(4096)]

        result = self.run_fit(scene_payload(self.access, self.recipe, self.ALL, source=self.access.rgba("source", picture(1), 64, 64),
                                            reference=self.access.rgba("reference", picture(1.2), 64, 64)))
        self.assertNotIn("fit_alternatives", result)

    def test_zero_strength_weak_evidence_and_regions(self):
        zero = self.run_fit(scene_payload(self.access, self.recipe, self.ALL, strength=0))
        self.assertEqual((zero["fit_status"], zero["candidate_ops"]), ("kept_base_zero_strength", self.recipe["global_ops"]))
        black = self.access.rgba("reference", [(0, 0, 0, 1)] * 4096, 64, 64)
        weak = self.run_fit(scene_payload(self.access, self.recipe, self.ALL, reference=black))
        self.assertEqual((weak["fit_status"], weak["candidate_ops"]), ("kept_base_weak_evidence", self.recipe["global_ops"]))
        self.assertEqual(weak["fit_limited_facets"], self.ALL)
        payload = scene_payload(self.access, self.recipe, self.ALL)
        payload["paired_regions"] = {"source": {}, "reference": {}}
        with self.assertRaises(WorkerError):
            self.run_fit(payload)

    def test_a_bright_photo_is_not_blown_out(self):
        bright = self.access.rgba("source", [(0.80 + 0.19 * (i % 64) / 63, 0.8 + 0.19 * (i // 64) / 63, 0.85, 1)
                                             for i in range(4096)], 64, 64)
        blown = self.access.rgba("reference", [(1, 1, 1, 1) if i % 64 > 26 else (0.6 + 0.3 * (i % 5) / 4, 0.7, 0.75, 1)
                                               for i in range(4096)], 64, 64)
        result = self.run_fit(scene_payload(self.access, self.recipe, self.ALL, source=bright, reference=blown))
        ev = result["candidate_ops"][0]["params"]["ev"]
        self.assertLess(ev, 0.3)


class LookFitTests(unittest.TestCase):
    def setUp(self):
        self.scope = suite_scope()
        self.access = InMemoryDerivatives()
        self.recipe = make_recipe(self.scope)

    def payload(self, source, reference, facets, *, strength=1):
        return {
            "source_image": source, "reference_image": reference,
            "base_recipe": self.recipe, "base_recipe_digest": canonical_digest(self.recipe),
            "reference_id": uid(900), "options": {"allowed_facets": facets, "strength": strength},
            "fit_bounds": {}, "source_time": {"ticks": "0", "timescale": 1},
            "global_lut_vertices": None, "fit_version": LOOK_FIT_VERSION,
        }

    def chart(self, role, groups):
        return self.access.rgba(role, [(*rgb, alpha) for count, rgb, alpha in groups for _ in range(count)],
                                64, 64)

    def test_shadow_match_recovers_bounded_cool_treatment_with_unrelated_bright_content(self):
        def encode(linear):
            return 1.055 * linear**(1 / 2.4) - 0.055

        # The reference uses the neutral shadow's known split-tone renderer weight.
        # Tolerance covers 1/255 encoded output plus the search grid and regularizer.
        y = 0.125
        source_shadow = (encode(y),) * 3
        shadow_rgb = (0, 0, 0.05)
        luma = 0.0722 * shadow_rgb[2]
        weight = 4 * y * (1 - y)**2
        expected = tuple(encode(y + weight * (channel - luma)) for channel in shadow_rgb)
        source = self.chart("source", [(3072, source_shadow, 1), (1024, (0.7, 0.7, 0.7), 1)])
        reference = self.chart("reference", [(3072, expected, 1), (1024, (0.3, 0.64, 0.96), 1)])
        payload = self.payload(source, reference, ["shadow_colour"])
        result = fit(payload, self.scope, self.access, no_cancel)
        self.assertEqual(result["fit_version"], LOOK_FIT_VERSION)
        self.assertEqual(result["fit_status"], "matched")
        self.assertEqual(result["candidate_ops"][:4], self.recipe["global_ops"][:4])
        self.assertEqual(result["candidate_ops"][5:], self.recipe["global_ops"][5:])
        split = result["candidate_ops"][4]["params"]
        self.assertEqual(split["highlight_rgb"], [0, 0, 0])
        red, green, blue = split["shadow_rgb"]
        actual_luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        actual = tuple(encode(y + weight * (channel - actual_luma)) for channel in split["shadow_rgb"])
        for measured, wanted in zip(actual, expected):
            self.assertAlmostEqual(measured, wanted, delta=0.012)
        self.assertEqual([edit["path"] for edit in result["edits"]], ["/global_ops/4/params/shadow_rgb"])
        self.assertLess(result["final_objective"], result["base_objective"])
        self.assertEqual(result, fit(payload, self.scope, self.access, no_cancel))

        del payload["fit_version"]
        with self.assertRaises(WorkerError):
            fit(payload, self.scope, self.access, no_cancel)

    def test_exposure_uses_median_and_keeps_nonidentity_base_controls(self):
        self.recipe = make_recipe(self.scope, exposure=0.25)
        self.recipe["global_ops"][2]["params"]["amount"] = 1.1
        source = self.chart("source", [(3072, (0.388572859,) * 3, 1), (1024, (0.15,) * 3, 1)])
        reference = self.chart("reference", [(3072, (0.58383149,) * 3, 1), (1024, (1,) * 3, 1)])
        payload = self.payload(source, reference, ["exposure", "shadow_colour"])
        result = fit(payload, self.scope, self.access, no_cancel)
        self.assertEqual(result["fit_status"], "matched")
        self.assertEqual(result["fit_limited_facets"], ["shadow_colour"])
        expected_ev = log2(0.18 * (0.30 / 0.18)**(1 / 1.1) / 0.125)
        self.assertAlmostEqual(result["candidate_ops"][0]["params"]["ev"], expected_ev, delta=0.08)
        self.assertEqual(result["candidate_ops"][1:], self.recipe["global_ops"][1:])

        payload["options"]["strength"] = 0
        unchanged = fit(payload, self.scope, self.access, no_cancel)
        self.assertEqual(unchanged["fit_status"], "kept_base_zero_strength")
        self.assertEqual(unchanged["candidate_ops"], self.recipe["global_ops"])

    def test_transparency_and_clipped_samples_do_not_invent_a_match(self):
        source = self.access.image("source", (0.50,) * 3)
        reference = self.chart("reference", [(2048, (1, 0.8, 0.6), 1), (2048, (0.3, 0.4, 0.6), 0)])
        payload = self.payload(source, reference, ["palette", "exposure"])
        result = fit(payload, self.scope, self.access, no_cancel)
        self.assertEqual(result["fit_status"], "kept_base_weak_evidence")
        self.assertEqual(result["fit_limited_facets"], ["exposure", "palette"])
        self.assertEqual(result["candidate_ops"], self.recipe["global_ops"])
        self.assertEqual(result["edits"], [])
        self.assertEqual(result["final_objective"], result["base_objective"])

    def test_exposure_will_not_clip_existing_highlights_to_match_a_brighter_reference(self):
        source = self.chart("source", [(3072, (0.388572859,) * 3, 1), (1024, (0.8,) * 3, 1)])
        reference = self.access.image("reference", (0.7,) * 3)
        result = fit(self.payload(source, reference, ["exposure"]), self.scope, self.access, no_cancel)
        self.assertEqual(result["fit_status"], "matched")
        exposure = result["candidate_ops"][0]["params"]["ev"]
        self.assertGreater(exposure, 0.5)
        self.assertLessEqual(exposure, log2(1 / 0.603827338))
        self.assertEqual(result["diagnostics"]["final"]["pre_clamp_clipped_pixel_fraction"], 0)

    def test_sparse_opaque_support_keeps_enhanced_base_without_changing_classic_rejection(self):
        reference = self.access.image("reference", (0.45,) * 3)
        for opaque_count in (0, 500):
            with self.subTest(opaque_count=opaque_count):
                source = self.chart("source", [(opaque_count, (0.2,) * 3, 1),
                                                (4096 - opaque_count, (0.3,) * 3, 0)])
                payload = self.payload(source, reference, ["exposure"])
                result = fit(payload, self.scope, self.access, no_cancel)
                self.assertEqual(result["fit_status"], "kept_base_weak_evidence")
                self.assertEqual(result["candidate_ops"], self.recipe["global_ops"])
                del payload["fit_version"]
                with self.assertRaises(WorkerError):
                    fit(payload, self.scope, self.access, no_cancel)


    def paired_payload(self, source, reference):
        payload = self.payload(source, reference, ["exposure"])
        payload["paired_regions"] = {
            "source": {"image_sha256": source["artifact"]["sha256"], "bounds_ppm": [0, 0, 1_000_000, 250_000]},
            "reference": {"image_sha256": reference["artifact"]["sha256"],
                          "bounds_ppm": [0, 750_000, 1_000_000, 1_000_000]},
        }
        return payload

    def test_paired_fit_uses_separate_source_and_reference_regions(self):
        source = self.chart("source", [(1024, (0.388572859,) * 3, 1), (3072, (0.65,) * 3, 1)])
        reference = self.chart("reference", [(3072, (0.18,) * 3, 1), (1024, (0.53709873,) * 3, 1)])
        payload = self.paired_payload(source, reference)
        result = fit(payload, self.scope, self.access, no_cancel)
        self.assertEqual(result["fit_status"], "matched")
        self.assertAlmostEqual(result["candidate_ops"][0]["params"]["ev"], 1, delta=0.08)
        self.assertEqual(result["candidate_ops"][1:], self.recipe["global_ops"][1:])
        self.assertEqual(result["paired_regions_sha256"], canonical_digest(payload["paired_regions"]))
        self.assertEqual(result, fit(payload, self.scope, self.access, no_cancel))
        del payload["paired_regions"]
        global_result = fit(payload, self.scope, self.access, no_cancel)
        self.assertLess(global_result["candidate_ops"][0]["params"]["ev"], 0)
        self.assertNotIn("paired_regions_sha256", global_result)

    def test_paired_fit_rejects_wrong_derivatives_bad_geometry_and_baseline_requests(self):
        source = self.chart("source", [(4096, (0.3,) * 3, 1)])
        reference = self.chart("reference", [(4096, (0.5,) * 3, 1)])
        payload = self.paired_payload(source, reference)
        source_region = payload["paired_regions"]["source"]
        source_region["image_sha256"] = reference["artifact"]["sha256"]
        with self.assertRaisesRegex(WorkerError, "different image derivative"):
            fit(payload, self.scope, self.access, no_cancel)
        source_region["image_sha256"] = source["artifact"]["sha256"]
        for bad_bounds in ([250_000, 0, 0, 250_000], [-1, 0, 1_000_000, 250_000], [0, 0, 0.5, 250_000]):
            with self.subTest(bounds=bad_bounds):
                source_region["bounds_ppm"] = bad_bounds
                with self.assertRaises(WorkerError):
                    fit(payload, self.scope, self.access, no_cancel)
        del payload["fit_version"]
        with self.assertRaisesRegex(WorkerError, "Paired regions require Match Look v2"):
            fit(payload, self.scope, self.access, no_cancel)

    def test_paired_fit_holds_base_for_tiny_or_transparent_crop(self):
        source = self.chart("source", [(1024, (0.3,) * 3, 0), (3072, (0.3,) * 3, 1)])
        reference = self.chart("reference", [(4096, (0.5,) * 3, 1)])
        payload = self.paired_payload(source, reference)
        for source_region in ([0, 0, 1_000_000, 250_000], [0, 250_000, 1_000_000, 265_625]):
            with self.subTest(bounds=source_region):
                payload["paired_regions"]["source"]["bounds_ppm"] = source_region
                result = fit(payload, self.scope, self.access, no_cancel)
                self.assertEqual(result["fit_status"], "kept_base_weak_evidence")
                self.assertEqual(result["fit_limited_facets"], ["exposure"])
                self.assertEqual(result["candidate_ops"], self.recipe["global_ops"])
                self.assertEqual(result["edits"], [])
                self.assertEqual(result["diagnostics"]["final"]["pre_clamp_clipped_pixel_fraction"], 0)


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
