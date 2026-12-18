"""P0/P1 worker semantic admission for native-owned immutable inputs."""

from fractions import Fraction
from hashlib import sha256
import json
import math
import re
import unicodedata

SCHEMA = "1.0.0"
ENGINE = "tg-color-1"
SRGB = "srgb_display_v1"
BT1886 = "rec709_bt1886_zero_black_v1"
PROFILES = {SRGB, BT1886}
WORKING = "linear_rec709_d65"
OPS = (
    ("exposure", {"ev": (-4, 4)}),
    ("balance", {"warmth": (-1, 1), "tint": (-1, 1)}),
    ("contrast", {"amount": (0.5, 1.5)}),
    ("curve", {"y": (0, 1, 5)}),
    ("split_tone", {"shadow_rgb": (-0.1, 0.1, 3), "highlight_rgb": (-0.1, 0.1, 3)}),
    ("saturation", {"amount": (0, 2)}),
)
ERRORS = {
    "E_SCHEMA": -32001,
    "E_VERSION": -32002,
    "E_STALE_CONTEXT": -32003,
    "E_CONFLICT": -32004,
    "E_UNSUPPORTED_MEDIA": -32005,
    "E_COLOR_PROFILE_UNKNOWN": -32006,
    "E_OUT_OF_SCOPE": -32007,
    "E_MODEL_UNAVAILABLE": -32011,
    "E_RESOURCE_LIMIT": -32012,
    "E_IO": -32013,
    "E_CANCELLED": -32014,
    "E_INTERNAL": -32015,
}


class WorkerError(ValueError):
    def __init__(self, code, message, *, subcode=None, retryable=False, user_action=None):
        super().__init__(message)
        self.code = code
        self.number = ERRORS[code]
        self.subcode = subcode
        self.retryable = retryable
        self.user_action = user_action

    def payload(self, job_id):
        return {
            "code": self.number,
            "message": str(self),
            "data": {
                "code": self.code,
                "subcode": self.subcode,
                "retryable": self.retryable,
                "user_action": self.user_action,
                "job_id": job_id,
            },
        }


def require(condition, message, code="E_SCHEMA", **details):
    if not condition:
        raise WorkerError(code, message, **details)


def fields(value, required, optional=()):
    require(type(value) is dict, "Expected a JSON object.")
    require(set(required) <= value.keys() <= set(required) | set(optional),
            "Object has missing or additional fields.")
    return value


def uid(value):
    require(
        isinstance(value, str)
        and re.fullmatch(r"[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}", value),
        "Expected a canonical UUIDv7 identifier.",
    )
    return value


def digest(value):
    require(isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value), "Expected a SHA-256 digest.")
    return value


def integer(value, minimum, maximum):
    require(type(value) is int and minimum <= value <= maximum, "Integer outside the supported range.")
    return value


def decimal(value, minimum=0, maximum=(2**63) - 1):
    require(
        isinstance(value, str)
        and re.fullmatch(r"(?:0|-?[1-9][0-9]{0,18})", value),
        "Expected a canonical decimal integer string.",
    )
    return integer(int(value), minimum, maximum)


def number(value, minimum, maximum):
    require(type(value) in (float, int) and minimum <= value <= maximum, "Number outside the supported range.")
    return float(value)


def text(value, maximum):
    require(
        isinstance(value, str) and 1 <= len(value.encode("utf-8")) <= maximum
        and unicodedata.normalize("NFC", value) == value,
        "Expected nonempty NFC UTF-8 text within the length limit.",
    )
    return value


def rational_time(value):
    fields(value, {"ticks", "timescale"})
    ticks = decimal(value["ticks"], -(2**63))
    timescale = integer(value["timescale"], 1, (2**31) - 1)
    return Fraction(ticks, timescale)


def source_range(value):
    fields(value, {"start", "end"})
    require(rational_time(value["start"]) < rational_time(value["end"]), "Source range must be increasing.")
    return value


def version(value):
    require(value == SCHEMA, "Worker schema version is incompatible.", "E_VERSION")


def profile(value):
    require(isinstance(value, str) and value in PROFILES, "Unsupported source colour profile.", "E_COLOR_PROFILE_UNKNOWN")
    return value


def scope(value, method):
    fields(value, {
        "job_id", "attempt_id", "context_id", "project_id", "project_revision",
        "source_asset_id", "source_sha256", "clip_instance_id", "clip_mapping_version_id",
        "base_grade_version_id", "theme_id", "theme_version_id", "source_range",
    })
    for key in ("job_id", "attempt_id", "context_id"):
        uid(value[key])
    if method == "preference.train":
        uid(value["theme_id"])
        uid(value["theme_version_id"])
        require(all(value[key] is None for key in (
            "project_id", "project_revision", "source_asset_id", "source_sha256", "clip_instance_id",
            "clip_mapping_version_id", "base_grade_version_id", "source_range",
        )), "Preference training must use a theme-only job scope.", "E_OUT_OF_SCOPE")
        return value
    for key in ("project_id", "source_asset_id", "clip_instance_id"):
        uid(value[key])
    digest(value["source_sha256"])
    decimal(value["project_revision"])
    for key in ("clip_mapping_version_id", "base_grade_version_id", "theme_id", "theme_version_id"):
        if value[key] is not None:
            uid(value[key])
    if value["source_range"] is not None:
        source_range(value["source_range"])
        uid(value["clip_mapping_version_id"])
    if method in {"reference.fit", "planner.propose"}:
        uid(value["base_grade_version_id"])
    if method in {"analysis.retrieve", "planner.propose"}:
        uid(value["theme_id"])
        uid(value["theme_version_id"])
    return value


def parameter(value, boundaries):
    low, high, *length = boundaries
    if length:
        require(type(value) is list and len(value) == length[0], "Invalid parameter array length.")
        for entry in value:
            number(entry, low, high)
        if length == [5]:
            require(all(left <= right for left, right in zip(value, value[1:])), "Curve ordinates must be nondecreasing.")
    else:
        number(value, low, high)


def operations(value):
    require(type(value) is list and len(value) == len(OPS), "Recipe must have six ordered global operations.")
    for entry, (operation, spec) in zip(value, OPS):
        fields(entry, {"op_id", "params"})
        require(entry["op_id"] == operation, "Recipe operation order is invalid.")
        fields(entry["params"], spec)
        for name, bounds in spec.items():
            parameter(entry["params"][name], bounds)
    return value


def lut_reference(value):
    fields(value, {"sha256", "size", "strength", "input_domain"})
    digest(value["sha256"])
    require(type(value["size"]) is int and value["size"] in (17, 33, 65), "Unsupported LUT grid size.")
    number(value["strength"], 0, 1)
    require(value["input_domain"] == "srgb_encoded_v1", "Unsupported LUT input domain.")
    return value


def recipe(value):
    fields(value, {
        "schema_version", "engine_version", "source_asset_id", "clip_instance_id",
        "input_profile_id", "working_space_id", "output_profile_id", "global_ops",
        "global_keyframes", "global_lut", "local_layers", "appearance_locks",
    }, {"detail", "finish", "frame"})
    version(value["schema_version"])
    require(value["engine_version"] == ENGINE, "Recipe engine is incompatible.", "E_VERSION")
    require(value["working_space_id"] == WORKING, "Recipe working space is incompatible.", "E_VERSION")
    uid(value["source_asset_id"])
    uid(value["clip_instance_id"])
    profile(value["input_profile_id"])
    profile(value["output_profile_id"])
    operations(value["global_ops"])
    for key in ("global_keyframes", "local_layers", "appearance_locks"):
        require(type(value[key]) is list, "Invalid recipe array.")
    require(not (value["local_layers"] or value["appearance_locks"]),
            "The baseline worker supports global recipes only.", "E_OUT_OF_SCOPE")
    require(len(value["global_keyframes"]) <= 10_000, "Too many control keyframes.", "E_RESOURCE_LIMIT")
    last = None
    for keyframe in value["global_keyframes"]:
        fields(keyframe, {"source_time", "ops", "interpolation"})
        timestamp = rational_time(keyframe["source_time"])
        require(last is None or last < timestamp, "Recipe keyframes must be strictly ordered.")
        operations(keyframe["ops"])
        require(keyframe["interpolation"] in ("hold", "linear"), "Invalid keyframe interpolation.")
        last = timestamp
    if value["global_lut"] is not None:
        lut_reference(value["global_lut"])
    if "detail" in value:
        detail(value["detail"])
    if "finish" in value:
        fields(value["finish"], {"noise", "glow", "soft", "grain", "grain_size"})
        for key in ("noise", "glow", "soft", "grain", "grain_size"):
            number(value["finish"][key], 0, 1)
    if "frame" in value:
        frame = value["frame"]
        fields(frame, {"aspect_width", "aspect_height", "angle", "centre_x", "centre_y", "scale"})
        for key in ("aspect_width", "aspect_height"):
            require(type(frame[key]) is int and 0 <= frame[key] <= 100, "Invalid crop shape.")
        require((frame["aspect_width"] == 0) == (frame["aspect_height"] == 0), "Invalid crop shape.")
        number(frame["angle"], -45, 45)
        number(frame["centre_x"], 0, 1)
        number(frame["centre_y"], 0, 1)
        number(frame["scale"], 0.1, 1)
    return value


def detail(value):
    """A photo's own sharpening. The worker only plans colour, so it checks this and leaves it alone."""
    fields(value, {"sharpness", "texture", "blur", "edge", "grain", "noise"})
    for key, highest in (("sharpness", 1), ("texture", 1), ("blur", 3), ("grain", 1)):
        number(value[key], 0, highest)
    integer(value["edge"], 1, 100_000)
    require(type(value["noise"]) is list and len(value["noise"]) == 8, "Invalid noise levels.")
    for level in value["noise"]:
        number(level, 0, 1)


def _canonical_number(value):
    if value == 0:
        return "0"
    if type(value) is int:
        require(abs(value) <= (2**53) - 1, "Canonical JSON integer exceeds the exact range.")
        return str(value)
    require(math.isfinite(value), "Nonfinite canonical number.")
    sign = "-" if value < 0 else ""
    mantissa, separator, exponent = repr(abs(value)).partition("e")
    if not separator:
        return sign + mantissa.removesuffix(".0")
    exp = int(exponent)
    before, _, after = mantissa.partition(".")
    digits = before + after
    if -6 <= exp < 21:
        position = len(before) + exp
        if position <= 0:
            return sign + "0." + "0" * (-position) + digits
        if position >= len(digits):
            return sign + digits + "0" * (position - len(digits))
        return sign + digits[:position] + "." + digits[position:]
    return sign + mantissa.removesuffix(".0") + ("e+" if exp >= 0 else "e") + str(exp)


def canonical_json(value):
    """Canonicalize the worker's verified recipe and manifest wire values."""
    if value is None or type(value) is bool or isinstance(value, str):
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    if type(value) in (int, float):
        return _canonical_number(value)
    if isinstance(value, list):
        return "[" + ",".join(canonical_json(item) for item in value) + "]"
    keys = sorted(value, key=lambda item: item.encode("utf-16be"))
    return "{" + ",".join(canonical_json(key) + ":" + canonical_json(value[key]) for key in keys) + "}"


def canonical_digest(value):
    return sha256(canonical_json(value).encode("utf-8")).hexdigest()
