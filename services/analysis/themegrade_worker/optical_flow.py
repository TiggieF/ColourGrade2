"""Dense optical flow by polynomial expansion, in numpy.

G. Farnebäck, "Two-Frame Motion Estimation Based on Polynomial Expansion", SCIA 2003. The pyramid, borders
and update order follow OpenCV's `calcOpticalFlowFarneback` (Apache-2.0), which earlier versions called, so
tracks stay comparable. `tests/test_optical_flow.py` holds the two together.
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from math import exp

import numpy as np

SMALLEST_LEVEL = 32
# How far measurements near the frame edge are trusted, from the edge inwards.
EDGE_TRUST = (0.14, 0.14, 0.4472, 0.4472, 0.4472)


def _gaussian(size, sigma):
    if sigma <= 0:
        return np.array([0.25, 0.5, 0.25], np.float32)
    centre = (size - 1) / 2
    weights = np.array([exp(-((i - centre) ** 2) / (2 * sigma * sigma)) for i in range(size)])
    return (weights / weights.sum()).astype(np.float32)


def _smooth(plane, kernel):
    """A symmetric blur whose border mirrors without repeating the edge pixel."""
    radius = len(kernel) // 2
    for _ in range(2):
        # Blur down the columns, then turn the plane so the second pass blurs the rows.
        length = plane.shape[0]
        padded = np.pad(plane, ((radius, radius), (0, 0)), mode="reflect")
        result = padded[radius:radius + length] * kernel[radius]
        for k in range(1, radius + 1):
            result += kernel[radius + k] * (padded[radius - k:radius - k + length] + padded[radius + k:radius + k + length])
        plane = np.ascontiguousarray(result.T)
    return plane


def _axis(old, new):
    """Where each new pixel centre falls among the old ones."""
    position = (np.arange(new) + 0.5) * (old / new) - 0.5
    low = np.floor(position).astype(np.intp)
    part = (position - low).astype(np.float32)
    part[low < 0] = 0
    part[low >= old - 1] = 0
    low = np.clip(low, 0, old - 1)
    return low, np.minimum(low + 1, old - 1), part


def _resize(plane, height, width):
    if plane.shape == (height, width):
        return plane
    top, bottom, down = _axis(plane.shape[0], height)
    left, right, across = _axis(plane.shape[1], width)
    rows = plane[:, left] * (1 - across) + plane[:, right] * across
    return rows[top] * (1 - down)[:, None] + rows[bottom] * down[:, None]


class _Expansion:
    """Fits a quadratic surface around every pixel: two slopes and three curvatures."""

    def __init__(self, reach, sigma):
        x = np.arange(-reach, reach + 1, dtype=np.float64)
        g = np.exp(-x * x / (2 * sigma * sigma))
        g /= g.sum()
        second, fourth = float((g * x * x).sum()), float((g * x ** 4).sum())
        # The normal matrix of the weighted fit, for the basis 1, x, y, x², y², xy.
        normal = np.diag([1, second, second, fourth, fourth, second * second])
        normal[0, 3] = normal[3, 0] = normal[0, 4] = normal[4, 0] = second
        normal[3, 4] = normal[4, 3] = second * second
        inverse = np.linalg.inv(normal)
        self.slope, self.mean = np.float32(inverse[1, 1]), np.float32(inverse[0, 3])
        self.curve, self.twist = np.float32(inverse[3, 3]), np.float32(inverse[5, 5])
        self.reach = reach
        self.g = g[reach:].astype(np.float32)
        self.xg = (x * g)[reach:].astype(np.float32)
        self.xxg = (x * x * g)[reach:].astype(np.float32)

    def _moments(self, plane, orders):
        """Weighted sums down the columns, with the edge row repeated outwards."""
        n, length = self.reach, plane.shape[0]
        padded = np.pad(plane, ((n, n), (0, 0)), mode="edge")
        level = plane * self.g[0]
        slope = np.zeros_like(plane) if orders > 1 else None
        curve = np.zeros_like(plane) if orders > 2 else None
        for k in range(1, n + 1):
            before, after = padded[n - k:n - k + length], padded[n + k:n + k + length]
            both = before + after
            level += self.g[k] * both
            if slope is not None:
                slope += self.xg[k] * (after - before)
            if curve is not None:
                curve += self.xxg[k] * both
        return level, slope, curve

    def __call__(self, plane):
        level, slope, curve = (np.ascontiguousarray(part.T) for part in self._moments(plane, 3))
        b1, b2, b4 = self._moments(level, 3)
        b3, b6, _ = self._moments(slope, 2)
        b5, _, _ = self._moments(curve, 1)
        # Interleaved, so one lookup fetches all five numbers of a pixel.
        fit = np.empty((plane.shape[0], plane.shape[1], 5), np.float32)
        fit[:, :, 0] = (b3 * self.slope).T
        fit[:, :, 1] = (b2 * self.slope).T
        fit[:, :, 2] = (b1 * self.mean + b5 * self.curve).T
        fit[:, :, 3] = (b1 * self.mean + b4 * self.curve).T
        fit[:, :, 4] = (b6 * self.twist).T
        return fit


def _edge_trust(height, width):
    def along(length):
        trust = np.ones(length, np.float32)
        for i, value in enumerate(EDGE_TRUST[:length]):
            trust[i] *= np.float32(value)
            trust[length - 1 - i] *= np.float32(value)
        return trust
    return along(height)[:, None] * along(width)


def _box(planes, size):
    """Averages over a square window for planes shaped (rows, plane, columns), repeating the edge pixels outwards."""
    radius = size // 2
    for _ in range(2):
        rows = planes.shape[0]
        total = np.empty((rows + size, *planes.shape[1:]), np.float64)
        total[0] = 0
        # Adding whole rows is far quicker here than `cumsum` down each column.
        for i in range(1, rows + size):
            np.add(total[i - 1], planes[min(max(i - 1 - radius, 0), rows - 1)], out=total[i])
        # Turn the picture, so the second pass runs along the rows.
        planes = (total[size:] - total[:-size]).transpose(2, 1, 0)
    return planes / (size * size)


class OpticalFlow:
    """Estimates how far each pixel moved between two uint8 pictures of the same size.

    Tracking compares each pair of frames both ways, and each frame with two neighbours, so the two latest
    frames' expansions are kept.
    """

    def __init__(self, *, pyr_scale, levels, winsize, iterations, poly_n, poly_sigma):
        self.scale, self.levels, self.window, self.iterations = pyr_scale, levels, winsize, iterations
        self.expansion = _Expansion(poly_n, poly_sigma)
        self.recent = []

    def _pyramid(self, picture):
        """The expansions of every level, coarsest first."""
        for known, levels in self.recent:
            if known is picture:
                return levels
        height, width = picture.shape
        depth, scale = 0, 1.0
        while depth < self.levels:
            scale *= self.scale
            if min(height, width) * scale < SMALLEST_LEVEL:
                break
            depth += 1
        plane, levels = picture.astype(np.float32), []
        for k in range(depth, -1, -1):
            scale = self.scale ** k
            sigma = (1 / scale - 1) * 0.5
            size = max(round(sigma * 5) | 1, 3)
            # A picture narrower than the blur can't be mirrored that far.
            size = min(size, 2 * min(height, width) - 1)
            level = _smooth(plane, _gaussian(size, sigma)) if size >= 3 else plane
            levels.append(self.expansion(_resize(level, max(1, round(height * scale)), max(1, round(width * scale)))))
        self.recent = [*self.recent[-1:], (picture, levels)]
        return levels

    def __call__(self, previous, current):
        return self._between(self._pyramid(previous), self._pyramid(current))

    def both(self, previous, current):
        """The movement forwards and back again. The two run side by side and don't affect each other."""
        first, second = self._pyramid(previous), self._pyramid(current)
        with ThreadPoolExecutor(1) as other:
            backward = other.submit(self._between, second, first)
            return self._between(first, second), backward.result()

    def _between(self, start, end):
        flow = None
        for first, second in zip(start, end):
            height, width = first.shape[:2]
            if flow is None:
                dx = np.zeros((height, width), np.float32)
                dy = np.zeros((height, width), np.float32)
            else:
                grow = np.float32(1 / self.scale)
                dx, dy = (_resize(part, height, width) * grow for part in flow)
            trust = _edge_trust(height, width)
            for _ in range(self.iterations):
                dx, dy = self._refine(first, second, dx, dy, trust)
            flow = dx, dy
        return np.stack(flow, axis=-1)

    def _refine(self, first, second, dx, dy, trust):
        height, width = dx.shape
        x = np.arange(width, dtype=np.float32) + dx
        y = np.arange(height, dtype=np.float32)[:, None] + dy
        left, top = np.floor(x), np.floor(y)
        inside = (left >= 0) & (left < width - 1) & (top >= 0) & (top < height - 1)
        fx, fy = (x - left).ravel(), (y - top).ravel()
        corner = np.where(inside, top * width + left, 0).astype(np.intp).ravel()
        flat = second.reshape(-1, 5)
        moved = flat.take(corner, axis=0) * ((1 - fx) * (1 - fy))[:, None]
        # Without a pixel inside, the corner is 0 and its neighbours may not exist in a tiny picture.
        last = height * width - 1
        moved += flat.take(np.minimum(corner + 1, last), axis=0) * (fx * (1 - fy))[:, None]
        moved += flat.take(np.minimum(corner + width, last), axis=0) * ((1 - fx) * fy)[:, None]
        moved += flat.take(np.minimum(corner + width + 1, last), axis=0) * (fx * fy)[:, None]
        moved = moved.reshape(height, width, 5)

        half = np.float32(0.5)
        # Pixels that moved out of the frame use the first picture's curvature alone.
        ayy = np.where(inside, (first[:, :, 2] + moved[:, :, 2]) * half, first[:, :, 2])
        axx = np.where(inside, (first[:, :, 3] + moved[:, :, 3]) * half, first[:, :, 3])
        axy = np.where(inside, (first[:, :, 4] + moved[:, :, 4]) * (half * half), first[:, :, 4] * half)
        by = (first[:, :, 0] - np.where(inside, moved[:, :, 0], 0)) * half + ayy * dy + axy * dx
        bx = (first[:, :, 1] - np.where(inside, moved[:, :, 1], 0)) * half + axy * dy + axx * dx
        ayy, axx, axy, by, bx = (part * trust for part in (ayy, axx, axy, by, bx))

        planes = np.stack((ayy * ayy + axy * axy, (ayy + axx) * axy, axx * axx + axy * axy,
                           ayy * by + axy * bx, axy * by + axx * bx), axis=1)
        g11, g12, g22, h1, h2 = _box(planes, self.window).transpose(1, 0, 2)
        scale = 1 / (g11 * g22 - g12 * g12 + 1e-3)
        return ((g11 * h2 - g12 * h1) * scale).astype(np.float32), ((g22 * h1 - g12 * h2) * scale).astype(np.float32)
