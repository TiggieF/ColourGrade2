"""Tell the look of a picture from its scene (colour contract 05, section 7.7).

One picture can't settle that alone: a dark picture may be a dark edit or a night. `scene_look_table` holds what
ordinary pictures measure like and how those measurements move when a known look is added. It is the closed-form answer
of one ridge regression, written by `tools/evaluation/match_scenes.py train`.
"""

import numpy as np

from .images import luminance, srgb_encode
from .scene_look_table import MEANS, SPREADS, WEIGHTS

# The order of the estimated controls, as in reference.CONTROLS then reference.SHADOW_COLOUR_CONTROLS. Each is given as
# a share of that control's radius, and this is how much each counts when judging how strong a look is.
IMPORTANCE = np.array([1, 0.3, 0.3, 0.6, 0.3, 0.3, 0.6, 0.2, 0.2, 0.2])
# A look weaker than this is mostly ordinary variation between photos, so it is held back.
REFERENCE_DOUBT = 0.33
# The photo's own starting point counts only when it is plainly unfinished, such as flat or very dark.
SOURCE_DOUBT = 0.7
# How far apart two pictures' colours may be, in CIELAB, and still be taken for one scene.
SAME_SCENE_DISTANCE = 3.0

_XYZ = np.array([[0.4124564, 0.3575761, 0.1804375], [0.2126729, 0.7151522, 0.0721750],
                 [0.0193339, 0.1191920, 0.9503041]]) / np.array([[0.95047], [1.0], [1.08883]])
_DIRECTIONS = np.array([[1, 0, 0], [0, 1, 0], [0, 0, 1], [0.577, 0.577, 0.577], [0.577, -0.577, 0.577],
                        [0.577, 0.577, -0.577], [0.577, -0.577, -0.577], [0.707, 0.707, 0], [0.707, 0, 0.707],
                        [0, 0.707, 0.707], [0.707, -0.707, 0], [0.707, 0, -0.707], [0, 0.707, -0.707]])
_LEVELS = np.linspace(0.02, 0.98, 49)


def lab(rgb):
    """CIELAB (D65) of linear sRGB rows."""
    relative = rgb @ _XYZ.T
    f = np.where(relative > (6 / 29)**3, np.cbrt(np.maximum(relative, 0)), relative / (3 * (6 / 29)**2) + 4 / 29)
    return np.stack([116 * f[:, 1] - 16, 500 * (f[:, 0] - f[:, 1]), 200 * (f[:, 1] - f[:, 2])], axis=1)


def measure(rgb):
    """What the table was trained on: tones, colours by tone, colour strength and how much is clipped."""
    values = lab(rgb)
    light, a, b = values.T
    chroma = np.hypot(a, b)
    order = np.argsort(light, kind="stable")
    count = len(order)
    result = list(np.quantile(light, [0.02, 0.1, 0.25, 0.5, 0.75, 0.9, 0.98]) / 100)
    for quarter in range(4):
        band = order[quarter * count // 4:(quarter + 1) * count // 4]
        result += [np.median(a[band]) / 50, np.median(b[band]) / 50, np.median(chroma[band]) / 50]
    neutral = np.exp(-(chroma / 12)**2) + 1e-4
    result += [(neutral * a).sum() / neutral.sum() / 10, (neutral * b).sum() / neutral.sum() / 10, neutral.mean()]
    result += [*(np.quantile(chroma, [0.25, 0.75, 0.95]) / 50), (light < 5).mean(), (light > 95).mean(),
               light.std() / 30, (a / 50).std(), (b / 50).std()]
    encoded = srgb_encode(rgb)
    top, bottom = encoded.max(axis=1), encoded.min(axis=1)
    strength = chroma / np.maximum(light, 10)
    result += [*np.quantile(top, [0.5, 0.9, 0.98, 0.998]), *np.quantile(bottom, [0.002, 0.02, 0.1, 0.5]),
               (top > 0.995).mean()**0.5, (bottom < 0.004).mean()**0.5, ((bottom < 0.004) & (top > 0.1)).mean()**0.5,
               *np.quantile(strength, [0.5, 0.9, 0.98])]
    return np.array(result)


def estimate(rgb):
    """The likeliest look in one picture, each control as a share of its radius."""
    return ((measure(rgb) - np.array(MEANS)) / np.array(SPREADS) @ np.array(WEIGHTS)).clip(-1, 1)


def certain(look, doubt):
    """Holds a weak estimate back and lets a strong one through, without a sudden step."""
    size = np.sqrt(((look * IMPORTANCE)**2).sum())
    return look * size**3 / (size**3 + doubt**3)


def colour_distance(first, second):
    """How far apart two pictures' colours are as groups, whatever is where. In CIELAB units."""
    first, second = lab(first), lab(second)
    return float(np.mean([np.abs(np.quantile(first @ way, _LEVELS) - np.quantile(second @ way, _LEVELS)).mean()
                          for way in _DIRECTIONS]))


def same_framing(first, second):
    """1 when light and dark fall in the same places, 0 when they plainly don't. Needs two whole 64 by 64 grids."""
    if len(first) != 4096 or len(second) != 4096:
        return 0.0

    def ranks(rgb):
        return np.argsort(np.argsort(luminance(rgb).reshape(16, 4, 16, 4).mean(axis=(1, 3)).ravel(), kind="stable"))

    return float(((np.corrcoef(ranks(first), ranks(second))[0, 1] - 0.8) / 0.15).clip(0, 1))


def same_scene(distance, framing):
    """How far to trust a direct comparison of the two pictures, from 0 to 1."""
    return float(1 / (1 + (distance / (SAME_SCENE_DISTANCE * (1 + framing)))**4))
