"""Deterministic generated-media protocol for TG-056."""

from dataclasses import dataclass
from fractions import Fraction
from hashlib import sha256
from pathlib import Path

import numpy as np

from themegrade_worker.contracts import SCHEMA, SRGB, canonical_json
from themegrade_worker.images import srgb_encode
from themegrade_worker.preference import SEED

WIDTH = HEIGHT = 64
FRAME_COUNT = 6
CADENCE = 24
ENGINE = "tg-color-1"
THEME = "0195ca00-0000-7000-8000-000000090000"
THEME_VERSION = "0195ca00-0000-7000-8000-000000090001"
FACETS = ["exposure"]
THEME_BOUNDS = {"/global_ops/0/params/ev": [-0.75, 0.75]}
ROOT = Path(__file__).resolve().parents[2]


def uid(number):
    return f"0195ca00-0000-7000-8000-{number:012x}"


def time(ticks, timescale=CADENCE):
    rational = Fraction(ticks, timescale)
    return {"ticks": str(rational.numerator), "timescale": rational.denominator}


def json_bytes(value):
    return (canonical_json(value) + "\n").encode()


def digest(data):
    return sha256(data).hexdigest()


def write(root, relative, data):
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("xb") as stream:
        stream.write(data)
    return {"path": relative, "sha256": digest(data), "bytes": len(data)}


def ops(ev=0):
    return [
        {"op_id": "exposure", "params": {"ev": ev}},
        {"op_id": "balance", "params": {"warmth": 0, "tint": 0}},
        {"op_id": "contrast", "params": {"amount": 1}},
        {"op_id": "curve", "params": {"y": [0, 0.25, 0.5, 0.75, 1]}},
        {"op_id": "split_tone", "params": {"shadow_rgb": [0, 0, 0], "highlight_rgb": [0, 0, 0]}},
        {"op_id": "saturation", "params": {"amount": 1}},
    ]


@dataclass(frozen=True)
class Source:
    number: int
    group: str
    session: str
    partition: str
    scenario: str
    source: dict
    frame_index: dict
    orientation: dict
    frames: tuple
    truth: tuple
    cuts: tuple
    source_shifts: tuple
    oracle_ev: float

    @property
    def prefix(self):
        return f"sources/{self.group}"

    def recipe(self, operations=None, lut=None):
        return {"schema_version": SCHEMA, "engine_version": ENGINE,
                "source_asset_id": self.group, "clip_instance_id": uid(0xA0000 + self.number),
                "input_profile_id": SRGB, "working_space_id": "linear_rec709_d65", "output_profile_id": SRGB,
                "global_ops": ops() if operations is None else operations, "global_keyframes": [],
                "global_lut": lut, "local_layers": [], "appearance_locks": []}

    def scope(self, job):
        return {"source_asset_id": self.group, "source_sha256": self.source["sha256"],
                "clip_instance_id": self.recipe()["clip_instance_id"], "source_range": {
                    "start": time(0), "end": time(FRAME_COUNT)},
                "theme_id": THEME, "theme_version_id": THEME_VERSION,
                "job_id": uid(0xB0000 + self.number * 1000 + job), "attempt_id": uid(0xC0000)}


def generate(root):
    group_ids = [uid(0xA0100 + i) for i in range(15)]
    # Keep the three motion scenarios outside the production solver's development/validation split.
    calibration_groups = group_ids[:8] + group_ids[11:]
    fit_groups = sorted(calibration_groups,
                        key=lambda group: (sha256(f"{THEME}:{group}:{SEED}".encode()).digest(), group))
    train_end = len(fit_groups) - (len(fit_groups) + 3) // 4
    for number, group in enumerate(group_ids):
        session = f"synthetic-session-{number:02d}"
        partition = ("development" if group in fit_groups[:train_end] else
                     "validation" if group in fit_groups[train_end:] else "test")
        scenario = {8: "translation", 9: "occlusion_reentry", 10: "cut_and_exposure"}.get(number, "static_calibration")
        rng = np.random.default_rng(SEED + number)
        y, x = np.indices((HEIGHT, WIDTH))
        texture = 0.10 + 0.2 * (number + 1) / len(group_ids) + .25 * rng.random((HEIGHT, WIDTH))
        channels = np.stack((texture * .90, texture, texture * 1.05), axis=-1)
        frames, truth, shifts = [], [], []
        cuts = (3,) if scenario == "cut_and_exposure" else ()
        for index in range(FRAME_COUNT):
            shift = index if scenario == "translation" else 0
            planar = np.roll(channels, shift, axis=1)
            visible = (20 <= x - shift) & (x - shift < 40) & (20 <= y) & (y < 40)
            if scenario == "occlusion_reentry" and index == 2:
                planar = planar.copy()
                planar[visible] = .78
                visible = np.zeros_like(visible)
            if index in cuts or cuts and index > cuts[0]:
                planar = np.flip(planar, axis=1) * .72
            if scenario == "cut_and_exposure" and index == 4:
                planar = planar * 1.15
            rgba = np.ones((HEIGHT, WIDTH, 4), dtype="<f4")
            rgba[:, :, :3] = srgb_encode(planar)
            frames.append(rgba)
            truth.append(visible)
            shifts.append(shift)
        prefix = f"sources/{group}"
        media = write(root, f"{prefix}/source.rgba", np.stack(frames).tobytes())
        frame_index = {"schema_version": SCHEMA, "samples": [
            {"sample_index": i, "pts": time(i), "duration": time(1),
             "decode_sample_reference": i, "is_sync_sample": True} for i in range(FRAME_COUNT)]}
        orientation = {"schema_version": SCHEMA, "orientation": 1, "source_width": WIDTH, "source_height": HEIGHT,
                       "oriented_width": WIDTH, "oriented_height": HEIGHT}
        truth_set = write(root, f"{prefix}/truth.u16le",
                          (np.stack(truth).astype("<u2") * 65535).tobytes())
        source = Source(number, group, session, partition, scenario, media,
                              write(root, f"{prefix}/frame-index.json", canonical_json(frame_index).encode()),
                              write(root, f"{prefix}/orientation.json", canonical_json(orientation).encode()),
                              tuple(frames), tuple(truth), cuts, tuple(shifts),
                              [0.16, 0.4, 0.64][number % 3])
        yield source, truth_set


def freeze_split(root, fixtures):
    records = [{"session_id": source.session, "source_group_id": source.group, "source_asset_id": source.group,
                "partition": source.partition, "scenario": source.scenario, "source": source.source,
                "frame_index": source.frame_index, "orientation": source.orientation, "analytic_masks": truth,
                "profile_id": SRGB, "frame_count": FRAME_COUNT, "cadence": CADENCE, "cut_before": list(source.cuts),
                "oracle_exposure_ev": source.oracle_ev, "analytic_motion_shift_x": list(source.source_shifts)}
               for source, truth in fixtures]
    validate_split(records)
    return write(root, "split.json", json_bytes({"schema_version": SCHEMA, "seed": SEED, "sources": records}))


def validate_split(records):
    partition_by_identity = {}
    for row in records:
        partition = row["partition"]
        if partition not in {"development", "validation", "test"}:
            raise ValueError(f"Invalid partition {partition}")
        for key, value in (("session_id", row["session_id"]), ("source_group_id", row["source_group_id"]),
                           ("source_asset_id", row["source_asset_id"]), ("source_bytes", row["source"]["sha256"])):
            original = partition_by_identity.setdefault((key, value), partition)
            if original != partition:
                raise ValueError(f"{key} {value} crosses the frozen split")
