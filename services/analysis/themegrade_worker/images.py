"""Decode and area-resample authorized oriented still derivatives."""

import numpy as np

from .contracts import ENGINE, SRGB, digest, fields, integer, profile, rational_time, require

RGBA_F32 = "application/x-themegrade-rgbaf32le"
MAX_IMAGE_BYTES = 64 * 1024 * 1024
LUMINANCE = np.array([0.2126, 0.7152, 0.0722], dtype=np.float64)


def luminance(rgb):
    return np.sum(rgb * LUMINANCE, axis=-1)


def srgb_decode(encoded):
    low = encoded <= 0.04045
    decoded = encoded / 12.92
    decoded[~low] = ((encoded[~low] + 0.055) / 1.055) ** 2.4
    return decoded


def srgb_encode(linear):
    low = linear <= 0.0031308
    encoded = 12.92 * linear
    encoded[~low] = 1.055 * linear[~low] ** (1 / 2.4) - 0.055
    return encoded


def read_image(image, access, roles):
    fields(image, {"artifact", "width", "height", "profile_id", "sample_encoding"},
           {"source_time", "linear_provenance"})
    width = integer(image["width"], 1, 32768)
    height = integer(image["height"], 1, 32768)
    profile_id = profile(image["profile_id"])
    encoding = image["sample_encoding"]
    require(encoding in ("encoded", "working_linear"), "Unsupported derivative sample encoding.")
    if image.get("source_time") is not None:
        rational_time(image["source_time"])
    if encoding == "working_linear":
        provenance = fields(image.get("linear_provenance"), {"source_sha256", "conversion_version", "source_time"})
        require(provenance["conversion_version"] == ENGINE, "Working-linear provenance has an incompatible engine.",
                "E_VERSION")
        digest(provenance["source_sha256"])
        if provenance["source_time"] is not None:
            rational_time(provenance["source_time"])
        require(provenance["source_time"] == image.get("source_time"),
                "Working-linear source time does not match image sample.")
    else:
        require("linear_provenance" not in image, "Encoded data must not specify linear provenance.")
    data = access.read(image["artifact"], expected_size=width * height * 16,
                       media_type=RGBA_F32, roles=roles, limit=MAX_IMAGE_BYTES)
    pixels = np.frombuffer(data, dtype="<f4").reshape((height, width, 4)).astype(np.float64)
    require(bool(np.isfinite(pixels).all()), "Image derivative contains nonfinite samples.", "E_UNSUPPORTED_MEDIA")
    rgb = pixels[:, :, :3]
    alpha = pixels[:, :, 3]
    require(bool(((alpha >= 0) & (alpha <= 1)).all()),
            "Image derivative contains alpha outside [0,1].", "E_UNSUPPORTED_MEDIA")
    out_of_range = float(((rgb < 0) | (rgb > 1)).any(axis=-1).mean())
    rgb[alpha == 0] = 0
    if encoding == "encoded":
        np.clip(rgb, 0, 1, out=rgb)
        if profile_id == SRGB:
            rgb[:] = srgb_decode(rgb)
        else:
            np.power(rgb, 2.4, out=rgb)
    return pixels, out_of_range


def _resample_axis(pixels, count, axis):
    if pixels.shape[axis] == count:
        return pixels
    data = np.moveaxis(pixels, axis, 0)
    old_size = data.shape[0]
    # Integer quotient and remainder locate the precise pixel boxes at each
    # output boundary. Only partial-pixel weights and sums use float64.
    boundaries = np.arange(count + 1, dtype=np.int64) * old_size
    index, remainder = np.divmod(boundaries, count)
    cumulative = np.empty((old_size + 1, *data.shape[1:]), dtype=np.float64)
    cumulative[0] = 0
    np.cumsum(data, axis=0, dtype=np.float64, out=cumulative[1:])
    weights = (remainder / count).reshape((-1,) + (1,) * (data.ndim - 1))
    integrals = cumulative[index] + weights * data[np.minimum(index, old_size - 1)]
    output = np.diff(integrals, axis=0) * (count / old_size)
    return np.moveaxis(output, 0, axis)


def area_resample(pixels, width, height):
    # Work on the dimension with the larger relative reduction first.
    if width * pixels.shape[0] <= height * pixels.shape[1]:
        return _resample_axis(_resample_axis(pixels, width, 1), height, 0)
    return _resample_axis(_resample_axis(pixels, height, 0), width, 1)
