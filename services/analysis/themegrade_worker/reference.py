"""Bounded deterministic statistical reference fitting (colour contract 05)."""

from copy import deepcopy
from itertools import product

import numpy as np

from .contracts import (
    SCHEMA, canonical_digest, digest, fields, number,
    operations, rational_time, recipe, require, source_range, uid,
)
from .images import LUMINANCE, area_resample, luminance, read_image, srgb_decode, srgb_encode

LUT_F32 = "application/x-themegrade-lut-rgbf32le"
IDENTITY_CURVE = [0, 0.25, 0.5, 0.75, 1]
# facet, operation index, parameter name, vector position, radius, engine bounds
CONTROLS = (
    ("exposure", 0, "ev", None, 1.0, (-4, 4)),
    ("palette", 1, "warmth", None, 0.5, (-1, 1)),
    ("palette", 1, "tint", None, 0.5, (-1, 1)),
    ("contrast", 2, "amount", None, 0.25, (0.5, 1.5)),
    ("shadow_depth", 3, "y", 1, 0.1, (0, 1)),
    ("highlight_softness", 3, "y", 3, 0.1, (0, 1)),
    ("saturation", 5, "amount", None, 0.5, (0, 2)),
)
FACETS = {control[0] for control in CONTROLS}


def _resolve_keyframes(base_recipe, source_time):
    base = base_recipe["global_ops"]
    keyframes = base_recipe["global_keyframes"]
    previous = None
    previous_time = None
    for keyframe in keyframes:
        timestamp = rational_time(keyframe["source_time"])
        if source_time == timestamp:
            return deepcopy(keyframe["ops"])
        if timestamp > source_time:
            if previous is None:
                return deepcopy(base)
            if previous["interpolation"] == "hold":
                return deepcopy(previous["ops"])
            fraction = float((source_time - previous_time) / (timestamp - previous_time))
            lower = previous["ops"]
            upper = keyframe["ops"]

            def blend(a, b):
                if type(a) is list:
                    return [left + fraction * (right - left) for left, right in zip(a, b)]
                return a + fraction * (b - a)

            return [
                {"op_id": after["op_id"], "params": {
                    name: blend(before["params"][name], value)
                    for name, value in after["params"].items()
                }}
                for before, after in zip(lower, upper)
            ]
        previous = keyframe
        previous_time = timestamp
    return deepcopy(base if previous is None else previous["ops"])


def _lut_parameters(lut_ref, supplied, access):
    if lut_ref is None:
        require(supplied is None, "LUT vertices supplied for a recipe with no LUT.", "E_OUT_OF_SCOPE")
        return None
    require(supplied is not None, "Verified LUT vertices are required for this base recipe.", "E_OUT_OF_SCOPE")
    fields(supplied, {"manifest", "artifact"})
    manifest = fields(supplied["manifest"], {
        "schema_version", "artifact_type", "size", "input_domain", "output_domain", "vertex_order",
        "vertex_format", "vertex_blob_sha256", "source_file_sha256",
    })
    size = lut_ref["size"]
    require(manifest["schema_version"] == SCHEMA and manifest["artifact_type"] == "lut3d"
            and type(manifest["size"]) is int and manifest["size"] == size
            and manifest["input_domain"] == "srgb_encoded_v1" and manifest["output_domain"] == "srgb_encoded_v1"
            and manifest["vertex_order"] == "r_fastest" and manifest["vertex_format"] == "rgb_float32le",
            "LUT manifest is incompatible.")
    digest(manifest["vertex_blob_sha256"])
    if manifest["source_file_sha256"] is not None:
        digest(manifest["source_file_sha256"])
    require(canonical_digest(manifest) == lut_ref["sha256"], "LUT manifest differs from the frozen base.", "E_OUT_OF_SCOPE")
    artifact = fields(supplied["artifact"], {"sha256", "byte_length", "relative_path", "role", "media_type"})
    require(manifest["vertex_blob_sha256"] == artifact["sha256"],
            "LUT manifest does not bind the supplied vertices.", "E_OUT_OF_SCOPE")
    data = access.read(artifact, expected_size=size**3 * 12, media_type=LUT_F32, roles={"source"})
    vertices = np.frombuffer(data, dtype="<f4").astype(np.float64).reshape((-1, 3))
    require(bool(((vertices >= 0) & (vertices <= 1)).all()), "LUT vertices must be finite numbers in [0,1].")
    return size, float(lut_ref["strength"]), vertices


def _lut_apply(rgb, size, strength, vertices):
    bounded = rgb.clip(0, 1)
    clipped_channels = int(np.count_nonzero(rgb != bounded))
    position = srgb_encode(bounded) * (size - 1)
    index = np.minimum(position.astype(np.int64), size - 2)
    fraction = position - index
    result = np.zeros_like(rgb)
    for r, g, b in product((0, 1), repeat=3):
        corner = (r, g, b)
        weight = np.prod(np.where(corner, fraction, 1 - fraction), axis=-1)
        coordinates = index + corner
        lookup = coordinates[:, 0] + size * (coordinates[:, 1] + size * coordinates[:, 2])
        result += weight[:, None] * vertices[lookup]
    return (1 - strength) * rgb + strength * srgb_decode(result), clipped_channels


def _render(source, ops, lut):
    exposure, balance, contrast, curve, split, saturation = (entry["params"] for entry in ops)
    rgb = source * (2 ** exposure["ev"])
    if (warmth := balance["warmth"]) != 0 or balance["tint"] != 0:
        tint = balance["tint"]
        gains = np.array([2 ** (0.25 * warmth - 0.125 * tint), 2 ** (0.25 * tint),
                          2 ** (-0.25 * warmth - 0.125 * tint)])
        rgb *= gains / luminance(gains)
    if (amount := contrast["amount"]) != 1:
        scale = (np.maximum(luminance(rgb), 1e-8) / 0.18) ** (amount - 1)
        rgb *= scale[:, None]
    if (values := curve["y"]) != IDENTITY_CURVE:
        encoded = srgb_encode(rgb)
        index = np.clip(np.floor(encoded * 4), 0, 3).astype(np.int64)
        ordinates = np.array(values, dtype=np.float64)
        mapped = ordinates[index] + (ordinates[index + 1] - ordinates[index]) * (encoded * 4 - index)
        rgb = srgb_decode(mapped)
    if any(split["shadow_rgb"]) or any(split["highlight_rgb"]):
        shadow = np.array(split["shadow_rgb"])
        highlight = np.array(split["highlight_rgb"])
        y = luminance(rgb).clip(0, 1)
        rgb += (4 * y * (1 - y)**2)[:, None] * (shadow - luminance(shadow))
        rgb += (4 * y**2 * (1 - y))[:, None] * (highlight - luminance(highlight))
    if (amount := saturation["amount"]) != 1:
        y = luminance(rgb)[:, None]
        rgb = y + amount * (rgb - y)
    lut_clipped = 0
    if lut is not None and lut[1] != 0:
        rgb, lut_clipped = _lut_apply(rgb, *lut)
    diagnostics = {
        "pre_clamp_clipped_pixel_fraction": float(((rgb < 0) | (rgb > 1)).any(axis=-1).mean()),
        "negative_channels": int(np.count_nonzero(rgb < 0)),
        "above_one_channels": int(np.count_nonzero(rgb > 1)),
        "lut_domain_clipped": lut_clipped,
    }
    return rgb.clip(0, 1), diagnostics


def _stats(rgb):
    y = luminance(rgb)
    quantiles = np.quantile(y, [0.05, 0.25, 0.5, 0.75, 0.95], method="linear")
    log_quantiles = np.log2(np.maximum(quantiles, 1e-4))
    chromaticity = (rgb / np.maximum(rgb.sum(axis=-1), 1e-8)[:, None]).mean(axis=0)
    chroma = np.sqrt(((rgb - y[:, None])**2).mean(axis=-1)).mean()
    return log_quantiles, chromaticity, chroma


def _points(pixels):
    small = area_resample(pixels, 64, 64).reshape((-1, 4))
    opaque = small[small[:, 3] >= 0.99, :3]
    require(len(opaque) >= 1024, "A reference fit requires at least 1024 opaque analysis samples per image.",
            "E_UNSUPPORTED_MEDIA")
    return opaque


def _path(control, include_component=True):
    _, index, name, component, _, _ = control
    base_path = f"/global_ops/{index}/params/{name}"
    return f"{base_path}/{component}" if include_component and component is not None else base_path


def _get(ops, control):
    _, index, name, component, _, _ = control
    values = ops[index]["params"][name]
    return values if component is None else values[component]


def _set(ops, control, value):
    _, index, name, component, _, _ = control
    params = ops[index]["params"]
    if component is None:
        params[name] = value
    else:
        params[name][component] = value


def _bounds(base_ops, controls, supplied):
    fields(supplied, set(), {_path(control) for control in controls})
    bounds = {}
    for control in controls:
        _, index, name, component, width, limits = control
        original = _get(base_ops, control)
        if component is not None:
            ordinates = base_ops[index]["params"][name]
            limits = (ordinates[component - 1], ordinates[component + 1])
        low, high = max(limits[0], original - width), min(limits[1], original + width)
        path = _path(control)
        if path in supplied:
            narrowed = supplied[path]
            require(type(narrowed) is list and len(narrowed) == 2
                    and all(type(x) in (int, float) for x in narrowed)
                    and low <= narrowed[0] <= original <= narrowed[1] <= high,
                    "Fit bounds must narrow the permitted interval and contain the base value.", "E_CONFLICT")
            low, high = narrowed
        bounds[path] = (float(low), float(high))
    return bounds


def fit(payload, scope, access, check_cancel):
    fields(payload, {"source_image", "reference_image", "base_recipe", "base_recipe_digest",
                     "reference_id", "options", "fit_bounds", "source_time", "global_lut_vertices"})
    reference_id = uid(payload["reference_id"])
    base = recipe(payload["base_recipe"])
    base_digest = digest(payload["base_recipe_digest"])
    require(base["source_asset_id"] == scope["source_asset_id"] and base["clip_instance_id"] == scope["clip_instance_id"]
            and canonical_digest(base) == base_digest,
            "The base recipe differs from the frozen source or clip.", "E_OUT_OF_SCOPE")
    source_time = rational_time(payload["source_time"])
    if scope["source_range"] is not None:
        start, end = scope["source_range"]["start"], scope["source_range"]["end"]
        require(rational_time(start) <= source_time < rational_time(end),
                "The selected source time is outside the frozen range.", "E_OUT_OF_SCOPE")
    options = fields(payload["options"], {"allowed_facets", "strength"})
    facets = options["allowed_facets"]
    require(type(facets) is list and 1 <= len(facets) <= 7 and all(type(facet) is str for facet in facets)
            and len(set(facets)) == len(facets), "Reference facet list must be nonempty and unique.")
    require("skin_treatment" not in facets, "Automatic skin-treatment matching is unavailable.", "E_OUT_OF_SCOPE")
    require(set(facets) <= FACETS, "Unknown reference-fit facet.")
    strength = number(options["strength"], 0, 1)
    controls = [control for control in CONTROLS if control[0] in facets]
    base_ops = _resolve_keyframes(base, source_time)
    bounds = _bounds(base_ops, controls, payload["fit_bounds"])
    lut = _lut_parameters(base["global_lut"], payload["global_lut_vertices"], access)
    check_cancel()
    source_image, reference_image = (payload[name] for name in ("source_image", "reference_image"))
    source_pixels, _ = read_image(source_image, access, {"source", "preview"})
    require(source_image["profile_id"] == base["input_profile_id"],
            "Source profile differs from the frozen recipe.", "E_OUT_OF_SCOPE")
    if source_image["sample_encoding"] == "working_linear":
        require(source_image["linear_provenance"]["source_sha256"] == scope["source_sha256"],
                "Working-linear source digest does not match the job scope.", "E_OUT_OF_SCOPE")
    if source_image.get("source_time") is not None:
        require(source_time == rational_time(source_image["source_time"]),
                "Source derivative time differs from the selected sample.", "E_OUT_OF_SCOPE")
    source = _points(source_pixels)
    del source_pixels
    check_cancel()
    reference_pixels, _ = read_image(reference_image, access, {"reference", "preview"})
    target = _stats(_points(reference_pixels).clip(0, 1))
    del reference_pixels

    cache = {}
    initial = [_get(base_ops, control) for control in controls]

    def measure(candidate):
        check_cancel()
        values = tuple(_get(candidate, control) for control in controls)
        if values not in cache:
            rendered, diagnostics = _render(source, candidate, lut)
            log_quantiles, chromaticity, chroma = _stats(rendered)
            penalty = sum(((value - old) / control[4])**2 for value, old, control in zip(values, initial, controls))
            objective = (
                ((log_quantiles - target[0])**2).mean()
                + 10 * ((chromaticity - target[1])**2).sum()
                + 4 * (chroma - target[2])**2
                + 0.05 * penalty
                + 20 * diagnostics["pre_clamp_clipped_pixel_fraction"]
            )
            require(bool(np.isfinite(objective)), "Reference objective is nonfinite.", "E_UNSUPPORTED_MEDIA")
            cache[values] = float(objective), diagnostics
        return cache[values]

    base_objective, base_diagnostics = measure(base_ops)
    candidate = deepcopy(base_ops)
    for grid_size in (5, 9, 17):
        for control, anchor in zip(controls, initial):
            low, high = bounds[_path(control)]
            if low == high:
                continue
            values = sorted(set(np.linspace(low, high, grid_size).tolist() + [_get(candidate, control), anchor]))
            measured = []
            for candidate_value in values:
                _set(candidate, control, candidate_value)
                measured.append((measure(candidate)[0], candidate_value))
            minimum = min(score for score, _ in measured)
            tied = (value for score, value in measured if score <= minimum + 1e-12)
            _set(candidate, control, min(tied, key=lambda value: (abs(value - anchor), value)))

    fitted_objective, _ = measure(candidate)
    for control, anchor in zip(controls, initial):
        _set(candidate, control, anchor + strength * (_get(candidate, control) - anchor))
    operations(candidate)
    final_objective, final_diagnostics = measure(candidate)
    if base_objective - final_objective < 1e-6:
        candidate, final_objective, final_diagnostics = base_ops, base_objective, base_diagnostics

    changed = [_path(control) for control in controls if _get(candidate, control) != _get(base_ops, control)]
    edits = {}
    for control in controls:
        if _path(control) in changed:
            _, index, name, _, _, _ = control
            path = _path(control, include_component=False)
            edits[path] = {
                "edit_type": "set_global_parameter", "path": path,
                "value": candidate[index]["params"][name], "purpose": "aesthetic",
            }

    return {
        "schema_version": SCHEMA, "reference_id": reference_id,
        "candidate_ops": candidate, "edits": list(edits.values()), "changed_parameter_paths": changed,
        "base_objective": base_objective, "fitted_objective": fitted_objective, "final_objective": final_objective,
        "diagnostics": {"base": base_diagnostics, "final": final_diagnostics, "objective_evaluations": len(cache)},
        "options": options, "fit_bounds": {path: list(interval) for path, interval in bounds.items()},
        "base_recipe_digest": base_digest, "source_sha256": scope["source_sha256"],
        "source_image_sha256": source_image["artifact"]["sha256"],
        "reference_image_sha256": reference_image["artifact"]["sha256"],
        "source_time": payload["source_time"],
    }
