"""Deterministic source descriptors and exact-theme retrieval for P1."""

from hashlib import sha256
import math

import numpy as np

from .contracts import SCHEMA, canonical_digest, digest, fields, number, profile, rational_time, require, uid
from .images import area_resample, luminance, read_image, srgb_encode

EXTRACTOR = "tg-source-descriptor-1"
LUMA_SCALARS = ("mean_y", "median_y", "p05_y", "p95_y")
OTHER_SCALARS = ("mean_saturation", "clipped_fraction")
STATS = {*LUMA_SCALARS, *OTHER_SCALARS, "luminance_histogram", "encoded_channel_means", "hue_histogram",
         "source_mean_luminance_class"}


def _target_size(width, height):
    longest = max(width, height)
    if longest <= 256:
        return width, height
    return (max(1, (2 * 256 * width + longest) // (2 * longest)),
            max(1, (2 * 256 * height + longest) // (2 * longest)))


def _hue_histogram(encoded, high, chroma):
    red, green, blue = encoded.T
    defined = chroma > 0
    hue = np.zeros_like(high)
    red_max = (red == high) & defined
    green_max = (green == high) & defined & ~red_max
    blue_max = defined & ~red_max & ~green_max
    hue[red_max] = ((green[red_max] - blue[red_max]) / chroma[red_max]) % 6
    hue[green_max] = (blue[green_max] - red[green_max]) / chroma[green_max] + 2
    hue[blue_max] = (red[blue_max] - green[blue_max]) / chroma[blue_max] + 4
    indices = np.minimum(11, np.floor(hue * 2).astype(np.int64))
    histogram = np.bincount(indices, weights=chroma, minlength=12)
    total = histogram.sum()
    return histogram / total if total else histogram


def _luminance_class(mean_y):
    return "dark" if mean_y < 0.1 else "bright" if mean_y > 0.55 else "mid"


def _describe_single(image, scope, access, check_cancel):
    pixels, clipped_fraction = read_image(image, access, {"source", "preview"})
    if image["sample_encoding"] == "working_linear":
        require(image["linear_provenance"]["source_sha256"] == scope["source_sha256"],
                "Working-linear source digest does not match job scope.", "E_OUT_OF_SCOPE")
    check_cancel()
    width, height = _target_size(image["width"], image["height"])
    proxy = np.clip(area_resample(np.clip(pixels[:, :, :3], 0, 1), width, height), 0, 1)
    rgb = proxy.reshape(-1, 3)
    y = luminance(rgb)
    ordered = np.sort(y)
    y_count = y.size
    histogram_indices = np.minimum(15, np.floor(16 * y).astype(np.int64))
    y_histogram = np.bincount(histogram_indices, minlength=16) / y_count
    encoded = srgb_encode(rgb)
    high = encoded.max(axis=1)
    chroma = high - encoded.min(axis=1)
    saturation = np.divide(chroma, high, out=np.zeros_like(chroma), where=high > 0)
    mean_y = float(y.mean())
    descriptor = {
        "extractor_version": EXTRACTOR,
        "source_asset_id": scope["source_asset_id"],
        "representative_sample_times": [image["source_time"]] if image.get("source_time") is not None else [],
        "profile_id": image["profile_id"],
        "proxy_sha256": sha256(proxy.astype("<f4").tobytes()).hexdigest(),
        "mean_y": mean_y,
        "luminance_histogram": y_histogram.tolist(),
        "encoded_channel_means": encoded.mean(axis=0).tolist(),
        "mean_saturation": float(saturation.mean()),
        "hue_histogram": _hue_histogram(encoded, high, chroma).tolist(),
        "clipped_fraction": clipped_fraction,
        "source_mean_luminance_class": _luminance_class(mean_y),
    }
    for quantile, name in ((0.05, "p05_y"), (0.5, "median_y"), (0.95, "p95_y")):
        descriptor[name] = float(ordered[max(0, math.ceil(quantile * y_count) - 1)])
    check_cancel()
    return descriptor


def describe(payload, scope, access, check_cancel):
    fields(payload, set(), {"image", "images"})
    require(("image" in payload) != ("images" in payload),
            "Provide a still descriptor input or ordered timed representative samples.")
    if "image" in payload:
        descriptor = _describe_single(payload["image"], scope, access, check_cancel)
        return {"schema_version": SCHEMA, "descriptor": descriptor}

    images = payload["images"]
    require(type(images) is list and 1 <= len(images) <= 96,
            "Provide 1–96 representative video samples per descriptor.", "E_RESOURCE_LIMIT")
    interval = scope["source_range"]
    require(type(interval) is dict, "A timed descriptor requires a frozen source range.")
    start, end = rational_time(interval["start"]), rational_time(interval["end"])
    earlier = None
    profiles = set()
    descriptors = []
    for image in images:
        require(type(image) is dict, "Image descriptor must be a JSON object.")
        pts = rational_time(image.get("source_time"))
        require((earlier is None or earlier < pts) and start <= pts < end,
                "Representative samples must be strictly ordered and inside the source range.", "E_OUT_OF_SCOPE")
        profiles.add(profile(image.get("profile_id")))
        require(len(profiles) == 1, "All descriptor frames must share the source interpretation.", "E_OUT_OF_SCOPE")
        descriptors.append(_describe_single(image, scope, access, check_cancel))
        earlier = pts

    descriptor = descriptors[0].copy()
    descriptor["representative_sample_times"] = [image["source_time"] for image in images]
    descriptor["proxy_sha256"] = canonical_digest([item["proxy_sha256"] for item in descriptors])
    for key in LUMA_SCALARS + OTHER_SCALARS:
        descriptor[key] = float(np.median([item[key] for item in descriptors]))
    descriptor["encoded_channel_means"] = np.median(
        [item["encoded_channel_means"] for item in descriptors], axis=0
    ).tolist()
    for key in ("luminance_histogram", "hue_histogram"):
        histogram = np.median([item[key] for item in descriptors], axis=0)
        total = histogram.sum()
        if total:
            histogram /= total
        descriptor[key] = histogram.tolist()
    descriptor["source_mean_luminance_class"] = _luminance_class(descriptor["mean_y"])
    return {"schema_version": SCHEMA, "descriptor": descriptor}


def _hist(values, length, *, optional_zero):
    require(type(values) is list and len(values) == length, "Descriptor histogram has an invalid length.")
    total = sum(number(item, 0, 1) for item in values)
    require(abs(total - 1) <= 1e-9 or (optional_zero and total == 0), "Descriptor histogram must normalize to one.")


def _descriptor(value):
    fields(value, {*STATS, "extractor_version", "source_asset_id", "representative_sample_times", "profile_id",
                   "proxy_sha256"})
    require(value["extractor_version"] == EXTRACTOR, "Descriptor version is incompatible.", "E_VERSION")
    uid(value["source_asset_id"])
    digest(value["proxy_sha256"])
    profile(value["profile_id"])
    times = value["representative_sample_times"]
    require(type(times) is list and len(times) <= 96, "Descriptor sample time list is invalid.")
    for time in times:
        rational_time(time)
    for name in LUMA_SCALARS + OTHER_SCALARS:
        number(value[name], 0, 1)
    _hist(value["luminance_histogram"], 16, optional_zero=len(times) > 1)
    _hist(value["hue_histogram"], 12, optional_zero=True)
    channels = value["encoded_channel_means"]
    require(type(channels) is list and len(channels) == 3, "Descriptor encoded means are invalid.")
    for channel in channels:
        number(channel, 0, 1)
    require(value["source_mean_luminance_class"] in ("dark", "mid", "bright"), "Descriptor luminance class is invalid.")
    return value


def _distance(left, right):
    def histogram_difference(name):
        return sum(abs(a - b) for a, b in zip(left[name], right[name])) / 2

    return (
        0.35 * histogram_difference("luminance_histogram")
        + 0.20 * abs(left["mean_y"] - right["mean_y"])
        + 0.15 * abs((left["p95_y"] - left["p05_y"]) - (right["p95_y"] - right["p05_y"]))
        + 0.15 * histogram_difference("hue_histogram")
        + 0.10 * abs(left["mean_saturation"] - right["mean_saturation"])
        + 0.05 * abs(left["clipped_fraction"] - right["clipped_fraction"])
    )


def retrieve(payload, scope, _access, check_cancel):
    fields(payload, {"query_descriptor", "examples", "selected_example_id"})
    query = _descriptor(payload["query_descriptor"])
    require(query["source_asset_id"] == scope["source_asset_id"],
            "Retrieval source is outside the job scope.", "E_OUT_OF_SCOPE")
    selected = payload["selected_example_id"]
    if selected is not None:
        uid(selected)
    examples = payload["examples"]
    require(type(examples) is list and len(examples) <= 4096,
            "Retrieval manifest exceeds capacity.", "E_RESOURCE_LIMIT")
    seen = set()
    scored = []
    for example in examples:
        check_cancel()
        fields(example, {"approved_example_id", "theme_id", "theme_version_id", "explicit_theme_approval",
                         "revoked", "available", "descriptor"})
        example_id = uid(example["approved_example_id"])
        if uid(example["theme_id"]) != scope["theme_id"] or uid(example["theme_version_id"]) != scope["theme_version_id"]:
            continue
        require(example_id not in seen, "Eligible example ID occurs more than once.")
        seen.add(example_id)
        eligibility = [example[key] for key in ("explicit_theme_approval", "revoked", "available")]
        require(all(type(flag) is bool for flag in eligibility), "Example eligibility flags must be boolean.")
        if eligibility != [True, False, True]:
            continue
        features = example["descriptor"]
        if type(features) is not dict or features.get("extractor_version") != EXTRACTOR:
            continue
        scored.append((_distance(query, _descriptor(features)), example_id))
    require(selected is None or any(example_id == selected for _, example_id in scored),
            "Selected approved outcome is unavailable in the pinned theme.", "E_OUT_OF_SCOPE")
    scored.sort(key=lambda row: (row[1] != selected, row[0], row[1]))
    best = scored[:3]
    weights = [math.exp(-distance / 0.1) for distance, _ in best]
    total = sum(weights)
    return {"schema_version": SCHEMA, "examples": [
        {"approved_example_id": example_id, "distance": distance, "weight": weight / total}
        for (distance, example_id), weight in zip(best, weights)
    ]}
