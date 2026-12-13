"""Independent replay for the small, opaque, single-shot Stage 11 fixtures.

Implements the equations in spec 05 with NumPy. FFmpeg only decompresses the
original planes. Compare movies on their stored luma and 4:2:2 chroma grids,
so RGB upsampling in a player cannot hide a shifted or double-applied look.
"""

import subprocess
from pathlib import Path
from functools import lru_cache

import numpy as np

from match_look import hash_file, require, read_json

WEIGHTS = np.array([.2126, .7152, .0722])
# Normalised signal errors, fixed for these engineering fixtures only.
LIMITS = {"photo": {"mean": .0002, "p99": .001}, "video": {"mean": .004, "p99": .02}}


def unpack(path, shape, frames, rotation=0):
    width, height, fmt = shape["width"], shape["height"], shape["pix_fmt"]
    require(0 < frames <= 256 and 0 < width * height * frames <= 2_000_000,
            "Pixel replay requires short, small matrix fixtures.")
    require(fmt in ("rgb24", "rgba64be", "rgb48be", "yuv420p", "yuv422p10le"),
            f"Unexpected fixture pixel format {fmt}.")
    raw = subprocess.check_output(["ffmpeg", "-nostdin", "-v", "error", "-noautorotate", "-i", str(path),
                                   "-map", "0:v:0", "-frames:v", str(frames), "-fps_mode", "passthrough",
                                   "-pix_fmt", fmt, "-c:v", "rawvideo", "-threads", "1", "-f", "rawvideo", "-"],
                                  timeout=120)
    if fmt.startswith("rgb"):
        require(frames == 1 and rotation == 0, "Expected an upright photo.")
        dtype = np.dtype("u1" if fmt == "rgb24" else ">u2")
        rgb = np.frombuffer(raw, dtype=dtype).reshape(1, height, width, -1) / np.iinfo(dtype).max
        require(rgb.shape[-1] == 3 or np.all(rgb[..., 3] == 1), "Use opaque fixtures.")
        return (rgb[..., :3],)
    require(shape["color_range"] == "tv" and shape["color_space"] == "bt709", "Expected video-range 709.")
    step = 4 if fmt == "yuv422p10le" else 1
    values = np.frombuffer(raw, dtype="<u2" if step == 4 else "u1").reshape(frames, -1) / step
    y = values[:, :height * width].reshape(frames, height, width)
    cbcr = values[:, height * width:].reshape(frames, 2, -1, width // 2)
    return ((y - 16) / 219, (cbcr[:, 0] - 128) / 224, (cbcr[:, 1] - 128) / 224)


def upsample(plane, height):
    # Left-sited horizontal, vertically centred 4:2:0.
    expanded = np.repeat(plane, 2, axis=2)
    expanded[:, :, 1:-1:2] = (plane[:, :, :-1] + plane[:, :, 1:]) / 2
    if plane.shape[1] == height:
        return expanded
    require(2 * plane.shape[1] == height, "Unexpected chroma height.")
    rows = np.repeat(expanded, 2, axis=1)
    rows[:, 1:-1:2] = .75 * expanded[:, :-1] + .25 * expanded[:, 1:]
    rows[:, 2::2] = .25 * expanded[:, :-1] + .75 * expanded[:, 1:]
    return rows


@lru_cache(maxsize=2)
def signal(path, digest, shape_items, frames, rotation=0):
    parts = unpack(path, dict(shape_items), frames, rotation)
    if len(parts) == 1:
        return parts[0]
    y, cb, cr = parts
    r = y + 1.5748 * upsample(cr, y.shape[1])
    b = y + 1.8556 * upsample(cb, y.shape[1])
    g = (y - WEIGHTS[0] * r - WEIGHTS[2] * b) / WEIGHTS[1]
    require(rotation in (0, 90), "Unexpected camera fixture rotation.")
    return np.rot90(np.stack([r, g, b], axis=-1).clip(0, 1), rotation // 90, axes=(1, 2))


def linear(rgb):
    return np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)


def srgb(rgb):
    return np.where(rgb <= .0031308, 12.92 * rgb, 1.055 * rgb ** (1 / 2.4) - .055)


def grade(encoded, recipe, kind):
    video = kind == "video"
    profile = "rec709_bt1886_zero_black_v1" if video else "srgb_display_v1"
    require(recipe["working_space_id"] == "linear_rec709_d65" and recipe["engine_version"] == "tg-color-1"
            and recipe["input_profile_id"] == recipe["output_profile_id"] == profile
            and recipe["global_lut"] is None and not recipe["local_layers"] and not recipe["appearance_locks"],
            "Expected one global SDR grade without a second technical transform.")
    keys = recipe["global_keyframes"]
    require(not keys or (video and len(keys) == 1 and keys[0]["interpolation"] == "hold"
                         and keys[0]["source_time"] == {"ticks": "0", "timescale": 1}),
            "Expected one fixed grade across the entire test shot.")
    ops = keys[0]["ops"] if keys else recipe["global_ops"]
    require([op["op_id"] for op in ops] == ["exposure", "balance", "contrast", "curve", "split_tone", "saturation"],
            "Unexpected operation order.")
    exposure, balance, contrast, curve, tone, saturation = [op["params"] for op in ops]
    a, b = balance["warmth"], balance["tint"]
    gain = np.exp2([a / 4 - b / 8, b / 4, -a / 4 - b / 8])
    rgb = encoded ** 2.4 if video else linear(encoded)
    rgb *= (2 ** exposure["ev"]) * gain / (gain @ WEIGHTS)
    rgb *= (np.maximum(rgb @ WEIGHTS, 1e-8)[..., None] / .18) ** (contrast["amount"] - 1)
    knots = np.array(curve["y"])
    x = srgb(rgb) * 4
    i = x.astype(int).clip(0, 3)
    rgb = linear(knots[i] + (x - i) * np.diff(knots)[i])
    y = (rgb @ WEIGHTS).clip(0, 1)[..., None]
    for color, weight in [(tone["shadow_rgb"], 1 - y), (tone["highlight_rgb"], y)]:
        rgb += 4 * y * (1 - y) * weight * (color - np.dot(color, WEIGHTS))
    y = (rgb @ WEIGHTS)[..., None]
    rgb = y + (rgb - y) * saturation["amount"]
    clipped = {"below_zero": int(np.sum(rgb < 0)), "above_white": int(np.sum(rgb > 1)), "channels": int(rgb.size)}
    rgb = rgb.clip(0, 1)
    return (rgb ** (1 / 2.4) if video else srgb(rgb)), clipped


def compare(expected, actual, kind):
    planes = [expected]
    if kind == "video":
        y = expected @ WEIGHTS
        planes = [y]
        for channel, scale in ((2, 1.8556), (0, 1.5748)):
            difference = (expected[..., channel] - y) / scale
            planes.append((difference[:, :, ::2] + difference[:, :, 1::2]) / 2)
    # Test every frame and plane independently. A single bad frame must fail.
    worst = {"mean": 0., "p99": 0.}
    for target, output in zip(planes, actual, strict=True):
        require(target.shape == output.shape, "Decoded frame count or geometry changed.")
        errors = np.abs(target - output).reshape(len(target), -1)
        require(np.isfinite(errors).all(), "Non-finite replay signal.")
        worst["mean"] = max(worst["mean"], float(errors.mean(axis=1).max()))
        worst["p99"] = max(worst["p99"], float(np.quantile(errors, .99, axis=1).max()))
    require(all(value <= LIMITS[kind][key] for key, value in worst.items()),
            f"{kind} decoded signal differs from expected grade: {worst}")
    return worst


def verify_pixels(source, source_digest, artifact, probe):
    kind = source["kind"]
    source_info, _, times = probe(source["path"])
    count = len(times) if kind == "video" else 1
    before = signal(source["path"], source_digest, tuple(source_info.items()), count)
    recipe, digest = read_json(Path(artifact["recipe_path"]))
    require(digest == artifact["recipe_sha256"], "Recipe changed during replay.")
    expected, clipped = grade(before, recipe, kind)
    output = artifact["export_path"]
    errors = compare(expected, unpack(output, probe(output)[0], count), kind)
    return {"frames": count, "worst_signal_error": errors, "pre_clamp": clipped}


def verify_log(original, developed, identity, kind, probe, rotation=0):
    """The fixture's synthetic cube halves red and leaves green and blue alone."""
    require(hash_file(original) == identity["original"] and identity["profile"] == "Synthetic Log / Test gamut",
            "A Log fixture is not bound to its original test signal.")
    source, _, times = probe(original)
    count = len(times) if kind == "video" else 1
    expected = signal(original, identity["original"], tuple(source.items()), count, rotation) * [.5, 1, 1]
    return compare(expected, unpack(developed, probe(developed)[0], count), kind)


def verify_sample(item, identity, saved, probe):
    """Check the exact frame of each reference movie after conversion to the sRGB viewing space."""
    source, _, _ = probe(item["path"])
    if item["kind"] == "photo":
        if "original" not in identity:
            return None  # The large archived JPEG is downscaled by ImageIO.
        expected = signal(item["path"], identity["sha256"], tuple(source.items()), 1)
    else:
        index = item["sample_index"]
        rgb = signal(item["path"], identity["sha256"], tuple(source.items()), index + 1, source.get("rotation", 0))
        expected = srgb(rgb[index:index + 1] ** 2.4)
    return compare(expected, unpack(saved, probe(saved)[0], 1), "photo")
