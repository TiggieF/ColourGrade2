#pragma once

#include "themegrade_core.h"

#include <array>
#include <memory>
#include <span>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

struct TGCoreError : std::runtime_error {
    TGStatus status;

    TGCoreError(TGStatus errorStatus, const char *detail)
        : std::runtime_error(detail), status(errorStatus) {}
};

struct TGOps {
    double exposure = 0;
    double warmth = 0;
    double tint = 0;
    double contrast = 1;
    std::array<double, 5> curve{0, 0.25, 0.5, 0.75, 1};
    std::array<double, 3> shadow{};
    std::array<double, 3> highlight{};
    double saturation = 1;
};

struct TGCompiledRecipe {
    TGProfile inputProfile = TG_PROFILE_DEFAULT;
    TGProfile outputProfile = TG_PROFILE_DEFAULT;
    TGOps ops;
    std::string lutDigest;
    unsigned lutSize = 0;
    double lutStrength = 0;
    std::vector<float> lut;
    TGDetailContrastV1 detail{};
};

struct TGPreparedFrame {
    size_t width;
    size_t height;
    size_t sourceX;
    size_t sourceY;
    TGProfile inputProfile;
    TGProfile outputProfile;
    bool preClamp;
    uint32_t lightingCount = 0;
};

struct TGResolvedLocalLayer {
    TGOps ops;
    double opacity;
    std::span<const uint8_t> mask;
    uint32_t width;
    uint32_t height;
};

struct TGAppearanceSupport {
    size_t left, top, right, bottom;

    bool empty() const { return left >= right || top >= bottom; }
    bool contains(size_t x, size_t y) const { return left <= x && x < right && top <= y && y < bottom; }
};

struct TGResolvedAppearanceLock {
    const TGResolvedAppearanceLockV1 *binding;
    const TGResolvedAppearanceBaselineV1 *baseline;
    std::span<const uint8_t> mask;
    TGAppearanceSupport support;
};

struct TGAppearanceLockPixel {
    const float *baseline = nullptr;
    double coverage = 0;
};

TGAppearanceLockPixel tg_appearance_lock_pixel(std::span<const TGResolvedAppearanceLock> locks,
                                                const TGFrameView &input, size_t x, size_t y);
class TGBackend {
public:
    virtual ~TGBackend() = default;
    virtual void render(const TGCompiledRecipe &recipe, const TGFrameView &input,
                        TGFrameView &output, const TGRenderRequest &request,
                        const TGPreparedFrame &frame, std::span<const TGResolvedLocalLayer> layers,
                        std::span<const TGResolvedAppearanceLock> locks,
                        TGRenderDiagnostics &diagnostics) = 0;
};

std::unique_ptr<TGBackend> tg_create_metal_backend();
TGCompiledRecipe tg_parse_recipe(std::string_view json);
TGOps tg_parse_operations(const uint8_t *json, size_t length);
bool tg_valid_sha256(std::string_view digest);
bool tg_parse_file_profile(std::string_view value, TGProfile &profile);

inline void tg_check_cancelled(const TGRenderRequest &request) {
    if (request.cancel && request.cancel(request.cancel_context)) {
        throw TGCoreError(TG_E_CANCELLED, "Render cancelled");
    }
}
