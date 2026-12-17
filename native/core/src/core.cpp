#include "core_internal.hpp"
#include "detail_contrast.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <limits>

struct TGEngine {
    std::unique_ptr<TGBackend> backend;
};

namespace {
using RGB = std::array<double, 3>;
constexpr RGB weights{0.2126, 0.7152, 0.0722};
constexpr std::array<double, 5> identityCurve{0, 0.25, 0.5, 0.75, 1};
constexpr size_t bytesPerPixel = 4 * sizeof(float);

TGStatus report(TGError *error, TGStatus code, const char *detail) noexcept {
    if (error && error->struct_size >= sizeof(TGError)) {
        error->code = code;
        std::snprintf(error->detail, sizeof(error->detail), "%s", detail);
    }
    return code;
}

template <typename Function>
TGStatus checkABI(TGError *error, Function function) noexcept {
    try {
        function();
        return report(error, TG_OK, "");
    } catch (const TGCoreError &failure) {
        return report(error, failure.status, failure.what());
    } catch (const std::bad_alloc &) {
        return report(error, TG_E_RESOURCE_LIMIT, "Cannot allocate render storage");
    } catch (...) {
        return report(error, TG_E_INTERNAL, "Unexpected render error");
    }
}

void require(bool condition, TGStatus status, const char *detail) {
    if (!condition) throw TGCoreError(status, detail);
}

double luminance(const RGB &rgb) {
    return weights[0] * rgb[0] + weights[1] * rgb[1] + weights[2] * rgb[2];
}

double decodeSRGB(double value) {
    return value <= 0.04045 ? value / 12.92 : std::pow((value + 0.055) / 1.055, 2.4);
}

double encodeSRGB(double value) {
    return value <= 0.0031308 ? 12.92 * value : 1.055 * std::pow(value, 1.0 / 2.4) - 0.055;
}

double decode(double value, TGProfile profile) {
    if (profile == TG_PROFILE_SRGB) return decodeSRGB(value);
    if (profile == TG_PROFILE_REC709) return std::pow(value, 2.4);
    return value;
}

double encode(double value, TGProfile profile) {
    if (profile == TG_PROFILE_SRGB) return encodeSRGB(value);
    if (profile == TG_PROFILE_REC709) return std::pow(value, 1.0 / 2.4);
    return value;
}

void checkWorking(const RGB &rgb) {
    for (double channel : rgb) {
        require(std::isfinite(channel), TG_E_INTERNAL, "Unexpected nonfinite working channel");
        require(std::abs(channel) <= 1e6, TG_E_RESOURCE_LIMIT, "NUMERICAL_RANGE_EXCEEDED");
    }
}

RGB chromaticComponent(const RGB &value) {
    double y = luminance(value);
    return {value[0] - y, value[1] - y, value[2] - y};
}

struct PreparedOps {
    const TGOps &ops;
    double exposureGain;
    RGB balanceGain;
    RGB shadow;
    RGB highlight;
    bool hasBalance;
    bool hasCurve;
    bool hasSplitTone;

    explicit PreparedOps(const TGOps &recipe)
        : ops(recipe), exposureGain(std::exp2(ops.exposure)),
          balanceGain{std::exp2(0.25 * ops.warmth - 0.125 * ops.tint), std::exp2(0.25 * ops.tint),
                      std::exp2(-0.25 * ops.warmth - 0.125 * ops.tint)},
          shadow(chromaticComponent(ops.shadow)), highlight(chromaticComponent(ops.highlight)),
          hasBalance(ops.warmth != 0 || ops.tint != 0), hasCurve(ops.curve != identityCurve),
          hasSplitTone(ops.shadow != RGB{} || ops.highlight != RGB{}) {
        double normalizer = luminance(balanceGain);
        for (auto &gain : balanceGain) gain /= normalizer;
    }

    void run(RGB &rgb) const {
        if (ops.exposure != 0) {
            for (auto &value : rgb) value *= exposureGain;
            checkWorking(rgb);
        }
        if (hasBalance) {
            for (size_t c = 0; c < rgb.size(); ++c) rgb[c] *= balanceGain[c];
            checkWorking(rgb);
        }
        if (ops.contrast != 1) {
            double scale = std::pow(std::max(luminance(rgb), 1e-8) / 0.18, ops.contrast - 1);
            for (auto &value : rgb) value *= scale;
            checkWorking(rgb);
        }
        if (hasCurve) {
            for (auto &value : rgb) {
                double encoded = encodeSRGB(value);
                size_t lower = static_cast<size_t>(std::clamp(std::floor(encoded * 4), 0.0, 3.0));
                double ordinate = ops.curve[lower] +
                    (ops.curve[lower + 1] - ops.curve[lower]) * (4 * encoded - lower);
                value = decodeSRGB(ordinate);
            }
            checkWorking(rgb);
        }
        if (hasSplitTone) {
            double y = std::clamp(luminance(rgb), 0.0, 1.0);
            double t = 1 - y;
            double shadowWeight = 4 * y * t * t;
            double highlightWeight = 4 * y * y * t;
            for (size_t c = 0; c < rgb.size(); ++c) {
                rgb[c] += shadowWeight * shadow[c] + highlightWeight * highlight[c];
            }
            checkWorking(rgb);
        }
        if (ops.saturation != 1) {
            double y = luminance(rgb);
            for (auto &value : rgb) value = y + ops.saturation * (value - y);
            checkWorking(rgb);
        }
    }
};

void applyLUT(const TGCompiledRecipe &recipe, RGB &rgb, TGRenderDiagnostics &diagnostics) {
    if (recipe.lutStrength == 0) return;

    size_t n = recipe.lutSize;
    std::array<size_t, 3> base{};
    RGB ratio{};
    for (size_t c = 0; c < rgb.size(); ++c) {
        double bounded = std::clamp(rgb[c], 0.0, 1.0);
        diagnostics.lut_domain_clipped += bounded != rgb[c];
        double position = encodeSRGB(bounded) * (n - 1);
        base[c] = std::min(static_cast<size_t>(std::floor(position)), n - 2);
        ratio[c] = position - base[c];
    }
    RGB result{};
    for (size_t b = 0; b < 2; ++b) {
        for (size_t g = 0; g < 2; ++g) {
            for (size_t r = 0; r < 2; ++r) {
                double weight = (r ? ratio[0] : 1 - ratio[0]) * (g ? ratio[1] : 1 - ratio[1]) *
                    (b ? ratio[2] : 1 - ratio[2]);
                size_t index = ((base[0] + r) + n * ((base[1] + g) + n * (base[2] + b))) * 3;
                for (size_t c = 0; c < rgb.size(); ++c) result[c] += weight * recipe.lut[index + c];
            }
        }
    }
    for (size_t c = 0; c < rgb.size(); ++c) {
        rgb[c] = (1 - recipe.lutStrength) * rgb[c] + recipe.lutStrength * decodeSRGB(result[c]);
    }
    checkWorking(rgb);
}

double sampleMask(std::span<const uint8_t> mask, uint32_t width, uint32_t height, double x, double y) {
    auto texel = [&](size_t column, size_t row) {
        size_t offset = 2 * (row * width + column);
        return mask[offset] | (uint16_t(mask[offset + 1]) << 8);
    };
    if (width == 1 && height == 1) return texel(0, 0) / 65535.0;
    double u = x * width - 0.5;
    double v = y * height - 0.5;
    int left = static_cast<int>(std::floor(u));
    int top = static_cast<int>(std::floor(v));
    double tx = u - left;
    double ty = v - top;
    int rightEdge = static_cast<int>(width) - 1;
    int bottomEdge = static_cast<int>(height) - 1;
    size_t x0 = std::clamp(left, 0, rightEdge);
    size_t x1 = std::clamp(left + 1, 0, rightEdge);
    size_t y0 = std::clamp(top, 0, bottomEdge);
    size_t y1 = std::clamp(top + 1, 0, bottomEdge);
    double upper = std::lerp(texel(x0, y0), texel(x1, y0), tx);
    double lower = std::lerp(texel(x0, y1), texel(x1, y1), tx);
    return std::clamp(std::lerp(upper, lower, ty) / 65535, 0.0, 1.0);
}

double lockCoverage(const TGResolvedAppearanceLock &lock, double x, double y) {
    return sampleMask(lock.mask, lock.binding->mask_width, lock.binding->mask_height, x, y);
}

struct PreparedLocalLayer {
    const TGResolvedLocalLayer &layer;
    PreparedOps operations;

    void apply(RGB &rgb, double x, double y) const {
        if (layer.opacity == 0) return;
        double coverage = sampleMask(layer.mask, layer.width, layer.height, x, y);
        double weight = coverage * layer.opacity;
        if (weight == 0) return;

        RGB target = rgb;
        operations.run(target);
        if (weight == 1) {
            rgb = target;
        } else if (target != rgb) {
            for (size_t c = 0; c < rgb.size(); ++c) {
                rgb[c] = (1 - weight) * rgb[c] + weight * target[c];
            }
            checkWorking(rgb);
        }
    }
};

class CPUBackend final : public TGBackend {
public:
    void render(const TGCompiledRecipe &recipe, const TGFrameView &input,
                TGFrameView &output, const TGRenderRequest &request,
                const TGPreparedFrame &frame, std::span<const TGResolvedLocalLayer> layers,
                std::span<const TGResolvedAppearanceLock> locks, TGRenderDiagnostics &diagnostics) override {
        const PreparedOps operations(recipe.ops);
        std::vector<PreparedLocalLayer> preparedLayers;
        preparedLayers.reserve(layers.size());
        for (const auto &layer : layers) preparedLayers.push_back({layer, PreparedOps(layer.ops)});
        for (size_t y = 0; y < frame.height; ++y) {
            tg_check_cancelled(request);
            const auto *source = input.rgba + (y + frame.sourceY) * (input.stride_bytes / sizeof(float)) +
                4 * frame.sourceX;
            auto *destination = output.rgba + y * (output.stride_bytes / sizeof(float));
            for (size_t x = 0; x < frame.width; ++x, source += 4, destination += 4) {
                float alpha = source[3];
                require(std::isfinite(alpha) && alpha >= 0 && alpha <= 1, TG_E_UNSUPPORTED_MEDIA,
                        "Invalid source alpha");
                RGB rgb{};
                for (size_t c = 0; c < rgb.size(); ++c) {
                    double value = source[c];
                    require(std::isfinite(value), TG_E_UNSUPPORTED_MEDIA, "Nonfinite source sample");
                    if (frame.inputProfile != TG_PROFILE_LINEAR) {
                        double bounded = std::clamp(value, 0.0, 1.0);
                        diagnostics.input_range_clipped += bounded != value;
                        value = decode(bounded, frame.inputProfile);
                    }
                    rgb[c] = value;
                }
                destination[3] = alpha;
                if (alpha == 0) {
                    for (size_t c = 0; c < rgb.size(); ++c) destination[c] = 0;
                    continue;
                }
                checkWorking(rgb);
                const auto applyLayers = [&](size_t begin, size_t end) {
                    if (begin == end) return;
                    const double sourceX = (static_cast<double>(frame.sourceX + x) + 0.5) / input.width;
                    const double sourceY = (static_cast<double>(frame.sourceY + y) + 0.5) / input.height;
                    for (size_t i = begin; i < end; ++i) preparedLayers[i].apply(rgb, sourceX, sourceY);
                };
                applyLayers(0, frame.lightingCount);
                operations.run(rgb);
                applyLUT(recipe, rgb, diagnostics);
                applyLayers(frame.lightingCount, preparedLayers.size());
                if (!locks.empty()) {
                    const auto lock = tg_appearance_lock_pixel(locks, input, frame.sourceX + x, frame.sourceY + y);
                    if (lock.baseline) {
                        for (size_t c = 0; c < rgb.size(); ++c) {
                            rgb[c] = lock.coverage == 1 ? lock.baseline[c] :
                                std::lerp(rgb[c], double(lock.baseline[c]), lock.coverage);
                        }
                        checkWorking(rgb);
                    }
                }
                bool pixelClipped = false;
                for (size_t c = 0; c < rgb.size(); ++c) {
                    diagnostics.negative_channels += rgb[c] < 0;
                    diagnostics.above_one_channels += rgb[c] > 1;
                    double bounded = std::clamp(rgb[c], 0.0, 1.0);
                    pixelClipped |= bounded != rgb[c];
                    destination[c] = static_cast<float>(frame.preClamp ? rgb[c] : encode(bounded, frame.outputProfile));
                }
                diagnostics.pixels_clipped += pixelClipped;
            }
        }
    }
};

size_t checkedExtent(const TGFrameView &frame) {
    require(frame.struct_size >= sizeof(TGFrameView) && frame.rgba, TG_E_SCHEMA,
            "Invalid frame descriptor");
    require(frame.width > 0 && frame.height > 0 && frame.width <= 32768 && frame.height <= 32768 &&
            frame.width <= 100000000 / frame.height, TG_E_RESOURCE_LIMIT, "Frame exceeds still size limits");
    require(frame.top_left_normalized == 1 && frame.straight_alpha == 1, TG_E_SCHEMA,
            "Frame must be top-left oriented with straight alpha");
    size_t rowBytes = frame.width * bytesPerPixel;
    require(frame.stride_bytes >= rowBytes && frame.stride_bytes % alignof(float) == 0 &&
            reinterpret_cast<uintptr_t>(frame.rgba) % alignof(float) == 0, TG_E_SCHEMA,
            "Invalid RGBA frame stride or alignment");
    size_t lastRow = frame.height - 1;
    require(lastRow <= (std::numeric_limits<size_t>::max() - rowBytes) / frame.stride_bytes,
            TG_E_SCHEMA, "Frame byte extent overflow");
    size_t required = lastRow * frame.stride_bytes + rowBytes;
    require(required <= frame.capacity_bytes &&
            required <= std::numeric_limits<uintptr_t>::max() - reinterpret_cast<uintptr_t>(frame.rgba),
            TG_E_SCHEMA, "Frame buffer cannot hold declared extent");
    return required;
}

TGProfile inputProfile(const TGCompiledRecipe &recipe, const TGFrameView &input,
                       const TGRenderRequest &request) {
    if (request.input_stage == TG_PROFILE_ENCODED) {
        require(input.profile == recipe.inputProfile, TG_E_COLOR_PROFILE_UNKNOWN,
                "Encoded source profile and recipe do not match");
        return input.profile;
    }
    require(request.input_stage == TG_WORKING_LINEAR, TG_E_SCHEMA, "Unknown render input stage");
    const auto *provenance = request.decode_provenance;
    require(input.profile == TG_PROFILE_LINEAR && provenance &&
            provenance->struct_size >= sizeof(TGDecodeProvenance) &&
            provenance->source_profile == recipe.inputProfile && provenance->source_sha256 &&
            request.source_sha256 && tg_valid_sha256(request.source_sha256) &&
            std::string_view(provenance->source_sha256) == request.source_sha256 &&
            provenance->conversion_id && std::string_view(provenance->conversion_id) == "tg-color-1" &&
            provenance->source_ticks == request.source_ticks &&
            provenance->source_timescale == request.source_timescale, TG_E_SCHEMA,
            "Working-linear buffer provenance does not match the request");
    return input.profile;
}

TGProfile outputProfile(const TGCompiledRecipe &recipe, const TGRenderRequest &request, bool allowsPreClamp) {
    if (request.output_stage == TG_PRE_CLAMP_WORKING_LINEAR) {
        require(allowsPreClamp && request.purpose == TG_ANALYSIS && request.view_profile == TG_PROFILE_DEFAULT,
                TG_E_SCHEMA, "Pre-clamp working output is available only for baseline analysis");
        return TG_PROFILE_LINEAR;
    }
    if (request.output_stage == TG_WORKING_LINEAR) {
        require(request.view_profile == TG_PROFILE_DEFAULT, TG_E_SCHEMA,
                "Working-linear output cannot have a display profile");
        return TG_PROFILE_LINEAR;
    }
    require(request.output_stage == TG_PROFILE_ENCODED, TG_E_SCHEMA, "Unknown render output stage");
    if (request.view_profile == TG_PROFILE_DEFAULT) return recipe.outputProfile;
    require(request.purpose == TG_PREVIEW && request.view_profile == TG_PROFILE_SRGB, TG_E_SCHEMA,
            "Only a preview can request the sRGB view override");
    return request.view_profile;
}

TGPreparedFrame prepareFrame(const TGCompiledRecipe &recipe, const TGFrameView &input,
                             const TGFrameView &output, const TGRenderRequest &request, bool allowsPreClamp) {
    require(request.struct_size >= sizeof(TGRenderRequest) && request.source_timescale > 0 &&
            (request.purpose == TG_PREVIEW || request.purpose == TG_ANALYSIS || request.purpose == TG_EXPORT),
            TG_E_SCHEMA, "Invalid render request");
    size_t inputExtent = checkedExtent(input);
    size_t outputExtent = checkedExtent(output);
    uintptr_t inputAddress = reinterpret_cast<uintptr_t>(input.rgba);
    uintptr_t outputAddress = reinterpret_cast<uintptr_t>(output.rgba);
    require(inputAddress + inputExtent <= outputAddress || outputAddress + outputExtent <= inputAddress,
            TG_E_SCHEMA, "Input and output buffers must not alias");
    bool full = request.region_x == 0 && request.region_y == 0 &&
                request.region_width == 0 && request.region_height == 0;
    size_t width = full ? input.width : request.region_width;
    size_t height = full ? input.height : request.region_height;
    require(request.region_x < input.width && request.region_y < input.height &&
            width <= input.width - request.region_x && height <= input.height - request.region_y &&
            width == output.width && height == output.height, TG_E_SCHEMA, "Invalid render region");
    auto encodedOutput = outputProfile(recipe, request, allowsPreClamp);
    require(output.profile == encodedOutput, TG_E_COLOR_PROFILE_UNKNOWN, "Output profile mismatch");
    return {width, height, request.region_x, request.region_y, inputProfile(recipe, input, request), encodedOutput,
            request.output_stage == TG_PRE_CLAMP_WORKING_LINEAR};
}

bool sameSourceTime(int64_t ticks, int32_t scale, const TGRenderRequest &request) {
    int64_t rhsScale = request.source_timescale;
    // Products of remainders fit int64 even when cross-multiplying the ticks would overflow.
    return scale > 0 && ticks / scale == request.source_ticks / rhsScale &&
        (ticks % scale) * rhsScale == (request.source_ticks % rhsScale) * scale;
}

bool beforeTime(int64_t lhsTicks, int32_t lhsScale, int64_t rhsTicks, int32_t rhsScale) {
    int64_t lhsWhole = lhsTicks / lhsScale;
    int64_t rhsWhole = rhsTicks / rhsScale;
    if (lhsWhole != rhsWhole) return lhsWhole < rhsWhole;
    return (lhsTicks % lhsScale) * rhsScale < (rhsTicks % rhsScale) * lhsScale;
}

std::span<const uint8_t> checkedMask(const uint8_t *mask, size_t byteLength, uint32_t width, uint32_t height,
                                     const TGFrameView &output, size_t outputExtent) {
    require(width > 0 && height > 0, TG_E_SCHEMA, "Invalid mask dimensions");
    require(width <= TG_MAX_MASK_DIMENSION_V1 && height <= TG_MAX_MASK_DIMENSION_V1,
            TG_E_RESOURCE_LIMIT, "Mask dimensions exceed the baseline profile");
    size_t expectedBytes = size_t{2} * width * height;
    uintptr_t maskAddress = reinterpret_cast<uintptr_t>(mask);
    uintptr_t outputAddress = reinterpret_cast<uintptr_t>(output.rgba);
    require(mask && byteLength == expectedBytes &&
            expectedBytes <= std::numeric_limits<uintptr_t>::max() - maskAddress,
            TG_E_SCHEMA, "Mask byte length does not match its dimensions");
    require(maskAddress + expectedBytes <= outputAddress || outputAddress + outputExtent <= maskAddress,
            TG_E_SCHEMA, "Mask and output buffers must not alias");
    return {mask, expectedBytes};
}

std::vector<TGResolvedLocalLayer> prepareLocalLayers(const TGResolvedLocalLayersV1 *local,
                                                      const TGRenderRequest &request,
                                                      const TGFrameView &output) {
    if (!local) return {};
    require(local->struct_size >= sizeof(TGResolvedLocalLayersV1) && sameSourceTime(local->source_ticks, local->source_timescale, request),
            TG_E_SCHEMA, "Local layers are not bound to the requested source time");
    require(local->layer_count <= TG_MAX_LOCAL_LAYERS_V1, TG_E_RESOURCE_LIMIT,
            "At most eight local layers are supported");
    require(local->layer_count == 0 || local->layers, TG_E_SCHEMA, "Missing local layer descriptors");
    size_t outputExtent = checkedExtent(output);

    std::vector<TGResolvedLocalLayer> prepared;
    prepared.reserve(local->layer_count);
    for (size_t i = 0; i < local->layer_count; ++i) {
        const auto &layer = local->layers[i];
        require(layer.struct_size == sizeof(TGResolvedLocalLayerV1) && layer.ops_json &&
                std::isfinite(layer.opacity) && layer.opacity >= 0 && layer.opacity <= 1,
                TG_E_SCHEMA, "Invalid local layer descriptor");
        auto mask = checkedMask(layer.mask_uint16le, layer.mask_byte_length, layer.mask_width,
                                layer.mask_height, output, outputExtent);
        prepared.push_back({tg_parse_operations(layer.ops_json, layer.ops_json_length), layer.opacity,
                            mask, layer.mask_width, layer.mask_height});
    }
    return prepared;
}

bool validLockID(std::string_view id) {
    if (id.size() != 36 || id[14] != '7' || std::string_view("89ab").find(id[19]) == std::string_view::npos) {
        return false;
    }
    for (size_t i = 0; i < id.size(); ++i) {
        bool separator = i == 8 || i == 13 || i == 18 || i == 23;
        char c = id[i];
        bool hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
        if (separator ? c != '-' : !hex) return false;
    }
    return true;
}

TGAppearanceSupport maskSupport(std::span<const uint8_t> mask, size_t width, size_t height,
                                const TGFrameView &input) {
    size_t left = width, top = height, right = 0, bottom = 0;
    for (size_t y = 0; y < height; ++y) {
        for (size_t x = 0; x < width; ++x) {
            const auto offset = 2 * (y * width + x);
            if (mask[offset] == 0 && mask[offset + 1] == 0) continue;
            left = std::min(left, x);
            top = std::min(top, y);
            right = std::max(right, x + 1);
            bottom = std::max(bottom, y + 1);
        }
    }
    if (right == 0) return {};
    // Each texel contributes within one texel of its center. Round
    // outwards on the full source grid for both conflict checks and rendering.
    auto start = [](size_t first, size_t maskSize, size_t sourceSize) {
        const double edge = std::max(0.0, static_cast<double>(first) - 0.5);
        return static_cast<size_t>(std::floor(edge * sourceSize / maskSize));
    };
    auto end = [](size_t afterLast, size_t maskSize, size_t sourceSize) {
        const double edge = std::min(static_cast<double>(maskSize), static_cast<double>(afterLast) + 0.5);
        return static_cast<size_t>(std::ceil(edge * sourceSize / maskSize));
    };
    return {start(left, width, input.width), start(top, height, input.height),
            end(right, width, input.width), end(bottom, height, input.height)};
}

std::vector<TGResolvedAppearanceLock> prepareAppearanceLocks(const TGResolvedAppearanceLocksV1 *appearance,
                                                              const TGRenderRequest &request,
                                                              const TGFrameView &input,
                                                              const TGFrameView &output) {
    if (!appearance) return {};
    require(appearance->struct_size >= sizeof(TGResolvedAppearanceLocksV1) &&
            sameSourceTime(appearance->source_ticks, appearance->source_timescale, request),
            TG_E_SCHEMA, "Appearance locks are not bound to the requested source time");
    require(appearance->lock_count <= TG_MAX_APPEARANCE_LOCKS_V1, TG_E_RESOURCE_LIMIT,
            "At most four appearance locks are supported");
    require(appearance->baseline_count <= appearance->lock_count &&
            (appearance->lock_count == 0 || appearance->locks) &&
            (appearance->baseline_count == 0 || appearance->baselines), TG_E_SCHEMA,
            "Invalid appearance lock and baseline counts");
    if (appearance->lock_count == 0) return {};
    size_t outputExtent = checkedExtent(output);
    uintptr_t outputAddress = reinterpret_cast<uintptr_t>(output.rgba);
    std::span baselines(appearance->baselines, appearance->baseline_count);
    for (size_t i = 0; i < baselines.size(); ++i) {
        const auto &baseline = baselines[i];
        require(baseline.struct_size == sizeof(TGResolvedAppearanceBaselineV1) &&
                baseline.recipe_sha256 && tg_valid_sha256(baseline.recipe_sha256),
                TG_E_SCHEMA, "Invalid appearance baseline descriptor");
        for (const auto &other : baselines.first(i)) {
            require(std::string_view(other.recipe_sha256) != baseline.recipe_sha256, TG_E_SCHEMA,
                    "Duplicate appearance baseline digest");
        }
        const auto &frame = baseline.working_linear;
        size_t extent = checkedExtent(frame);
        require(frame.width == input.width && frame.height == input.height && frame.profile == TG_PROFILE_LINEAR,
                TG_E_SCHEMA, "Appearance baseline must match the full source dimensions and use working RGB");
        uintptr_t address = reinterpret_cast<uintptr_t>(frame.rgba);
        require(address + extent <= outputAddress || outputAddress + outputExtent <= address,
                TG_E_SCHEMA, "Appearance baseline and output buffers must not alias");
    }
    std::vector<TGResolvedAppearanceLock> prepared;
    prepared.reserve(appearance->lock_count);
    for (size_t i = 0; i < appearance->lock_count; ++i) {
        const auto &binding = appearance->locks[i];
        require(binding.struct_size == sizeof(TGResolvedAppearanceLockV1) &&
                binding.lock_id && validLockID(binding.lock_id) &&
                binding.baseline_recipe_sha256 && tg_valid_sha256(binding.baseline_recipe_sha256),
                TG_E_SCHEMA, "Invalid appearance lock descriptor");
        require(binding.start_timescale > 0 && binding.end_timescale > 0 &&
                !beforeTime(request.source_ticks, request.source_timescale, binding.start_ticks, binding.start_timescale) &&
                beforeTime(request.source_ticks, request.source_timescale, binding.end_ticks, binding.end_timescale),
                TG_E_SCHEMA, "Appearance lock range does not cover the requested source time");
        for (size_t j = 0; j < i; ++j) {
            require(std::string_view(appearance->locks[j].lock_id) != binding.lock_id,
                    TG_E_SCHEMA, "Duplicate appearance lock ID");
        }
        auto baseline = std::find_if(baselines.begin(), baselines.end(), [&](const auto &candidate) {
            return std::string_view(candidate.recipe_sha256) == binding.baseline_recipe_sha256;
        });
        require(baseline != baselines.end(), TG_E_ARTIFACT_MISSING, "Missing resolved appearance baseline");
        auto mask = checkedMask(binding.mask_uint16le, binding.mask_byte_length, binding.mask_width,
                                binding.mask_height, output, outputExtent);
        tg_check_cancelled(request);
        const auto support = maskSupport(mask, binding.mask_width, binding.mask_height, input);
        if (!support.empty()) prepared.push_back({&binding, &*baseline, mask, support});
    }
    std::sort(prepared.begin(), prepared.end(), [](const auto &lhs, const auto &rhs) {
        auto leftDigest = std::string_view(lhs.baseline->recipe_sha256);
        auto rightDigest = std::string_view(rhs.baseline->recipe_sha256);
        if (leftDigest != rightDigest) return leftDigest < rightDigest;
        return std::string_view(lhs.binding->lock_id) < rhs.binding->lock_id;
    });
    return prepared;
}

std::string describeLock(const TGResolvedAppearanceLockV1 &lock) {
    return std::string(lock.lock_id) + " [" +
        std::to_string(lock.start_ticks) + "/" + std::to_string(lock.start_timescale) + "," +
        std::to_string(lock.end_ticks) + "/" + std::to_string(lock.end_timescale) + ")";
}

void validateLockOverlap(std::span<const TGResolvedAppearanceLock> locks, const TGFrameView &input,
                         const TGRenderRequest &request) {
    // Sorted by baseline digest. One group uses the maximum and cannot conflict.
    if (locks.empty() || locks.front().baseline == locks.back().baseline) return;
    TGAppearanceSupport possible{input.width, input.height, 0, 0};
    for (size_t i = 0; i < locks.size(); ++i) {
        for (size_t j = i + 1; j < locks.size(); ++j) {
            if (locks[i].baseline == locks[j].baseline) continue;
            const auto &a = locks[i].support;
            const auto &b = locks[j].support;
            const TGAppearanceSupport shared{std::max(a.left, b.left), std::max(a.top, b.top),
                                     std::min(a.right, b.right), std::min(a.bottom, b.bottom)};
            if (shared.empty()) continue;
            possible.left = std::min(possible.left, shared.left);
            possible.top = std::min(possible.top, shared.top);
            possible.right = std::max(possible.right, shared.right);
            possible.bottom = std::max(possible.bottom, shared.bottom);
        }
    }
    // Check the remaining pixels in the original scan order so the first
    // reported conflict stays deterministic, even for an independently requested tile.
    for (size_t y = possible.top; y < possible.bottom; ++y) {
        tg_check_cancelled(request);
        double sourceY = (static_cast<double>(y) + 0.5) / input.height;
        for (size_t x = possible.left; x < possible.right; ++x) {
            double sourceX = (static_cast<double>(x) + 0.5) / input.width;
            const TGResolvedAppearanceLock *first = nullptr;
            for (const auto &lock : locks) {
                if (!lock.support.contains(x, y) || (first && first->baseline == lock.baseline)) continue;
                if (lockCoverage(lock, sourceX, sourceY) <= 1e-6) continue;
                if (first) {
                    auto details = "E_LOCK_CONFLICT " + describeLock(*first->binding) + " overlaps " +
                        describeLock(*lock.binding);
                    throw TGCoreError(TG_E_LOCK_CONFLICT, details.c_str());
                }
                first = &lock;
            }
        }
    }
}

void renderFrame(TGEngine *engine, const TGCompiledRecipe *recipe, const TGFrameView *input,
                 TGFrameView *output, const TGRenderRequest *request, const TGResolvedLocalLayersV1 *local,
                 const TGResolvedAppearanceLocksV1 *appearance, uint32_t lightingCount = 0) {
    require(engine && recipe && input && output && request, TG_E_SCHEMA, "Missing render argument");
    TGPreparedFrame frame = prepareFrame(*recipe, *input, *output, *request, appearance != nullptr);
    auto layers = prepareLocalLayers(local, *request, *output);
    require(lightingCount <= layers.size(), TG_E_SCHEMA, "Invalid lighting layer count");
    for (uint32_t i = 0; i < lightingCount; ++i) {
        const auto &ops = layers[i].ops;
        const TGOps identity{};
        require(ops.contrast == 1 && ops.saturation == 1 && ops.curve == identity.curve &&
                ops.shadow == identity.shadow && ops.highlight == identity.highlight,
                TG_E_SCHEMA, "Lighting layers accept only exposure and balance");
    }
    frame.lightingCount = lightingCount;
    if (appearance) tg_check_cancelled(*request);
    auto locks = prepareAppearanceLocks(appearance, *request, *input, *output);
    validateLockOverlap(locks, *input, *request);
    require(recipe->lutSize == 0 || !recipe->lut.empty(), TG_E_ARTIFACT_MISSING,
            "Pinned LUT artifact is unavailable");
    size_t diagnosticBytes = request->diagnostics ? request->diagnostics->struct_size : 0;
    require(!request->diagnostics || diagnosticBytes >= offsetof(TGRenderDiagnostics, gpu_elapsed_nanoseconds),
            TG_E_SCHEMA, "Invalid diagnostics storage");
    TGRenderDiagnostics diagnostics{};
    diagnostics.struct_size = sizeof(diagnostics);
    diagnostics.pixel_count = frame.width * frame.height;
    if (recipe->detail.struct_size && recipe->lutStrength > 0) {
        require(frame.width == input->width && frame.height == input->height, TG_E_OUT_OF_SCOPE,
                "Local contrast requires a complete source frame");
        // First render global colour to the caller's scratch/output buffer.
        // Keep out-of-range values for local layers and for baseline analysis.
        auto global = frame;
        global.outputProfile = TG_PROFILE_LINEAR;
        global.preClamp = true;
        const std::span<const TGResolvedLocalLayer> ordered(layers);
        engine->backend->render(*recipe, *input, *output, *request, global,
                                ordered.first(lightingCount), {}, diagnostics);
        tg_detail::apply(*output, *request, *recipe);

        // Final compositing is pointwise. This private CPU pass reads each RGBA
        // before writing that same pixel. User buffers still cannot alias.
        diagnostics.negative_channels = diagnostics.above_one_channels = diagnostics.pixels_clipped = 0;
        frame.inputProfile = TG_PROFILE_LINEAR;
        frame.lightingCount = 0;
        CPUBackend().render(TGCompiledRecipe{}, *output, *output, *request, frame,
                            ordered.subspan(lightingCount), locks, diagnostics);
    } else {
        engine->backend->render(*recipe, *input, *output, *request, frame, layers, locks, diagnostics);
    }
    if (request->diagnostics) {
        diagnosticBytes = std::min(diagnosticBytes, sizeof(TGRenderDiagnostics));
        diagnostics.struct_size = static_cast<uint32_t>(diagnosticBytes);
        std::memcpy(request->diagnostics, &diagnostics, diagnosticBytes);
    }
}
}

TGAppearanceLockPixel tg_appearance_lock_pixel(std::span<const TGResolvedAppearanceLock> locks,
                                                const TGFrameView &input, size_t x, size_t y) {
    TGAppearanceLockPixel selected;
    for (const auto &lock : locks) {
        if (!lock.support.contains(x, y)) continue;
        const double sourceX = (static_cast<double>(x) + 0.5) / input.width;
        const double sourceY = (static_cast<double>(y) + 0.5) / input.height;
        double coverage = lockCoverage(lock, sourceX, sourceY);
        if (coverage <= selected.coverage) continue;
        const auto &baseline = lock.baseline->working_linear;
        selected = {baseline.rgba + y * (baseline.stride_bytes / sizeof(float)) + 4 * x, coverage};
        if (coverage == 1) break;
    }
    // For tolerated overlaps, use the strongest mask. Sorting by digest resolves an exact
    // tie consistently and lets weight 1 restore the baseline without interference.
    if (selected.baseline) {
        for (size_t channel = 0; channel < 3; ++channel) {
            require(std::isfinite(selected.baseline[channel]), TG_E_SCHEMA, "Nonfinite appearance baseline RGB");
            require(std::abs(selected.baseline[channel]) <= 1e6f, TG_E_RESOURCE_LIMIT, "NUMERICAL_RANGE_EXCEEDED");
        }
    }
    return selected;
}

#ifndef __APPLE__
std::unique_ptr<TGBackend> tg_create_metal_backend() {
    throw TGCoreError(TG_E_BACKEND_UNAVAILABLE, "Metal is unavailable on this host");
}
#endif

extern "C" uint32_t tg_abi_version(void) { return 1; }

extern "C" TGEngine *tg_engine_create(const char *backend_id, TGError *error) {
    std::unique_ptr<TGEngine> engine;
    auto status = checkABI(error, [&] {
        require(backend_id, TG_E_SCHEMA, "Missing backend identifier");
        auto name = std::string_view(backend_id);
        std::unique_ptr<TGBackend> backend;
        if (name == "cpu") backend = std::make_unique<CPUBackend>();
        else if (name == "metal") backend = tg_create_metal_backend();
        else throw TGCoreError(TG_E_BACKEND_UNAVAILABLE, "Unknown renderer backend");
        engine = std::make_unique<TGEngine>(TGEngine{std::move(backend)});
    });
    return status == TG_OK ? engine.release() : nullptr;
}

extern "C" int tg_recipe_compile(TGEngine *engine, const uint8_t *json, size_t length,
                                 TGCompiledRecipe **out_recipe, TGError *error) {
    if (out_recipe) *out_recipe = nullptr;
    return checkABI(error, [&] {
        require(engine && json && out_recipe, TG_E_SCHEMA, "Invalid compile arguments");
        auto recipe = tg_parse_recipe({reinterpret_cast<const char *>(json), length});
        *out_recipe = new TGCompiledRecipe(std::move(recipe));
    });
}

extern "C" int tg_recipe_bind_lut(const TGCompiledRecipe *recipe, const char *manifest_sha256,
                                  const float *rgb_vertices, size_t value_count,
                                  TGCompiledRecipe **out_recipe, TGError *error) {
    return tg_recipe_bind_lut_detail_v1(recipe, manifest_sha256, rgb_vertices, value_count, nullptr, out_recipe, error);
}

extern "C" int tg_recipe_bind_lut_detail_v1(const TGCompiledRecipe *recipe, const char *manifest_sha256,
                                            const float *rgb_vertices, size_t value_count,
                                            const TGDetailContrastV1 *detail, TGCompiledRecipe **out_recipe, TGError *error) {
    if (out_recipe) *out_recipe = nullptr;
    return checkABI(error, [&] {
        require(!detail || tg_detail::valid(*detail), TG_E_SCHEMA, "Invalid local contrast parameters");
        require(recipe && manifest_sha256 && rgb_vertices && out_recipe && recipe->lutSize,
                TG_E_SCHEMA, "Invalid LUT bind arguments");
        size_t n = recipe->lutSize;
        require(recipe->lutDigest == manifest_sha256 && value_count == n * n * n * 3,
                TG_E_SCHEMA, "LUT artifact does not match its recipe reference");
        for (size_t i = 0; i < value_count; ++i) {
            float value = rgb_vertices[i];
            // Past black and white, so that a table can bend where a colour clips. The final clamp comes later.
            require(std::isfinite(value) && value >= -0.5f && value <= 1.5f,
                    TG_E_SCHEMA, "LUT vertices must be finite in [-0.5,1.5]");
        }
        auto bound = std::make_unique<TGCompiledRecipe>(*recipe);
        bound->lut.assign(rgb_vertices, rgb_vertices + value_count);
        const bool active = detail && (detail->shadows || detail->midtones || detail->highlights);
        bound->detail = active ? *detail : TGDetailContrastV1{};
        *out_recipe = bound.release();
    });
}

extern "C" int tg_render(TGEngine *engine, const TGCompiledRecipe *recipe,
                         const TGFrameView *input, TGFrameView *output,
                         const TGRenderRequest *request, TGError *error) {
    return checkABI(error, [&] {
        renderFrame(engine, recipe, input, output, request, nullptr, nullptr);
    });
}

extern "C" int tg_render_with_local_layers_v1(TGEngine *engine, const TGCompiledRecipe *recipe,
                                             const TGFrameView *input, TGFrameView *output,
                                             const TGRenderRequest *request,
                                             const TGResolvedLocalLayersV1 *local_layers, TGError *error) {
    return checkABI(error, [&] {
        require(local_layers, TG_E_SCHEMA, "Missing resolved local layers");
        renderFrame(engine, recipe, input, output, request, local_layers, nullptr);
    });
}

extern "C" int tg_render_with_appearance_locks_v1(TGEngine *engine, const TGCompiledRecipe *recipe,
                                                 const TGFrameView *input, TGFrameView *output,
                                                 const TGRenderRequest *request,
                                                 const TGResolvedLocalLayersV1 *local_layers,
                                                 const TGResolvedAppearanceLocksV1 *appearance_locks, TGError *error) {
    return checkABI(error, [&] {
        require(appearance_locks, TG_E_SCHEMA, "Missing resolved appearance locks");
        renderFrame(engine, recipe, input, output, request, local_layers, appearance_locks);
    });
}

extern "C" int tg_render_with_lighting_v1(TGEngine *engine, const TGCompiledRecipe *recipe,
                                           const TGFrameView *input, TGFrameView *output,
                                           const TGRenderRequest *request, const TGResolvedLocalLayersV1 *local_layers,
                                           uint32_t lighting_count, const TGResolvedAppearanceLocksV1 *appearance_locks,
                                           TGError *error) {
    return checkABI(error, [&] {
        require(local_layers && lighting_count > 0, TG_E_SCHEMA, "Missing resolved lighting layers");
        renderFrame(engine, recipe, input, output, request, local_layers, appearance_locks, lighting_count);
    });
}

extern "C" void tg_recipe_destroy(TGCompiledRecipe *recipe) { delete recipe; }
extern "C" void tg_engine_destroy(TGEngine *engine) { delete engine; }
