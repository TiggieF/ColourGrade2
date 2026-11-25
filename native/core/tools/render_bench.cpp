#include "themegrade_core.h"

#include <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace {
using Clock = std::chrono::steady_clock;
constexpr std::string_view identityOperations = R"([
    {"op_id":"exposure","params":{"ev":0}},
    {"op_id":"balance","params":{"warmth":0,"tint":0}},
    {"op_id":"contrast","params":{"amount":1}},
    {"op_id":"curve","params":{"y":[0,0.25,0.5,0.75,1]}},
    {"op_id":"split_tone","params":{"shadow_rgb":[0,0,0],"highlight_rgb":[0,0,0]}},
    {"op_id":"saturation","params":{"amount":1}}
])";
constexpr std::string_view creativeOperations = R"([
    {"op_id":"exposure","params":{"ev":1}},
    {"op_id":"balance","params":{"warmth":0.5,"tint":-0.25}},
    {"op_id":"contrast","params":{"amount":1.25}},
    {"op_id":"curve","params":{"y":[0.02,0.18,0.52,0.85,0.98]}},
    {"op_id":"split_tone","params":{"shadow_rgb":[0.03,0,0.04],"highlight_rgb":[0.02,0.01,0]}},
    {"op_id":"saturation","params":{"amount":1.25}}
])";

constexpr std::string_view reducedExposureOperations = R"([
    {"op_id":"exposure","params":{"ev":-1}},
    {"op_id":"balance","params":{"warmth":0,"tint":0}},
    {"op_id":"contrast","params":{"amount":1}},
    {"op_id":"curve","params":{"y":[0,0.25,0.5,0.75,1]}},
    {"op_id":"split_tone","params":{"shadow_rgb":[0,0,0],"highlight_rgb":[0,0,0]}},
    {"op_id":"saturation","params":{"amount":1}}
])";

std::string sha256(const void *bytes, size_t count) {
    if (count > UINT32_MAX) throw std::runtime_error("Hash size exceeds benchmark range");
    std::array<unsigned char, CC_SHA256_DIGEST_LENGTH> digest{};
    CC_SHA256(bytes, static_cast<CC_LONG>(count), digest.data());
    std::string result;
    constexpr char hex[] = "0123456789abcdef";
    for (auto byte : digest) {
        result += hex[byte >> 4];
        result += hex[byte & 15];
    }
    return result;
}

std::vector<float> lutVertices() {
    std::vector<float> vertices;
    constexpr float denominator = 32.0f;
    for (int b = 0; b <= 32; ++b) {
        for (int g = 0; g <= 32; ++g) {
            for (int r = 0; r <= 32; ++r) {
                float red = static_cast<float>(r) / denominator;
                float green = static_cast<float>(g) / denominator;
                float blue = static_cast<float>(b) / denominator;
                vertices.insert(vertices.end(), {red * (0.9f + 0.1f * green), 0.97f * green, blue});
            }
        }
    }
    return vertices;
}

std::string lutManifestDigest(const std::vector<float> &vertices) {
    std::string manifest = R"({"artifact_type":"lut3d","input_domain":"srgb_encoded_v1","output_domain":"srgb_encoded_v1","schema_version":"1.0.0","size":33,"source_file_sha256":null,"vertex_blob_sha256":")";
    manifest += sha256(vertices.data(), vertices.size() * sizeof(float));
    manifest += R"(","vertex_format":"rgb_float32le","vertex_order":"r_fastest"})";
    return sha256(manifest.data(), manifest.size());
}

std::string recipe(std::string_view operations, std::string_view lutDigest = {}) {
    std::string result = R"({"schema_version":"1.0.0","engine_version":"tg-color-1",
       "source_asset_id":"019bb0b5-0000-7000-8000-000000000001","clip_instance_id":"019bb0b5-0000-7000-8000-000000000002",
       "input_profile_id":"srgb_display_v1","working_space_id":"linear_rec709_d65","output_profile_id":"srgb_display_v1",
       "global_keyframes":[],"local_layers":[],"appearance_locks":[],"global_ops":)";
    result += operations;
    result += R"(,"global_lut":)";
    if (lutDigest.empty()) {
        result += "null";
    } else {
        result += R"({"sha256":")";
        result += lutDigest;
        result += R"(","size":33,"strength":1,"input_domain":"srgb_encoded_v1"})";
    }
    result += '}';
    return result;
}

float encode(double linear) {
    return static_cast<float>(linear <= 0.0031308 ? 12.92 * linear : 1.055 * std::pow(linear, 1.0 / 2.4) - 0.055);
}

std::vector<float> inputFrame(size_t width, size_t height) {
    std::vector<float> pixels;
    pixels.reserve(width * height * 4);
    for (size_t y = 0; y < height; ++y) {
        for (size_t x = 0; x < width; ++x) {
            pixels.insert(pixels.end(), {
                encode(static_cast<double>(x) / static_cast<double>(std::max<size_t>(1, width - 1))),
                encode(static_cast<double>(y) / static_cast<double>(std::max<size_t>(1, height - 1))),
                encode(static_cast<double>((x + 2 * y) % 257) / 256.0),
                1
            });
        }
    }
    return pixels;
}

TGFrameView frame(std::vector<float> &rgba, size_t width, size_t height) {
    return {sizeof(TGFrameView), rgba.data(), width, height, width * 4 * sizeof(float),
            rgba.size() * sizeof(float), TG_PROFILE_SRGB, 1, 1};
}

std::vector<float> renderBaseline(TGEngine *engine, std::string_view bytes, const TGFrameView &source) {
    TGError error{};
    error.struct_size = sizeof(error);
    TGCompiledRecipe *unowned = nullptr;
    if (tg_recipe_compile(engine, reinterpret_cast<const uint8_t *>(bytes.data()), bytes.size(),
                          &unowned, &error) != TG_OK) throw std::runtime_error(error.detail);
    std::unique_ptr<TGCompiledRecipe, decltype(&tg_recipe_destroy)> compiled(unowned, &tg_recipe_destroy);
    std::vector<float> pixels(source.width * source.height * 4);
    auto output = frame(pixels, source.width, source.height);
    output.profile = TG_PROFILE_LINEAR;
    TGRenderRequest request{};
    request.struct_size = sizeof(request);
    request.purpose = TG_ANALYSIS;
    request.output_stage = TG_PRE_CLAMP_WORKING_LINEAR;
    request.source_timescale = 24;
    const TGResolvedAppearanceLocksV1 empty{sizeof(empty), 0, 24, 0, nullptr, 0, nullptr};
    if (tg_render_with_appearance_locks_v1(engine, compiled.get(), &source, &output, &request,
                                          nullptr, &empty, &error) != TG_OK) {
        throw std::runtime_error(error.detail);
    }
    return pixels;
}

struct SpatialFixture {
    uint32_t width = 0;
    uint32_t height = 0;
    std::vector<std::vector<uint8_t>> masks;
    std::vector<TGResolvedLocalLayerV1> layers;
    std::array<TGResolvedAppearanceLockV1, 2> locks{};
    std::array<TGResolvedAppearanceBaselineV1, 2> baselines{};
    std::array<std::string, 2> baselineDigests;
    std::array<std::vector<float>, 2> baselinePixels;

    SpatialFixture(std::string_view workload, TGEngine *engine, const TGFrameView &source, int64_t end) {
        size_t count = workload == "PFM-04" ? 4 : workload == "PFM-05" ? 8 : 0;
        const bool useLocks = workload == "PFM-06";
        if (!count && !useLocks) return;
        const double scale = std::min(1.0, 512.0 / static_cast<double>(std::max(source.width, source.height)));
        width = static_cast<uint32_t>(std::lround(static_cast<double>(source.width) * scale));
        height = static_cast<uint32_t>(std::lround(static_cast<double>(source.height) * scale));
        if (width < 12 || height < 12) throw std::runtime_error("Spatial fixture requires a raster at least 12 by 12");
        masks.resize(useLocks ? locks.size() : count, std::vector<uint8_t>(width * height * 2));
        for (auto &mask : masks) {
            if (useLocks) break;
            layers.push_back({sizeof(TGResolvedLocalLayerV1),
                reinterpret_cast<const uint8_t *>(creativeOperations.data()), creativeOperations.size(),
                0.75, mask.data(), mask.size(), width, height});
        }
        if (!useLocks) return;

        const std::array gradeBytes{recipe(identityOperations), recipe(reducedExposureOperations)};
        const std::array<const char *, 2> ids{"019bb0b5-0000-7000-8000-000000000003",
                                              "019bb0b5-0000-7000-8000-000000000004"};
        for (size_t i = 0; i < locks.size(); ++i) {
            baselineDigests[i] = sha256(gradeBytes[i].data(), gradeBytes[i].size());
            baselinePixels[i] = renderBaseline(engine, gradeBytes[i], source);
            auto view = frame(baselinePixels[i], source.width, source.height);
            view.profile = TG_PROFILE_LINEAR;
            baselines[i] = {sizeof(TGResolvedAppearanceBaselineV1), baselineDigests[i].c_str(), view};
            locks[i] = {sizeof(TGResolvedAppearanceLockV1), ids[i], baselineDigests[i].c_str(),
                        0, 24, end, 24, masks[i].data(), masks[i].size(), width, height};
        }
    }

    void prepare(size_t sample) {
        const size_t boxWidth = width / 4;
        const size_t boxHeight = height / 3;
        for (size_t i = 0; i < masks.size(); ++i) {
            auto &mask = masks[i];
            std::fill(mask.begin(), mask.end(), 0);
            // Leave a gap between the two lock boxes after bilinear sampling.
            const size_t x = !layers.empty() ? (sample + 13 * i) % (width - boxWidth + 1)
                : i * (width - width / 3) + sample % (width / 3 - boxWidth + 1);
            const size_t y = (sample * (i + 1) + 7 * i) % (height - boxHeight + 1);
            for (size_t row = y; row < y + boxHeight; ++row) {
                const size_t start = (row * width + x) * 2;
                std::fill_n(mask.data() + start, boxWidth * 2, uint8_t{255});
            }
        }
    }

    int render(TGEngine *engine, const TGCompiledRecipe *recipe, const TGFrameView &input,
               TGFrameView &output, const TGRenderRequest &request, TGError &error) const {
        if (masks.empty()) return tg_render(engine, recipe, &input, &output, &request, &error);
        if (!layers.empty()) {
            const TGResolvedLocalLayersV1 packet{sizeof(packet), request.source_ticks, request.source_timescale,
                                                 layers.size(), layers.data()};
            return tg_render_with_local_layers_v1(engine, recipe, &input, &output, &request, &packet, &error);
        }
        const TGResolvedAppearanceLocksV1 packet{sizeof(packet), request.source_ticks, request.source_timescale,
                                                 locks.size(), locks.data(), baselines.size(), baselines.data()};
        return tg_render_with_appearance_locks_v1(engine, recipe, &input, &output, &request,
                                                  nullptr, &packet, &error);
    }

    void writeDigests() const {
        if (masks.empty()) return;
        std::cout << ",\"mask_width\":" << width << ",\"mask_height\":" << height
                  << ",\"local_layers\":" << layers.size() << ",\"appearance_locks\":"
                  << (layers.empty() ? locks.size() : 0) << ",\"last_mask_sha256\":[";
        for (size_t i = 0; i < masks.size(); ++i) {
            if (i) std::cout << ',';
            std::cout << '"' << sha256(masks[i].data(), masks[i].size()) << '"';
        }
        std::cout << "],\"baseline_recipe_wire_sha256\":[";
        if (layers.empty()) {
            std::cout << '"' << baselineDigests[0] << "\",\"" << baselineDigests[1] << '"';
        }
        std::cout << ']';
    }
};

size_t integer(std::string_view text, size_t upper) {
    size_t result = 0;
    auto parsed = std::from_chars(text.data(), text.data() + text.size(), result);
    if (parsed.ec != std::errc() || parsed.ptr != text.data() + text.size() || result == 0 || result > upper) {
        throw std::runtime_error("Invalid benchmark size or repeat count");
    }
    return result;
}

void distribution(std::vector<double> values) {
    if (values.empty()) {
        std::cout << "null";
        return;
    }
    std::sort(values.begin(), values.end());
    auto p = [&](double quantile) { return values[static_cast<size_t>(std::ceil(quantile * values.size())) - 1]; };
    std::cout << "{\"count\":" << values.size() << ",\"median\":" << p(0.5)
              << ",\"p95\":" << p(0.95) << ",\"p99\":" << p(0.99) << ",\"max\":" << values.back() << "}";
}
}

int main(int argc, char **argv) {
    if (argc < 5 || argc > 8) {
        std::cerr << "Usage: tg-render-bench BACKEND PFM-01|PFM-02|PFM-03|PFM-04|PFM-05|PFM-06 WIDTH HEIGHT [WARMUPS] [FRAMES] [REPEATS]\n";
        return 2;
    }
    try {
        std::string_view workload = argv[2];
        constexpr std::array workloads{"PFM-01", "PFM-02", "PFM-03", "PFM-04", "PFM-05", "PFM-06"};
        if (std::find(workloads.begin(), workloads.end(), workload) == workloads.end()) {
            throw std::runtime_error("Unknown render workload");
        }
        size_t width = integer(argv[3], 32768);
        size_t height = integer(argv[4], 32768);
        if (width > 100000000 / height) throw std::runtime_error("Fixture exceeds still size limit");
        size_t warmups = argc > 5 ? integer(argv[5], 1000) : 20;
        size_t frames = argc > 6 ? integer(argv[6], 10000) : 200;
        size_t repeats = argc > 7 ? integer(argv[7], 10) : 5;

        TGError error{};
        error.struct_size = sizeof(error);
        std::unique_ptr<TGEngine, decltype(&tg_engine_destroy)> engine(tg_engine_create(argv[1], &error),
                                                                       &tg_engine_destroy);
        if (!engine) throw std::runtime_error(error.detail);
        std::vector<float> lut = workload == "PFM-03" ? lutVertices() : std::vector<float>{};
        auto lutDigest = lut.empty() ? std::string{} : lutManifestDigest(lut);
        auto recipeJSON = recipe(workload == "PFM-01" ? identityOperations : creativeOperations, lutDigest);
        TGCompiledRecipe *unowned = nullptr;
        if (tg_recipe_compile(engine.get(), reinterpret_cast<const uint8_t *>(recipeJSON.data()), recipeJSON.size(),
                              &unowned, &error) != TG_OK) throw std::runtime_error(error.detail);
        std::unique_ptr<TGCompiledRecipe, decltype(&tg_recipe_destroy)> compiled(unowned, &tg_recipe_destroy);
        if (!lut.empty()) {
            if (tg_recipe_bind_lut(compiled.get(), lutDigest.c_str(), lut.data(), lut.size(),
                                   &unowned, &error) != TG_OK) throw std::runtime_error(error.detail);
            compiled.reset(unowned);
        }

        auto input = inputFrame(width, height);
        std::vector<float> output(input.size());
        auto in = frame(input, width, height);
        auto out = frame(output, width, height);
        TGRenderDiagnostics diagnostics{};
        diagnostics.struct_size = sizeof(diagnostics);
        TGRenderRequest request{};
        request.struct_size = sizeof(request);
        request.purpose = TG_PREVIEW;
        request.source_timescale = 24;
        request.diagnostics = &diagnostics;
        SpatialFixture spatial(workload, engine.get(), in, static_cast<int64_t>(warmups + frames));
        std::vector<double> abiMilliseconds;
        std::vector<double> gpuMilliseconds;
        for (size_t repeat = 0; repeat < repeats; ++repeat) {
            for (size_t step = 0; step < warmups + frames; ++step) {
                spatial.prepare(step);
                request.source_ticks = static_cast<int64_t>(step);
                auto start = Clock::now();
                int status = spatial.render(engine.get(), compiled.get(), in, out, request, error);
                auto elapsed = std::chrono::duration<double, std::milli>(Clock::now() - start);
                if (status != TG_OK) throw std::runtime_error(error.detail);
                if (step < warmups) continue;
                abiMilliseconds.push_back(elapsed.count());
                if (diagnostics.gpu_elapsed_nanoseconds) {
                    gpuMilliseconds.push_back(static_cast<double>(diagnostics.gpu_elapsed_nanoseconds) / 1e6);
                }
            }
        }
        if (std::string_view(argv[1]) == "metal" && gpuMilliseconds.size() != frames * repeats) {
            throw std::runtime_error("Metal did not report a completed GPU time for every measured frame");
        }

        std::cout << std::setprecision(9)
                  << "{\"backend\":\"" << argv[1] << "\",\"engine_version\":\"tg-color-1\""
                  << ",\"workload\":\"" << workload << "\",\"width\":" << width << ",\"height\":" << height
                  << ",\"warmups_per_repeat\":" << warmups << ",\"frames_per_repeat\":" << frames
                  << ",\"repeats\":" << repeats << ",\"percentile\":\"nearest_rank\""
                  << ",\"recipe_wire_sha256\":\"" << sha256(recipeJSON.data(), recipeJSON.size()) << '"'
                  << ",\"source_rgba_sha256\":\"" << sha256(input.data(), input.size() * sizeof(float)) << '"'
                  << ",\"lut_manifest_sha256\":";
        if (lutDigest.empty()) std::cout << "null";
        else std::cout << '"' << lutDigest << '"';
        std::cout << ",\"abi_render_ms\":";
        distribution(abiMilliseconds);
        std::cout << ",\"gpu_command_ms\":";
        distribution(gpuMilliseconds);
        spatial.writeDigests();
        std::cout << ",\"last_output_rgba_sha256\":\"" << sha256(output.data(), output.size() * sizeof(float)) << "\"}\n";
    } catch (const std::exception &failure) {
        std::cerr << failure.what() << '\n';
        return 1;
    }
}
