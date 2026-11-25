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
              << "[--linear-rgb-fixture VERIFIED_SHA256] [--metal]\n"
              << "Default input and output are packed top-left RGBA float32 little-endian. "
              << "The linear fixture option accepts packed RGB float32 and supplied verified provenance.\n";
}

TGProfile profile(std::string_view name) {
    if (name == "srgb_display_v1") return TG_PROFILE_SRGB;
    if (name == "rec709_bt1886_zero_black_v1") return TG_PROFILE_REC709;
    throw std::runtime_error("Unsupported encoded profile identifier");
}

size_t dimension(std::string_view text) {
    size_t result = 0;
    auto parsed = std::from_chars(text.data(), text.data() + text.size(), result);
    if (parsed.ec != std::errc() || parsed.ptr != text.data() + text.size() ||
        result == 0 || result > 32768) {
        throw std::runtime_error("Invalid fixture dimension");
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
        for (int i = 8; i < argc; ++i) {
            std::string_view flag = argv[i];
            if (flag == "--linear-rgb-fixture" && !verifiedFixtureDigest && i + 1 < argc) {
                verifiedFixtureDigest = argv[++i];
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
        auto inputBytes = readBytes(argv[2], width * height * inputChannels * sizeof(float));
        if (inputBytes.size() != width * height * inputChannels * sizeof(float)) {
            throw std::runtime_error("Fixture byte count does not match its declared extent");
        }
        std::vector<float> input(width * height * 4, 1.0f);
        for (size_t pixel = 0; pixel < width * height; ++pixel) {
            for (size_t channel = 0; channel < inputChannels; ++channel) {
                uint32_t word = 0;
                size_t offset = (pixel * inputChannels + channel) * sizeof(float);
                for (unsigned b = 0; b < 4; ++b) word |= uint32_t(inputBytes[offset + b]) << (8 * b);
                input[pixel * 4 + channel] = std::bit_cast<float>(word);
            }
        }
        std::vector<float> output(input.size());
        auto sourceFrame = frame(input, width, height, verifiedFixtureDigest ? TG_PROFILE_LINEAR : inputProfile);
        auto outputFrame = frame(output, width, height, outputProfile);
        TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), inputProfile, verifiedFixtureDigest,
                                      "tg-color-1", 0, 1};
        TGRenderDiagnostics diagnostics{};
        diagnostics.struct_size = sizeof(diagnostics);
        TGRenderRequest request{};
        request.struct_size = sizeof(request);
        request.purpose = TG_EXPORT;
        request.input_stage = verifiedFixtureDigest ? TG_WORKING_LINEAR : TG_PROFILE_ENCODED;
        request.source_timescale = 1;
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
        if (tg_render(engine.get(), recipe.get(), &sourceFrame, &outputFrame, &request, &error) != TG_OK) {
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
