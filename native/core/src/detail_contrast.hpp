#pragma once

#include "core_internal.hpp"
#include <algorithm>
#include <cmath>

namespace tg_detail {

inline bool valid(const TGDetailContrastV1 &control) {
    const auto unit = [](double v) { return v >= 0 && v <= 1; };
    const auto gain = [](double v) { return v >= -0.65 && v <= 0.85; };
    return control.struct_size == sizeof(TGDetailContrastV1) &&
        gain(control.shadows) && gain(control.midtones) && gain(control.highlights) &&
        unit(control.retain_warm) && control.protect_colour <= 1 && unit(control.tolerance) &&
        unit(control.red) && unit(control.green) && unit(control.blue);
}

inline double ramp(double a, double b, double x) {
    const double t = std::clamp((x - a) / (b - a), 0., 1.);
    return t * t * (3 - 2 * t);
}

inline double protection(const float *pixel, const TGDetailContrastV1 &control) {
    if (!control.protect_colour && !control.retain_warm) return 0;
    auto srgb = [](double c) { return c <= .0031308 ? 12.92 * c : 1.055 * std::pow(c, 1 / 2.4) - .055; };
    const double r = srgb(pixel[0]), g = srgb(pixel[1]), b = srgb(pixel[2]);
    double keep = 0;
    if (control.protect_colour) {
        const double dr = r - control.red, dg = g - control.green, db = b - control.blue;
        const double radius = std::max(.055, .5 * control.tolerance);
        keep = 1 - ramp(radius, radius + std::max(.04, control.tolerance), std::sqrt(dr*dr + dg*dg + db*db));
    }
    if (control.retain_warm && r > b) {
        const double hue = (g - b) / (r - b), saturation = (r - b) / r;
        const double warmth = ramp(-.17, .16, hue) * (1 - ramp(.59, .94, hue));
        keep = std::max(keep, control.retain_warm * warmth *
                        ramp(.025, .15, saturation) * (1 - ramp(.75, .98, saturation)));
    }
    return keep;
}

// The neighbourhood is evaluated in square-root luminance. The input is the
// linear global result. Store only a rolling set of original rows so that no
// pixel ever uses a neighbour already modified by the filter.
inline void apply(TGFrameView &image, const TGRenderRequest &request, const TGCompiledRecipe &recipe) {
    const auto &control = recipe.detail;
    const int w = int(image.width), h = int(image.height);
    const int radius = std::clamp((std::max(w, h) + 640) / 1280, 1, 8);
    const int rows = 2 * radius + 1;
    std::vector<float> luminance(w * rows);
    const auto row = [&](int y) { return luminance.data() + w * (y % rows); };
    const auto pixels = [&](int y) { return image.rgba + y * (image.stride_bytes / sizeof(float)); };
    int loaded = -1;
    for (int y = 0; y < h; ++y) {
        tg_check_cancelled(request);
        while (loaded < std::min(h - 1, y + radius)) {
            ++loaded;
            const float *in = pixels(loaded);
            float *dest = row(loaded);
            for (int x = 0; x < w; ++x, in += 4) {
                // Never pull colour through transparent edges or clipped input.
                dest[x] = (in[3] < .999f || std::min({in[0],in[1],in[2]}) < 0 ||
                           std::max({in[0],in[1],in[2]}) > 1)
                    ? -1 : std::sqrt(.2126f*in[0] + .7152f*in[1] + .0722f*in[2]);
            }
        }
        const float *centre = row(y);
        float *pixel = pixels(y);
        for (int x = 0; x < w; ++x, pixel += 4) {
            const double l = centre[x];
            if (l < .028 || l > .985) continue;
            double sum = 0, weight = 0, quiet = 0;
            for (int dy = -radius; dy <= radius; dy += radius) {
                const int yy = y + dy;
                if (yy < 0 || yy >= h) continue;
                const auto *nearby = row(yy);
                for (int dx = -radius; dx <= radius; dx += radius) {
                    const int xx = x + dx;
                    if (xx < 0 || xx >= w || (!dx && !dy) || nearby[xx] < 0) continue;
                    const double delta = l - nearby[xx];
                    // No contribution across hard edges, with a continuous roll-off.
                    const double gaussian = std::max(0., 1 - delta * delta / (.18 * .18));
                    const double k = gaussian * gaussian * ((dx && dy) ? .5 : 1);
                    sum += delta * k;
                    weight += k;
                    quiet += k * std::abs(delta);
                }
            }
            if (weight < 1.0) continue;
            const double amount = l < .5 ? std::lerp(control.shadows, control.midtones, 2*l)
                                         : std::lerp(control.midtones, control.highlights, 2*l - 1);
            const double gate = ramp(.004, .020, quiet / weight) * ramp(1, 3, weight);
            const double change = std::clamp(amount * recipe.lutStrength * gate * sum / (1 + weight), -.035, .035)
                                * (1 - protection(pixel, control));
            if (!change) continue;
            const double gain = (l + change) / l;
            const double scale = std::min(std::clamp(gain * gain, .65, 1.5),
                                          1. / std::max({pixel[0], pixel[1], pixel[2]}));
            for (int c = 0; c < 3; ++c) pixel[c] = float(pixel[c] * scale);
        }
    }
}

} // namespace tg_detail
