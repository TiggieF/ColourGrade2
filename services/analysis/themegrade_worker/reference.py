"""Bounded deterministic statistical reference fitting (colour contract 05)."""

from copy import deepcopy
from itertools import product

import numpy as np

from .contracts import (
    SCHEMA, canonical_digest, digest, fields, integer, number,
    operations, rational_time, recipe, require, source_range, uid,
)
from .images import LUMINANCE, area_resample, luminance, read_image, srgb_decode, srgb_encode
from .scene_look import (
    REFERENCE_DOUBT, SOURCE_DOUBT, certain, colour_distance, estimate, lab, same_framing, same_scene,
)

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
LOOK_FIT_VERSION = "deterministic_reference_fit_v2"
SCENE_FIT_VERSION = "deterministic_reference_fit_v3"
SHADOW_COLOUR_CONTROLS = (
    ("shadow_colour", 4, "shadow_rgb", 0, 0.08, (-0.1, 0.1)),
    ("shadow_colour", 4, "shadow_rgb", 1, 0.08, (-0.1, 0.1)),
    ("shadow_colour", 4, "shadow_rgb", 2, 0.08, (-0.1, 0.1)),
)
LOOK_MIN_SAMPLES = 1024
LOOK_MIN_SHADOW_SAMPLES = 128
LOOK_CLIP_INCREASE_LIMIT = 0.005
# A scene-aware match may push at most this much more of the photo past what shows as lost detail.
SCENE_LOSS_INCREASE_LIMIT = 0.02
SCENE_LOSS_BRIGHT = 1.15
SCENE_LOSS_DARK = -0.03
# Below this trust the photos show different scenes, and other readings of the look are offered when they differ.
CHOICE_TRUST = 0.5
# The careful reading moves this share of the way, and a reading is offered only if it differs by this much (CIELAB).
CHOICE_CAREFUL = 0.5
CHOICE_DIFFERENCE = 3.0
REGION_GRID = 1_000_000
REGION_MIN_EDGE = 16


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


def _render_open(source, ops, lut):
    """The graded picture before its final clamp, and how many LUT inputs were out of range."""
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
    return rgb, lut_clipped


def _render(source, ops, lut):
    rgb, lut_clipped = _render_open(source, ops, lut)
    clipped_pixels = ((rgb < 0) | (rgb > 1)).any(axis=-1)
    diagnostics = {
        "pre_clamp_clipped_pixel_fraction": float(clipped_pixels.mean()) if len(rgb) else 0.0,
        "negative_channels": int(np.count_nonzero(rgb < 0)),
        "above_one_channels": int(np.count_nonzero(rgb > 1)),
        "lut_domain_clipped": lut_clipped,
    }
    return rgb.clip(0, 1), diagnostics


def _lost_detail(source, ops, lut):
    """The share of the photo pushed well past white, and well past the strongest colour it can show."""
    rgb, _ = _render_open(source, ops, lut)
    return (rgb > SCENE_LOSS_BRIGHT).any(axis=-1).mean(), (rgb < SCENE_LOSS_DARK).any(axis=-1).mean()


def _stats(rgb):
    y = luminance(rgb)
    quantiles = np.quantile(y, [0.05, 0.25, 0.5, 0.75, 0.95], method="linear")
    log_quantiles = np.log2(np.maximum(quantiles, 1e-4))
    chromaticity = (rgb / np.maximum(rgb.sum(axis=-1), 1e-8)[:, None]).mean(axis=0)
    chroma = np.sqrt(((rgb - y[:, None])**2).mean(axis=-1)).mean()
    return log_quantiles, chromaticity, chroma


def _look_masks(rgb):
    y = luminance(rgb)
    usable = (y >= 0.01) & (rgb.max(axis=-1) < 0.995)
    return usable, usable & (y <= 0.25)


def _look_stats(rgb, usable, shadows, facets):
    pixels = rgb[usable]
    tone = None
    palette = None
    chroma = None
    shadow_palette = None
    if facets & {"exposure", "contrast", "shadow_depth", "highlight_softness"}:
        quantiles = np.quantile(luminance(pixels), [0.10, 0.25, 0.50, 0.75, 0.90], method="linear")
        tone = np.log2(np.maximum(quantiles, 1e-4))
    if facets & {"palette", "saturation"}:
        chromaticity = pixels / np.maximum(pixels.sum(axis=-1), 1e-8)[:, None]
        if "palette" in facets:
            palette = np.median(chromaticity, axis=0)
        if "saturation" in facets:
            chroma = np.median(np.linalg.norm(chromaticity - 1 / 3, axis=-1))
    if "shadow_colour" in facets:
        shadow_pixels = rgb[shadows]
        shadow_palette = np.median(shadow_pixels / np.maximum(shadow_pixels.sum(axis=-1), 1e-8)[:, None], axis=0)
    return tone, palette, chroma, shadow_palette


def _robust_tone_loss(delta):
    difference = np.abs(delta)
    return np.where(difference <= 0.5, difference**2, difference - 0.25).mean()


def _look_distance(candidate, target, facets):
    tone, palette, chroma, shadow_palette = candidate
    target_tone, target_palette, target_chroma, target_shadow_palette = target
    error = 0.0
    if tone is not None:
        if "exposure" in facets:
            error += _robust_tone_loss(tone[2] - target_tone[2])
        relative = tone - tone[2] - (target_tone - target_tone[2])
        if "contrast" in facets:
            error += _robust_tone_loss(relative[[0, 1, 3, 4]])
        if "shadow_depth" in facets:
            error += _robust_tone_loss(relative[[0, 1]])
        if "highlight_softness" in facets:
            error += _robust_tone_loss(relative[[3, 4]])
    if palette is not None:
        error += 20 * ((palette - target_palette)**2).sum()
    if chroma is not None:
        error += 12 * (chroma - target_chroma)**2
    if shadow_palette is not None:
        error += 40 * ((shadow_palette - target_shadow_palette)**2).sum()
    return error


def _points(pixels, *, require_opaque_support=True):
    small = area_resample(pixels, 64, 64).reshape((-1, 4))
    opaque = small[small[:, 3] >= 0.99, :3]
    if require_opaque_support:
        require(len(opaque) >= 1024, "A reference fit requires at least 1024 opaque analysis samples per image.",
                "E_UNSUPPORTED_MEDIA")
    return opaque


def _region_points(pixels, image, region):
    fields(region, {"image_sha256", "bounds_ppm"})
    require(digest(region["image_sha256"]) == image["artifact"]["sha256"],
            "Reference fit region belongs to a different image derivative.", "E_OUT_OF_SCOPE")
    bounds = region["bounds_ppm"]
    require(type(bounds) is list and len(bounds) == 4, "A reference fit region requires four bounds.")
    left, top, right, bottom = (integer(edge, 0, REGION_GRID) for edge in bounds)
    require(left < right and top < bottom, "Reference fit region edges must be ordered.")
    height, width = pixels.shape[:2]
    x0 = (left * width + REGION_GRID - 1) // REGION_GRID
    y0 = (top * height + REGION_GRID - 1) // REGION_GRID
    x1 = right * width // REGION_GRID
    y1 = bottom * height // REGION_GRID
    # Use only complete original pixels. A tiny or alpha-sparse crop cannot
    # become supported by replicating its pixels onto the fixed analysis grid.
    if min(x1 - x0, y1 - y0) < REGION_MIN_EDGE:
        return np.empty((0, 3), dtype=pixels.dtype)
    crop = pixels[y0:y1, x0:x1]
    if np.count_nonzero(crop[:, :, 3] >= 0.99) < REGION_MIN_EDGE**2:
        return np.empty((0, 3), dtype=pixels.dtype)
    return _points(crop, require_opaque_support=False)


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
        if name == "y":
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


def _scene_candidate(source, reference, base_ops, compared_ops, lut, controls, bounds, check_cancel):
    """The reference's look for this photo, at full strength, and other readings of it when one photo can't decide.

    Two answers are blended. `compared_ops` makes the photo measure like the reference, which is right when both show
    one scene. `estimate` reads the look from the reference alone, which is right when they don't.
    """
    available = CONTROLS + SHADOW_COLOUR_CONTROLS
    rendered = _render(source, base_ops, lut)[0]
    compared = _render(source, compared_ops, lut)[0]
    trust = same_scene(colour_distance(compared, reference), same_framing(rendered, reference))
    raw = estimate(reference)
    look = certain(raw, REFERENCE_DOUBT)
    own = certain(estimate(rendered), SOURCE_DOUBT)
    check_cancel()
    before = _lost_detail(source, base_ops, lut)

    def candidate(shares, *, palette_from=None, scale=1.0):
        """Ops for one reading: each control moves by its share of its radius, held to the bounds and to the detail."""
        full = deepcopy(base_ops)
        moves = []
        for control, share in zip(available, shares):
            if control not in controls:
                continue
            anchor, width = _get(base_ops, control), control[4]
            if palette_from is not None and control[0] == "palette":
                move = _get(palette_from, control) - anchor
            else:
                move = scale * (trust * (_get(compared_ops, control) - anchor) + (1 - trust) * float(share) * width)
            low, high = bounds[_path(control)]
            moves.append((control, anchor, min(max(anchor + min(max(move, -width), width), low), high) - anchor))

        def scaled(amount):
            for control, anchor, move in moves:
                _set(full, control, anchor + amount * move)
            return full

        def keeps_detail(amount):
            return all(after <= start + SCENE_LOSS_INCREASE_LIMIT
                       for after, start in zip(_lost_detail(source, scaled(amount), lut), before))

        amount = 1.0
        if not keeps_detail(1.0):
            amount, high = 0.0, 1.0
            for _ in range(8):
                check_cancel()
                middle = (amount + high) / 2
                if keeps_detail(middle):
                    amount = middle
                else:
                    high = middle
        return deepcopy(scaled(amount))

    chosen = candidate(look - own)
    result = {"ops": chosen, "same_scene": trust, "reference_look": float(np.abs(look).max()), "alternatives": []}
    if trust >= CHOICE_TRUST:
        return result
    # One photo of another scene can't say how strong the look is, or whether its warmth is the light or the edit.
    readings = [("careful", candidate(look - own, scale=CHOICE_CAREFUL)), ("stronger", candidate(raw - own))]
    if any(control[0] == "palette" for control in controls):
        readings += [("warmth_is_light", candidate(look - own, palette_from=base_ops)),
                     ("warmth_is_edit", candidate(look - own, palette_from=compared_ops))]
    shown = lab(_render(source, chosen, lut)[0])
    kept, warmth_differs = [], False
    for kind, ops in readings:
        check_cancel()
        apart = float(np.linalg.norm(lab(_render(source, ops, lut)[0]) - shown, axis=1).mean())
        if apart >= CHOICE_DIFFERENCE and all(ops != other for _, other in kept):
            kept.append((kind, ops))
            warmth_differs |= kind.startswith("warmth")
    if kept:
        result["alternatives"] = [{"kind": kind, "candidate_ops": ops} for kind, ops in kept]
        result["choice_reason"] = "warmth" if warmth_differs else "strength"
    return result


def _open_measure(source, lut, target, usable, shadows, facets, controls, initial):
    """The look distance as a report, without the search's clipping rule."""
    def measure(candidate):
        rendered, diagnostics = _render(source, candidate, lut)
        penalty = sum(((_get(candidate, control) - old) / control[4])**2 for control, old in zip(controls, initial))
        distance = _look_distance(_look_stats(rendered, usable, shadows, facets), target, facets)
        return float(distance + 0.01 * penalty + 20 * diagnostics["pre_clamp_clipped_pixel_fraction"]), diagnostics
    return measure


def fit(payload, scope, access, check_cancel):
    fields(payload, {"source_image", "reference_image", "base_recipe", "base_recipe_digest",
                     "reference_id", "options", "fit_bounds", "source_time", "global_lut_vertices"},
           {"fit_version", "paired_regions"})
    look_fit = "fit_version" in payload
    if look_fit:
        require(payload["fit_version"] in (LOOK_FIT_VERSION, SCENE_FIT_VERSION), "Unknown reference fit version.",
                "E_VERSION")
    scene_fit = payload.get("fit_version") == SCENE_FIT_VERSION
    paired_regions = None
    if "paired_regions" in payload:
        # Chosen regions already say what corresponds, so they are compared directly.
        require(look_fit and not scene_fit, "Paired regions require Match Look v2.", "E_VERSION")
        paired_regions = fields(payload["paired_regions"], {"source", "reference"})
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
    selected_facets = set(facets)
    valid_facets = FACETS | {"shadow_colour"} if look_fit else FACETS
    require(selected_facets <= valid_facets, "Unknown reference-fit facet.")
    strength = number(options["strength"], 0, 1)
    available_controls = CONTROLS + SHADOW_COLOUR_CONTROLS if look_fit else CONTROLS
    controls = [control for control in available_controls if control[0] in selected_facets]
    base_ops = _resolve_keyframes(base, source_time)
    allowed_bounds = bounds = _bounds(base_ops, controls, payload["fit_bounds"])
    if scene_fit:
        # The whole look is read at once, then only the chosen parts are used.
        chosen_controls, controls = controls, list(available_controls)
        bounds = _bounds(base_ops, controls, {})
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
    source = (_region_points(source_pixels, source_image, paired_regions["source"]) if paired_regions
              else _points(source_pixels, require_opaque_support=not look_fit))
    del source_pixels
    check_cancel()
    reference_pixels, _ = read_image(reference_image, access, {"reference", "preview"})
    reference = (_region_points(reference_pixels, reference_image, paired_regions["reference"]) if paired_regions
                 else _points(reference_pixels, require_opaque_support=not look_fit)).clip(0, 1)
    del reference_pixels

    limited_facets = set()
    if look_fit:
        base_render, base_clip_diagnostics = _render(source, base_ops, lut)
        clip_limit = base_clip_diagnostics["pre_clamp_clipped_pixel_fraction"] + LOOK_CLIP_INCREASE_LIMIT
        source_usable, source_shadows = _look_masks(base_render)
        reference_usable, reference_shadows = _look_masks(reference)
        weak_facets = set()
        if min(np.count_nonzero(source_usable), np.count_nonzero(reference_usable)) < LOOK_MIN_SAMPLES:
            weak_facets = valid_facets
        elif min(np.count_nonzero(source_shadows), np.count_nonzero(reference_shadows)) < LOOK_MIN_SHADOW_SAMPLES:
            weak_facets = {"shadow_colour"}
        limited_facets = selected_facets & weak_facets
        active_facets = (valid_facets if scene_fit else selected_facets) - weak_facets
        if limited_facets == selected_facets:
            active_facets = set()
        controls = [control for control in controls if control[0] in active_facets]
        target = _look_stats(reference, reference_usable, reference_shadows, active_facets) if active_facets else None
    else:
        target = _stats(reference)

    cache = {}
    initial = [_get(base_ops, control) for control in controls]

    def measure(candidate):
        check_cancel()
        values = tuple(_get(candidate, control) for control in controls)
        if values not in cache:
            rendered, diagnostics = _render(source, candidate, lut)
            penalty = sum(((value - old) / control[4])**2 for value, old, control in zip(values, initial, controls))
            clipped = diagnostics["pre_clamp_clipped_pixel_fraction"]
            if look_fit:
                if target is None:
                    cache[values] = 0.0, diagnostics
                    return cache[values]
                if clipped > clip_limit:
                    cache[values] = float("inf"), diagnostics
                    return cache[values]
                stats = _look_stats(rendered, source_usable, source_shadows, active_facets)
                objective = _look_distance(stats, target, active_facets) + 0.01 * penalty + 20 * clipped
            else:
                log_quantiles, chromaticity, chroma = _stats(rendered)
                objective = (
                    ((log_quantiles - target[0])**2).mean()
                    + 10 * ((chromaticity - target[1])**2).sum()
                    + 4 * (chroma - target[2])**2
                    + 0.05 * penalty
                    + 20 * clipped
                )
            require(bool(np.isfinite(objective)), "Reference objective is nonfinite.", "E_UNSUPPORTED_MEDIA")
            cache[values] = float(objective), diagnostics
        return cache[values]

    base_objective, base_diagnostics = measure(base_ops)
    candidate = deepcopy(base_ops)
    grid_sizes = () if look_fit and strength == 0 else (5, 9, 17)
    for grid_size in grid_sizes:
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

    scene = None
    if scene_fit:
        controls = [control for control in chosen_controls if control[0] in active_facets]
        initial = [_get(base_ops, control) for control in controls]
        if strength != 0 and active_facets:
            scene = _scene_candidate(source, reference, base_ops, candidate, lut, controls, allowed_bounds, check_cancel)
            candidate = scene["ops"]
            measure = _open_measure(source, lut, target, source_usable, source_shadows,
                                    active_facets & selected_facets, controls, initial)
            base_objective, base_diagnostics = measure(base_ops)
    fitted_objective, _ = measure(candidate)
    for control, anchor in zip(controls, initial):
        _set(candidate, control, anchor + strength * (_get(candidate, control) - anchor))
    operations(candidate)
    final_objective, final_diagnostics = measure(candidate)
    if scene is None and base_objective - final_objective < 1e-6:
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

    result = {
        "schema_version": SCHEMA, "reference_id": reference_id,
        "candidate_ops": candidate, "edits": list(edits.values()), "changed_parameter_paths": changed,
        "base_objective": base_objective, "fitted_objective": fitted_objective, "final_objective": final_objective,
        "diagnostics": {"base": base_diagnostics, "final": final_diagnostics, "objective_evaluations": len(cache)},
        "options": options, "fit_bounds": {path: list(interval) for path, interval in allowed_bounds.items()},
        "base_recipe_digest": base_digest, "source_sha256": scope["source_sha256"],
        "source_image_sha256": source_image["artifact"]["sha256"],
        "reference_image_sha256": reference_image["artifact"]["sha256"],
        "source_time": payload["source_time"],
    }
    if look_fit:
        if strength == 0:
            status = "kept_base_zero_strength"
        elif not active_facets:
            status = "kept_base_weak_evidence"
        elif not changed:
            status = "kept_base_no_improvement"
        else:
            status = "matched"
        result.update(fit_version=payload["fit_version"], fit_status=status, fit_limited_facets=sorted(limited_facets))
    if scene is not None:
        result.update(fit_same_scene=scene["same_scene"], fit_reference_look=scene["reference_look"])
        if scene["alternatives"]:
            for alternative in scene["alternatives"]:
                ops = alternative["candidate_ops"]
                for control, anchor in zip(controls, initial):
                    _set(ops, control, anchor + strength * (_get(ops, control) - anchor))
                operations(ops)
            result.update(fit_alternatives=scene["alternatives"], fit_choice_reason=scene["choice_reason"])
    if paired_regions:
        result["paired_regions_sha256"] = canonical_digest(paired_regions)
    return result
