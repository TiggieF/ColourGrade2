#include "themegrade_core.h"

#include <array>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <string>
#include <vector>

namespace {
void expect(bool condition, const char *message) {
    if (!condition) {
        std::fprintf(stderr, "%s\n", message);
        std::exit(1);
    }
}
void close(float actual, double reference, double tolerance = 2e-6) {
    if (!std::isfinite(actual) || std::abs(actual - reference) > tolerance) {
        std::fprintf(stderr, "expected %.9f, found %.9f\n", reference, actual);
        std::exit(1);
    }
}

std::string recipe(const std::string &exposure = "0", const std::string &out = "srgb_display_v1",
                   const std::string &curve = "[0,0.25,0.5,0.75,1]",
                   const std::string &lut = "null", const std::string &saturation = "1",
                   const std::string &contrast = "1", const std::string &warmth = "0",
                   const std::string &tint = "0", const std::string &shadow = "[0,0,0]",
                   const std::string &highlight = "[0,0,0]") {
    return R"({"schema_version":"1.0.0","engine_version":"tg-color-1","source_asset_id":"019bb0b5-0000-7000-8000-000000000001","clip_instance_id":"019bb0b5-0000-7000-8000-000000000002","input_profile_id":"srgb_display_v1","working_space_id":"linear_rec709_d65","output_profile_id":")" + out +
           R"(","global_ops":[{"op_id":"exposure","params":{"ev":)" + exposure +
           R"(}},{"op_id":"balance","params":{"warmth":)" + warmth + R"(,"tint":)" + tint +
           R"(}},{"op_id":"contrast","params":{"amount":)" + contrast +
           R"(}},{"op_id":"curve","params":{"y":)" + curve +
           R"(}},{"op_id":"split_tone","params":{"shadow_rgb":)" + shadow + R"(,"highlight_rgb":)" + highlight +
           R"(}},{"op_id":"saturation","params":{"amount":)" + saturation +
           R"(}}],"global_keyframes":[],"global_lut":)" + lut + R"(,"local_layers":[],"appearance_locks":[]})";
}

TGCompiledRecipe *compile(TGEngine *engine, const std::string &json) {
    TGCompiledRecipe *compiled = nullptr;
    TGError error{};
    error.struct_size = sizeof(error);
    int result = tg_recipe_compile(engine, reinterpret_cast<const uint8_t *>(json.data()),
                                   json.size(), &compiled, &error);
    expect(result == TG_OK && compiled, error.detail);
    return compiled;
}

TGFrameView frame(float *data, size_t width, size_t height, TGProfile profile) {
    return {sizeof(TGFrameView), data, width, height, width * 4 * sizeof(float),
            width * height * 4 * sizeof(float), profile, 1, 1};
}

constexpr char digest[] = "0000000000000000000000000000000000000000000000000000000000000000";

TGRenderRequest request(TGRenderDiagnostics *diagnostics = nullptr) {
    TGRenderRequest value{};
    value.struct_size = sizeof(value);
    value.purpose = TG_EXPORT;
    value.source_timescale = 1;
    value.diagnostics = diagnostics;
    return value;
}

void assertCompileRejection(TGEngine *engine, const std::string &json, TGStatus code) {
    TGError error{};
    error.struct_size = sizeof(error);
    TGCompiledRecipe *compiled = nullptr;
    int result = tg_recipe_compile(engine, reinterpret_cast<const uint8_t *>(json.data()),
                                   json.size(), &compiled, &error);
    expect(result == static_cast<int>(code) && !compiled, "invalid recipe was not rejected");
}

void numericFixtures(TGEngine *engine) {
    auto run = [&](const std::string &wire, std::array<float, 4> pixels, TGProfile format,
                   const std::array<double, 3> &expected) {
        auto *compiled = compile(engine, wire);
        std::array<float, 4> rendered{};
        auto input = frame(pixels.data(), 1, 1, TG_PROFILE_LINEAR);
        auto output = frame(rendered.data(), 1, 1, format);
        auto renderRequest = request();
        TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), TG_PROFILE_SRGB, digest, "tg-color-1", 0, 1};
        renderRequest.input_stage = TG_WORKING_LINEAR;
        renderRequest.output_stage = format == TG_PROFILE_LINEAR ? TG_WORKING_LINEAR : TG_PROFILE_ENCODED;
        renderRequest.source_sha256 = digest;
        renderRequest.decode_provenance = &provenance;
        TGError error{};
        error.struct_size = sizeof(error);
        expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
        for (size_t c = 0; c < expected.size(); ++c) close(rendered[c], expected[c]);
        expect(rendered[3] == pixels[3], "alpha changed");
        tg_recipe_destroy(compiled);
    };
    run(recipe(), {0.125f, 0.125f, 0.125f, 1}, TG_PROFILE_LINEAR, {0.125, 0.125, 0.125});
    run(recipe("1"), {0.125f, 0.125f, 0.125f, 1}, TG_PROFILE_LINEAR, {0.25, 0.25, 0.25});
    run(recipe("1", "rec709_bt1886_zero_black_v1"), {0.125f, 0.125f, 0.125f, 1}, TG_PROFILE_REC709,
        {0.5612310241546865, 0.5612310241546865, 0.5612310241546865});
    run(recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "0"),
        {0.2f, 0.1f, 0.05f, 1}, TG_PROFILE_LINEAR, {0.11765, 0.11765, 0.11765});
    auto reduced = recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "0.5");
    run(reduced, {0.18f, 0.18f, 0.18f, 1}, TG_PROFILE_LINEAR, {0.18, 0.18, 0.18});
    run(reduced, {0.045f, 0.045f, 0.045f, 1}, TG_PROFILE_LINEAR, {0.09, 0.09, 0.09});
    run(recipe("0", "srgb_display_v1", "[0.1,0.25,0.5,0.75,1]"),
        {0, 0, 0, 1}, TG_PROFILE_SRGB, {0.1, 0.1, 0.1});
}

void frameValidation(TGEngine *engine) {
    auto *compiled = compile(engine, recipe("1", "rec709_bt1886_zero_black_v1"));
    std::array<float, 12> encoded{0.38857286f, 0.38857286f, 0.38857286f, 1,
                                  1.2f, -0.1f, 1.f, 0,
                                  0.f, 0.f, 0.f, 0.f};
    std::array<float, 8> rendered{};
    auto input = frame(encoded.data(), 2, 1, TG_PROFILE_SRGB);
    auto output = frame(rendered.data(), 2, 1, TG_PROFILE_REC709);
    TGRenderDiagnostics diagnostics{};
    diagnostics.struct_size = sizeof(diagnostics);
    auto renderRequest = request(&diagnostics);
    TGError error{};
    error.struct_size = sizeof(error);

    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    close(rendered[0], 0.5612310241546865);
    expect(std::all_of(rendered.begin() + 4, rendered.end(), [](float v) { return v == 0; }), "zero alpha RGB");
    expect(diagnostics.input_range_clipped == 2 && diagnostics.pixel_count == 2, "input range diagnostics");

    renderRequest.purpose = TG_PREVIEW;
    renderRequest.view_profile = TG_PROFILE_SRGB;
    output.profile = TG_PROFILE_SRGB;
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    close(rendered[0], 0.5370987304831942);

    renderRequest.cancel = [](void *) -> int { return 1; };
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_CANCELLED,
           "cancelled render succeeded");
    renderRequest.cancel = nullptr;

    input.stride_bytes = 1;
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_SCHEMA, "invalid stride");
    input = frame(encoded.data(), 2, 1, TG_PROFILE_SRGB);
    auto alias = frame(encoded.data(), 2, 1, TG_PROFILE_SRGB);
    expect(tg_render(engine, compiled, &input, &alias, &renderRequest, &error) == TG_E_SCHEMA, "aliased buffers");
    input.rgba[0] = std::numeric_limits<float>::quiet_NaN();
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_UNSUPPORTED_MEDIA,
           "nonfinite sample accepted");

    input.rgba[0] = 1e6f;
    input.profile = TG_PROFILE_LINEAR;
    renderRequest.input_stage = TG_WORKING_LINEAR;
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_SCHEMA,
           "unverified source linear data was admitted");
    TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), TG_PROFILE_SRGB, digest, "tg-color-1", 0, 1};
    renderRequest.source_sha256 = digest;
    renderRequest.decode_provenance = &provenance;
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_RESOURCE_LIMIT,
           "working luminance limit exceeded silently");
    tg_recipe_destroy(compiled);

    assertCompileRejection(engine, recipe("0", "srgb_display_v1", "[0,0.5,0.4,0.75,1]"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("4.1"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("0", "invented_profile"), TG_E_COLOR_PROFILE_UNKNOWN);
    auto duplicate = recipe();
    duplicate.insert(1, "\"schema_version\":\"1.0.0\",");
    assertCompileRejection(engine, duplicate, TG_E_SCHEMA);
    auto oldRecipe = recipe();
    oldRecipe.replace(oldRecipe.find("tg-color-1"), 10, "tg-color-0");
    assertCompileRejection(engine, oldRecipe, TG_E_VERSION);
}

TGCompiledRecipe *withCube(TGEngine *engine, const std::string &wire, bool identity) {
    auto *base = compile(engine, wire);
    constexpr size_t n = 17;
    std::vector<float> lut;
    for (size_t b = 0; b < n; ++b) {
        for (size_t g = 0; g < n; ++g) {
            for (size_t r = 0; r < n; ++r) {
                float red = static_cast<float>(r) / (n - 1);
                float green = static_cast<float>(g) / (n - 1);
                float blue = static_cast<float>(b) / (n - 1);
                lut.insert(lut.end(), {identity ? red : red * green, identity ? green : blue, identity ? blue : red});
            }
        }
    }
    TGError error{};
    error.struct_size = sizeof(error);
    TGCompiledRecipe *bound = nullptr;
    expect(tg_recipe_bind_lut(base, digest, lut.data(), lut.size() - 1, &bound, &error) == TG_E_SCHEMA,
           "incorrect vertex count accepted");
    expect(tg_recipe_bind_lut(base, digest, lut.data(), lut.size(), &bound, &error) == TG_OK && bound, error.detail);
    tg_recipe_destroy(base);
    return bound;
}

std::string cubeReference() {
    return std::string(R"({"sha256":")") + digest + R"(","size":17,"strength":1,"input_domain":"srgb_encoded_v1"})";
}

void lutFixtures(TGEngine *engine) {
    auto wire = recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", cubeReference());
    auto *identity = withCube(engine, wire, true);
    auto *product = withCube(engine, wire, false);
    std::array<float, 12> rgba{0.1f, 0.2f, 0.3f, 1, 1, 1, 1, 1, 0, 0, 0, 1};
    std::array<float, 12> rendered{};
    auto input = frame(rgba.data(), 3, 1, TG_PROFILE_SRGB);
    auto output = frame(rendered.data(), 3, 1, TG_PROFILE_SRGB);
    auto renderRequest = request();
    TGError error{};
    error.struct_size = sizeof(error);
    expect(tg_render(engine, identity, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    for (size_t c = 0; c < rgba.size(); ++c) close(rendered[c], rgba[c]);
    expect(tg_render(engine, product, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    close(rendered[0], 0.02);
    close(rendered[1], 0.3);
    close(rendered[2], 0.1);
    tg_recipe_destroy(product);
    tg_recipe_destroy(identity);
}

void metalParity(TGEngine *cpu) {
#ifdef __APPLE__
    TGError error{};
    error.struct_size = sizeof(error);
    auto *metal = tg_engine_create("metal", &error);
    expect(metal, error.detail);
    auto wire = recipe("0.4", "rec709_bt1886_zero_black_v1", "[0.01,0.2,0.53,0.79,0.99]",
                       cubeReference(), "1.25", "1.12", "0.42", "-0.32", "[0.04,0,-0.03]", "[0.02,0.01,0]");
    auto *cpuRecipe = withCube(cpu, wire, false);
    auto *metalRecipe = withCube(metal, wire, false);
    constexpr size_t width = 128;
    constexpr size_t height = 64;
    std::vector<float> rgba;
    for (size_t y = 0; y < height; ++y) {
        for (size_t x = 0; x < width; ++x) {
            rgba.insert(rgba.end(), {float(x) / (width - 1), float(y) / (height - 1),
                        float((x + 2 * y) % 257) / 256, x % 7 == 0 ? 0.25f : 1.f});
        }
    }
    std::vector<float> reference(rgba.size());
    std::vector<float> result(rgba.size());
    auto input = frame(rgba.data(), width, height, TG_PROFILE_SRGB);
    auto cpuOutput = frame(reference.data(), width, height, TG_PROFILE_REC709);
    auto metalOutput = frame(result.data(), width, height, TG_PROFILE_REC709);
    auto renderRequest = request();
    expect(tg_render(cpu, cpuRecipe, &input, &cpuOutput, &renderRequest, &error) == TG_OK, error.detail);
    expect(tg_render(metal, metalRecipe, &input, &metalOutput, &renderRequest, &error) == TG_OK, error.detail);
    double maximum = 0;
    for (size_t c = 0; c < result.size(); ++c) {
        close(result[c], reference[c], 2e-5);
        maximum = std::max(maximum, std::abs(double(result[c]) - reference[c]));
        if (c % 4 == 3) expect(result[c] == rgba[c], "Metal alpha mismatch");
    }
    std::printf("CPU/Metal max error on %zu samples: %.9g\n", result.size(), maximum);
    tg_recipe_destroy(metalRecipe);
    tg_recipe_destroy(cpuRecipe);
    tg_engine_destroy(metal);
#else
    (void)cpu;
    std::puts("Metal conformance skipped: a Metal device requires macOS");
#endif
}

void exposureFixture(TGEngine *engine) {
    auto *compiled = compile(engine, recipe("1"));
    std::array<float, 4> encoded{0.38857286f, 0.38857286f, 0.38857286f, 0.75f};
    std::array<float, 4> rendered{};
    auto input = frame(encoded.data(), 1, 1, TG_PROFILE_SRGB);
    auto output = frame(rendered.data(), 1, 1, TG_PROFILE_SRGB);
    auto renderRequest = request();
    TGError error{};
    error.struct_size = sizeof(error);
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    close(rendered[0], 0.5370987304831942);
    close(rendered[1], 0.5370987304831942);
    close(rendered[2], 0.5370987304831942);
    expect(rendered[3] == encoded[3], "alpha must be copied bit-for-bit");
    tg_recipe_destroy(compiled);
}
}

int main() {
    expect(tg_abi_version() == 1, "ABI version");
    TGError error{};
    error.struct_size = sizeof(error);
    auto *engine = tg_engine_create("cpu", &error);
    expect(engine, error.detail);
    exposureFixture(engine);
    numericFixtures(engine);
    frameValidation(engine);
    lutFixtures(engine);
    metalParity(engine);
    tg_engine_destroy(engine);
}
