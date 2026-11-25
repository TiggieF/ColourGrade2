#include "core_internal.hpp"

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

struct PreparedLocalLayer {
    const TGResolvedLocalLayer &layer;
    PreparedOps operations;

    double texel(size_t x, size_t y) const {
        size_t offset = 2 * (y * layer.width + x);
        return layer.mask[offset] | (uint16_t(layer.mask[offset + 1]) << 8);
    }

    void apply(RGB &rgb, double x, double y) const {
        if (layer.opacity == 0) return;
        double u = x * layer.width - 0.5;
        double v = y * layer.height - 0.5;
        int left = static_cast<int>(std::floor(u));
        int top = static_cast<int>(std::floor(v));
        double tx = u - left;
        double ty = v - top;
        int rightEdge = static_cast<int>(layer.width) - 1;
        int bottomEdge = static_cast<int>(layer.height) - 1;
        size_t x0 = std::clamp(left, 0, rightEdge);
        size_t x1 = std::clamp(left + 1, 0, rightEdge);
        size_t y0 = std::clamp(top, 0, bottomEdge);
        size_t y1 = std::clamp(top + 1, 0, bottomEdge);
        double upper = std::lerp(texel(x0, y0), texel(x1, y0), tx);
        double lower = std::lerp(texel(x0, y1), texel(x1, y1), tx);
        double coverage = std::clamp(std::lerp(upper, lower, ty) / 65535, 0.0, 1.0);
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
                TGRenderDiagnostics &diagnostics) override {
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
                operations.run(rgb);
                applyLUT(recipe, rgb, diagnostics);
                if (!preparedLayers.empty()) {
                    double sourceX = (static_cast<double>(frame.sourceX + x) + 0.5) / input.width;
                    double sourceY = (static_cast<double>(frame.sourceY + y) + 0.5) / input.height;
                    for (const auto &layer : preparedLayers) layer.apply(rgb, sourceX, sourceY);
                }
                bool pixelClipped = false;
                for (size_t c = 0; c < rgb.size(); ++c) {
                    diagnostics.negative_channels += rgb[c] < 0;
                    diagnostics.above_one_channels += rgb[c] > 1;
                    double bounded = std::clamp(rgb[c], 0.0, 1.0);
                    pixelClipped |= bounded != rgb[c];
                    destination[c] = static_cast<float>(encode(bounded, frame.outputProfile));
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

TGProfile outputProfile(const TGCompiledRecipe &recipe, const TGRenderRequest &request) {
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
                             const TGFrameView &output, const TGRenderRequest &request) {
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
    auto encodedOutput = outputProfile(recipe, request);
    require(output.profile == encodedOutput, TG_E_COLOR_PROFILE_UNKNOWN, "Output profile mismatch");
    return {width, height, request.region_x, request.region_y, inputProfile(recipe, input, request), encodedOutput};
}

bool matchesSourceTime(const TGResolvedLocalLayersV1 &local, const TGRenderRequest &request) {
    int64_t lhsScale = local.source_timescale;
    int64_t rhsScale = request.source_timescale;
    // Products of remainders fit int64 even when cross-multiplying the ticks would overflow.
    return lhsScale > 0 &&
        local.source_ticks / lhsScale == request.source_ticks / rhsScale &&
        (local.source_ticks % lhsScale) * rhsScale == (request.source_ticks % rhsScale) * lhsScale;
}

std::vector<TGResolvedLocalLayer> prepareLocalLayers(const TGResolvedLocalLayersV1 *local,
                                                      const TGRenderRequest &request,
                                                      const TGFrameView &output) {
    if (!local) return {};
    require(local->struct_size >= sizeof(TGResolvedLocalLayersV1) && matchesSourceTime(*local, request),
            TG_E_SCHEMA, "Local layers are not bound to the requested source time");
    require(local->layer_count <= TG_MAX_LOCAL_LAYERS_V1, TG_E_RESOURCE_LIMIT,
            "At most eight local layers are supported");
    require(local->layer_count == 0 || local->layers, TG_E_SCHEMA, "Missing local layer descriptors");
    uintptr_t outputAddress = reinterpret_cast<uintptr_t>(output.rgba);
    size_t outputExtent = checkedExtent(output);

    std::vector<TGResolvedLocalLayer> prepared;
    prepared.reserve(local->layer_count);
    for (size_t i = 0; i < local->layer_count; ++i) {
        const auto &layer = local->layers[i];
        require(layer.struct_size == sizeof(TGResolvedLocalLayerV1) && layer.ops_json &&
                std::isfinite(layer.opacity) && layer.opacity >= 0 && layer.opacity <= 1,
                TG_E_SCHEMA, "Invalid local layer descriptor");
        require(layer.mask_width > 0 && layer.mask_height > 0, TG_E_SCHEMA, "Invalid mask dimensions");
        require(layer.mask_width <= TG_MAX_MASK_DIMENSION_V1 && layer.mask_height <= TG_MAX_MASK_DIMENSION_V1,
                TG_E_RESOURCE_LIMIT, "Mask dimensions exceed the baseline profile");
        size_t expectedBytes = size_t{2} * layer.mask_width * layer.mask_height;
        uintptr_t maskAddress = reinterpret_cast<uintptr_t>(layer.mask_uint16le);
        require(layer.mask_uint16le && layer.mask_byte_length == expectedBytes &&
                expectedBytes <= std::numeric_limits<uintptr_t>::max() - maskAddress,
                TG_E_SCHEMA, "Mask byte length does not match its dimensions");
        require(maskAddress + expectedBytes <= outputAddress || outputAddress + outputExtent <= maskAddress,
                TG_E_SCHEMA, "Mask and output buffers must not alias");
        prepared.push_back({tg_parse_operations(layer.ops_json, layer.ops_json_length), layer.opacity,
                            {layer.mask_uint16le, expectedBytes}, layer.mask_width, layer.mask_height});
    }
    return prepared;
}

void renderFrame(TGEngine *engine, const TGCompiledRecipe *recipe, const TGFrameView *input,
                 TGFrameView *output, const TGRenderRequest *request, const TGResolvedLocalLayersV1 *local) {
    require(engine && recipe && input && output && request, TG_E_SCHEMA, "Missing render argument");
    TGPreparedFrame frame = prepareFrame(*recipe, *input, *output, *request);
    auto layers = prepareLocalLayers(local, *request, *output);
    require(recipe->lutSize == 0 || !recipe->lut.empty(), TG_E_ARTIFACT_MISSING,
            "Pinned LUT artifact is unavailable");
    size_t diagnosticBytes = request->diagnostics ? request->diagnostics->struct_size : 0;
    require(!request->diagnostics || diagnosticBytes >= offsetof(TGRenderDiagnostics, gpu_elapsed_nanoseconds),
            TG_E_SCHEMA, "Invalid diagnostics storage");
    TGRenderDiagnostics diagnostics{};
    diagnostics.struct_size = sizeof(diagnostics);
    diagnostics.pixel_count = frame.width * frame.height;
    engine->backend->render(*recipe, *input, *output, *request, frame, layers, diagnostics);
    if (request->diagnostics) {
        diagnosticBytes = std::min(diagnosticBytes, sizeof(TGRenderDiagnostics));
        diagnostics.struct_size = static_cast<uint32_t>(diagnosticBytes);
        std::memcpy(request->diagnostics, &diagnostics, diagnosticBytes);
    }
}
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
    if (out_recipe) *out_recipe = nullptr;
    return checkABI(error, [&] {
        require(recipe && manifest_sha256 && rgb_vertices && out_recipe && recipe->lutSize,
                TG_E_SCHEMA, "Invalid LUT bind arguments");
        size_t n = recipe->lutSize;
        require(recipe->lutDigest == manifest_sha256 && value_count == n * n * n * 3,
                TG_E_SCHEMA, "LUT artifact does not match its recipe reference");
        for (size_t i = 0; i < value_count; ++i) {
            float value = rgb_vertices[i];
            require(std::isfinite(value) && value >= 0 && value <= 1,
                    TG_E_SCHEMA, "LUT vertices must be finite in [0,1]");
        }
        auto bound = std::make_unique<TGCompiledRecipe>(*recipe);
        bound->lut.assign(rgb_vertices, rgb_vertices + value_count);
        *out_recipe = bound.release();
    });
}

extern "C" int tg_render(TGEngine *engine, const TGCompiledRecipe *recipe,
                         const TGFrameView *input, TGFrameView *output,
                         const TGRenderRequest *request, TGError *error) {
    return checkABI(error, [&] {
        renderFrame(engine, recipe, input, output, request, nullptr);
    });
}

extern "C" int tg_render_with_local_layers_v1(TGEngine *engine, const TGCompiledRecipe *recipe,
                                             const TGFrameView *input, TGFrameView *output,
                                             const TGRenderRequest *request,
                                             const TGResolvedLocalLayersV1 *local_layers, TGError *error) {
    return checkABI(error, [&] {
        require(local_layers, TG_E_SCHEMA, "Missing resolved local layers");
        renderFrame(engine, recipe, input, output, request, local_layers);
    });
}

extern "C" void tg_recipe_destroy(TGCompiledRecipe *recipe) { delete recipe; }
extern "C" void tg_engine_destroy(TGEngine *engine) { delete engine; }
