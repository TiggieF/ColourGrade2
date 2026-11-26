#include "themegrade_core.h"

#include <bit>
#include <charconv>
#include <cerrno>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <system_error>
#include <vector>

#include <unistd.h>

namespace {
void usage() {
    std::cerr << "Usage: tg-render RECIPE INPUT WIDTH HEIGHT INPUT_PROFILE OUTPUT_PROFILE OUTPUT "
              << "[--linear-rgb-fixture VERIFIED_SHA256] [--source-time TICKS TIMESCALE] [--pre-clamp] "
              << "[--lut MANIFEST_SHA256 VERTICES] [--local-layer OPS MASK] [--metal]\n"
              << "Default input and output are packed top-left RGBA float32 little-endian. "
              << "The linear fixture option accepts packed RGB float32 and supplied verified provenance.\n";
}

TGProfile profile(std::string_view name) {
    if (name == "srgb_display_v1") return TG_PROFILE_SRGB;
    if (name == "rec709_bt1886_zero_black_v1") return TG_PROFILE_REC709;
    throw std::runtime_error("Unsupported encoded profile identifier");
}

template<typename Integer>
Integer integer(std::string_view text) {
    Integer result = 0;
    auto parsed = std::from_chars(text.data(), text.data() + text.size(), result);
    if (parsed.ec != std::errc() || parsed.ptr != text.data() + text.size()) {
        throw std::runtime_error("Invalid fixture integer");
    }
    return result;
}

size_t dimension(std::string_view text) {
    auto result = integer<size_t>(text);
    if (result == 0 || result > 32768) {
        throw std::runtime_error("Invalid fixture dimension");
    }
    return result;
}

std::vector<float> unpackFloats(const std::vector<uint8_t> &bytes) {
    if (bytes.size() % sizeof(float) != 0) throw std::runtime_error("Truncated float array");
    std::vector<float> result(bytes.size() / sizeof(float));
    for (size_t i = 0; i < result.size(); ++i) {
        uint32_t word = 0;
        for (unsigned b = 0; b < 4; ++b) word |= uint32_t(bytes[i * sizeof(float) + b]) << (8 * b);
        result[i] = std::bit_cast<float>(word);
    }
    return result;
}

std::vector<uint8_t> readBytes(const char *path, size_t limit) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    auto len = static_cast<std::streamoff>(file.tellg());
    if (!file || len < 0 || static_cast<uint64_t>(len) > limit) {
        throw std::runtime_error("Cannot read bounded input file");
    }
    std::vector<uint8_t> data(static_cast<size_t>(len));
    file.seekg(0);
    if (!file.read(reinterpret_cast<char *>(data.data()), len)) {
        throw std::runtime_error("Truncated input file");
    }
    return data;
}

TGFrameView frame(std::vector<float> &rgba, size_t width, size_t height, TGProfile encoding) {
    return {sizeof(TGFrameView), rgba.data(), width, height, 4 * width * sizeof(float),
            rgba.size() * sizeof(float), encoding, 1, 1};
}

void installNew(const char *path, const std::vector<float> &frame) {
    std::string staging = std::string(path) + ".partial.XXXXXX";
    int fd = mkstemp(staging.data());
    if (fd < 0) throw std::system_error(errno, std::generic_category(), "Create staging output");
    const auto *raw = reinterpret_cast<const char *>(frame.data());
    size_t remaining = frame.size() * sizeof(float);
    int failure = 0;
    while (remaining > 0) {
        auto len = write(fd, raw, remaining);
        if (len < 0 && errno == EINTR) continue;
        if (len <= 0) {
            failure = len == 0 ? EIO : errno;
            break;
        }
        raw += len;
        remaining -= static_cast<size_t>(len);
    }
    if (!failure && fsync(fd) != 0) failure = errno;
    if (close(fd) != 0 && !failure) failure = errno;
    if (!failure && link(staging.c_str(), path) != 0) failure = errno;
    unlink(staging.c_str());
    if (failure) throw std::system_error(failure, std::generic_category(), "Publish new fixture output");
}
}

int main(int argc, char **argv) {
    static_assert(std::endian::native == std::endian::little);
    if (argc < 8) {
        usage();
        return 2;
    }
    try {
        const char *verifiedFixtureDigest = nullptr;
        const char *backend = "cpu";
        const char *lutManifest = nullptr;
        const char *lutPath = nullptr;
        const char *localOpsPath = nullptr;
        const char *localMaskPath = nullptr;
        int64_t ticks = 0;
        int32_t timescale = 1;
        bool timed = false;
        bool preClamp = false;
        for (int i = 8; i < argc; ++i) {
            std::string_view flag = argv[i];
            if (flag == "--linear-rgb-fixture" && !verifiedFixtureDigest && i + 1 < argc) {
                verifiedFixtureDigest = argv[++i];
            } else if (flag == "--source-time" && !timed && i + 2 < argc) {
                timed = true;
                ticks = integer<int64_t>(argv[++i]);
                timescale = integer<int32_t>(argv[++i]);
            } else if (flag == "--pre-clamp" && !preClamp) {
                preClamp = true;
            } else if (flag == "--lut" && !lutManifest && i + 2 < argc) {
                lutManifest = argv[++i];
                lutPath = argv[++i];
            } else if (flag == "--local-layer" && !localOpsPath && i + 2 < argc) {
                localOpsPath = argv[++i];
                localMaskPath = argv[++i];
            } else if (flag == "--metal" && std::string_view(backend) != "metal") {
                backend = "metal";
            } else {
                throw std::runtime_error("Unknown or duplicate fixture option");
            }
        }
        auto width = dimension(argv[3]);
        auto height = dimension(argv[4]);
        if (width > 100000000 / height) throw std::runtime_error("Fixture exceeds the still size limit");
        auto inputProfile = profile(argv[5]);
        auto outputProfile = profile(argv[6]);
        auto encodedRecipe = readBytes(argv[1], 8 * 1024 * 1024);
        size_t inputChannels = verifiedFixtureDigest ? 3 : 4;
        auto inputSamples = unpackFloats(readBytes(argv[2], width * height * inputChannels * sizeof(float)));
        if (inputSamples.size() != width * height * inputChannels) {
            throw std::runtime_error("Fixture byte count does not match its declared extent");
        }
        std::vector<float> input(width * height * 4, 1.0f);
        for (size_t pixel = 0; pixel < width * height; ++pixel) {
            for (size_t channel = 0; channel < inputChannels; ++channel) {
                input[pixel * 4 + channel] = inputSamples[pixel * inputChannels + channel];
            }
        }
        std::vector<float> output(input.size());
        auto sourceFrame = frame(input, width, height, verifiedFixtureDigest ? TG_PROFILE_LINEAR : inputProfile);
        auto outputFrame = frame(output, width, height, preClamp ? TG_PROFILE_LINEAR : outputProfile);
        TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), inputProfile, verifiedFixtureDigest,
                                      "tg-color-1", ticks, timescale};
        TGRenderDiagnostics diagnostics{};
        diagnostics.struct_size = sizeof(diagnostics);
        TGRenderRequest request{};
        request.struct_size = sizeof(request);
        request.purpose = preClamp ? TG_ANALYSIS : TG_EXPORT;
        request.input_stage = verifiedFixtureDigest ? TG_WORKING_LINEAR : TG_PROFILE_ENCODED;
        request.output_stage = preClamp ? TG_PRE_CLAMP_WORKING_LINEAR : TG_PROFILE_ENCODED;
        request.source_ticks = ticks;
        request.source_timescale = timescale;
        request.source_sha256 = verifiedFixtureDigest;
        request.decode_provenance = verifiedFixtureDigest ? &provenance : nullptr;
        request.diagnostics = &diagnostics;
        TGError error{};
        error.struct_size = sizeof(error);
        std::unique_ptr<TGEngine, decltype(&tg_engine_destroy)> engine(tg_engine_create(backend, &error),
                                                                       &tg_engine_destroy);
        if (!engine) throw std::runtime_error(error.detail);
        TGCompiledRecipe *rawRecipe = nullptr;
        if (tg_recipe_compile(engine.get(), encodedRecipe.data(), encodedRecipe.size(), &rawRecipe, &error) != TG_OK) {
            throw std::runtime_error(error.detail);
        }
        std::unique_ptr<TGCompiledRecipe, decltype(&tg_recipe_destroy)> recipe(rawRecipe, &tg_recipe_destroy);
        if (lutManifest) {
            auto vertices = unpackFloats(readBytes(lutPath, 65 * 65 * 65 * 3 * sizeof(float)));
            TGCompiledRecipe *bound = nullptr;
            if (tg_recipe_bind_lut(recipe.get(), lutManifest, vertices.data(), vertices.size(), &bound, &error) != TG_OK) {
                throw std::runtime_error(error.detail);
            }
            recipe.reset(bound);
        }
        std::vector<uint8_t> localOps;
        std::vector<uint8_t> localMask;
        TGResolvedLocalLayerV1 layer{};
        TGResolvedLocalLayersV1 layers{sizeof(layers), ticks, timescale, 1, &layer};
        if (localOpsPath) {
            if (width > TG_MAX_MASK_DIMENSION_V1 || height > TG_MAX_MASK_DIMENSION_V1) {
                throw std::runtime_error("Local fixture mask exceeds maximum extent");
            }
            localOps = readBytes(localOpsPath, 8 * 1024 * 1024);
            localMask = readBytes(localMaskPath, width * height * sizeof(uint16_t));
            layer = {sizeof(layer), localOps.data(), localOps.size(), 1, localMask.data(), localMask.size(),
                     static_cast<uint32_t>(width), static_cast<uint32_t>(height)};
        }
        int status;
        if (preClamp) {
            TGResolvedAppearanceLocksV1 noLocks{sizeof(noLocks), ticks, timescale, 0, nullptr, 0, nullptr};
            status = tg_render_with_appearance_locks_v1(engine.get(), recipe.get(), &sourceFrame, &outputFrame,
                                                       &request, localOpsPath ? &layers : nullptr, &noLocks, &error);
        } else if (localOpsPath) {
            status = tg_render_with_local_layers_v1(engine.get(), recipe.get(), &sourceFrame, &outputFrame,
                                                    &request, &layers, &error);
        } else {
            status = tg_render(engine.get(), recipe.get(), &sourceFrame, &outputFrame, &request, &error);
        }
        if (status != TG_OK) {
            throw std::runtime_error(error.detail);
        }
        installNew(argv[7], output);
        std::cout << "{ \"backend\": \"" << backend << "\", \"pixel_count\": " << diagnostics.pixel_count
                  << ", \"input_range_clipped\": " << diagnostics.input_range_clipped
                  << ", \"lut_domain_clipped\": " << diagnostics.lut_domain_clipped
                  << ", \"negative_channels\": " << diagnostics.negative_channels
                  << ", \"above_one_channels\": " << diagnostics.above_one_channels
                  << ", \"pixels_clipped\": " << diagnostics.pixels_clipped << " }\n";
    } catch (const std::exception &failure) {
        std::cerr << failure.what() << '\n';
        return 1;
    }
}
