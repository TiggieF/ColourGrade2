"""Build two synthetic 20 s native AppKit/AVFoundation test clips with known lighting."""

import argparse
import json
from pathlib import Path
import subprocess

import numpy as np

from adaptive_exposure import NEUTRAL, SEGMENTS
from fixtures import CADENCE


def frames(shift):
    # A central grey card with asymmetric coloured swatches on either side.
    scene = np.full((108, 192, 3), NEUTRAL)
    scene[:, :40] = [0.29, 0.13, 0.07]
    scene[:54, -40:] = [0.02, 0.23, 0.28]
    scene[54:, -40:] = [0.04, 0.08, 0.12]
    for _, seconds, start, end in SEGMENTS:
        for ev in np.linspace(start, end, seconds * CADENCE, endpoint=False):
            tint = 0.12 * ev if shift else 0
            gains = np.exp2([tint, 0, -tint])
            gains /= gains @ [0.2126, 0.7152, 0.0722]
            rgb = scene * np.exp2(ev) * gains
            if rgb.max() > 1:
                raise ValueError("Unexpected clipping")
            yield np.rint(rgb ** (1 / 2.4) * 65535).astype("<u2").tobytes()


def generate(folder):
    folder.mkdir(exist_ok=True, parents=True)
    for shift, name in [(False, "chart.mov"), (True, "chart-wb.mov")]:
        path = folder / name
        subprocess.run([
            "ffmpeg", "-v", "error", "-n", "-nostdin", "-f", "rawvideo", "-pixel_format", "rgb48le",
            "-video_size", "192x108", "-framerate", str(CADENCE), "-i", "pipe:0", "-f", "lavfi", "-i",
            "sine=frequency=660:sample_rate=48000:duration=20", "-ac", "2", "-c:a", "pcm_s16le",
            "-vf", "scale=in_range=pc:out_range=tv:out_color_matrix=bt709,"
            "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
            "-movflags", "+write_colr", "-pix_fmt", "yuv422p10le",
            "-c:v", "prores_ks", "-profile:v", "hq", "-threads", "1", "-color_range", "tv",
            "-colorspace", "bt709", "-color_trc", "bt709", "-color_primaries", "bt709",
            "-bsf:v", "prores_metadata=color_primaries=bt709:color_trc=bt709:colorspace=bt709", str(path)
        ], input=b"".join(frames(shift)), check=True)
        video, audio = json.loads(subprocess.check_output([
            "ffprobe", "-v", "error", "-show_streams", "-of", "json", str(path)
        ]))["streams"]
        if (video["nb_frames"], video["color_transfer"], audio["nb_frames"], audio["channels"]) != (
                "480", "bt709", "960000", 2):
            raise ValueError("Unexpected chart timing or format")
        print(path, video["nb_frames"], audio["codec_name"], audio["sample_rate"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    generate(parser.parse_args().folder)
