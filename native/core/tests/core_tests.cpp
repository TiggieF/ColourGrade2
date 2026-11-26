#include "themegrade_core.h"

#include <array>
#include <bit>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <future>
#include <limits>
#include <string>
#include <string_view>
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

std::string opsFromRecipe(const std::string &wire) {
    auto start = wire.find("\"global_ops\":") + std::string_view("\"global_ops\":").size();
    return wire.substr(start, wire.find(",\"global_keyframes\":", start) - start);
}

TGResolvedLocalLayerV1 localLayer(const std::string &ops, double opacity,
                                  const uint8_t *bytes, size_t length, uint32_t width, uint32_t height) {
    return {sizeof(TGResolvedLocalLayerV1), reinterpret_cast<const uint8_t *>(ops.data()),
            ops.size(), opacity, bytes, length, width, height};
}

TGRenderRequest request(TGRenderDiagnostics *diagnostics = nullptr) {
    TGRenderRequest value{};
    value.struct_size = sizeof(value);
    value.purpose = TG_EXPORT;
    value.source_timescale = 1;
    value.diagnostics = diagnostics;
    return value;
}

void signedLocalFixtures(TGEngine *engine) {
    auto *compiled = compile(engine, recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "2"));
    std::array<float, 4> source{0.2f, 0.1f, 0.05f, 0.375f};
    std::array<float, 4> result{};
    auto input = frame(source.data(), 1, 1, TG_PROFILE_LINEAR);
    auto output = frame(result.data(), 1, 1, TG_PROFILE_LINEAR);
    TGRenderDiagnostics diagnostics{};
    diagnostics.struct_size = sizeof(diagnostics);
    auto renderRequest = request(&diagnostics);
    TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), TG_PROFILE_SRGB, digest, "tg-color-1", 3, 2};
    renderRequest.source_ticks = 3;
    renderRequest.source_timescale = 2;
    renderRequest.source_sha256 = digest;
    renderRequest.decode_provenance = &provenance;
    renderRequest.input_stage = TG_WORKING_LINEAR;
    renderRequest.output_stage = TG_WORKING_LINEAR;
    TGError error{};
    error.struct_size = sizeof(error);
    const std::array<uint8_t, 2> fullMask{255, 255};
    const auto identity = opsFromRecipe(recipe());
    const auto monochrome = opsFromRecipe(recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "0"));
    std::array<TGResolvedLocalLayerV1, 2> layers{
        localLayer(identity, 1, fullMask.data(), fullMask.size(), 1, 1),
        localLayer(monochrome, 1, fullMask.data(), fullMask.size(), 1, 1)
    };
    TGResolvedLocalLayersV1 local{sizeof(TGResolvedLocalLayersV1), 6, 4, 1, layers.data()};

    expect(tg_render_with_local_layers_v1(engine, compiled, &input, &output, &renderRequest, &local, &error)
           == TG_OK, error.detail);
    close(result[0], 0.28235);
    close(result[1], 0.08235);
    expect(result[2] == 0 && diagnostics.negative_channels == 1 && diagnostics.pixels_clipped == 1,
           "C16 must reach final clamp with one negative channel");
    expect(result[3] == source[3], "local identity changed source alpha");

    local.layer_count = 2;
    expect(tg_render_with_local_layers_v1(engine, compiled, &input, &output, &renderRequest, &local, &error)
           == TG_OK, error.detail);
    for (size_t c = 0; c < 3; ++c) close(result[c], 0.11765);
    expect(diagnostics.negative_channels == 0 && diagnostics.pixels_clipped == 0 && result[3] == source[3],
           "second layer needs all three signed channels, including negative blue");
    tg_recipe_destroy(compiled);
}

void appearanceLockFixtures(TGEngine *engine) {
    constexpr char otherDigest[] = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    constexpr char firstID[] = "019bb0b5-0000-7000-8000-000000000005";
    constexpr char secondID[] = "019bb0b5-0000-7000-8000-000000000006";
    auto *compiled = compile(engine, recipe());
    const auto expose = opsFromRecipe(recipe("1"));
    const std::array<uint8_t, 2> fullMask{255, 255};
    const std::array<uint8_t, 2> halfMask{0, 128};
    const std::array<uint8_t, 4> rightMask{0, 0, 255, 255};
    std::array<float, 4 * 4 * 2> source{}, baseline{}, otherBaseline{}, result{};
    for (size_t i = 0; i < source.size(); i += 4) {
        source[i] = 0.2f;
        source[i + 1] = 0.3f;
        source[i + 2] = 0.4f;
        source[i + 3] = i == 28 ? -0.0f : 0.375f;
        baseline[i] = -0.2f + 0.01f * (i / 4);
        baseline[i + 1] = 0.2f;
        baseline[i + 2] = 1.4f;
        otherBaseline[i] = 0.125f;
        otherBaseline[i + 1] = 0.25f;
        otherBaseline[i + 2] = 0.5f;
    }
    auto input = frame(source.data(), 4, 2, TG_PROFILE_LINEAR);
    auto output = frame(result.data(), 4, 2, TG_PROFILE_LINEAR);
    TGRenderDiagnostics diagnostics{};
    diagnostics.struct_size = sizeof(diagnostics);
    auto renderRequest = request(&diagnostics);
    TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), TG_PROFILE_SRGB, digest, "tg-color-1", 0, 1};
    renderRequest.source_sha256 = digest;
    renderRequest.decode_provenance = &provenance;
    renderRequest.input_stage = TG_WORKING_LINEAR;
    renderRequest.output_stage = TG_PRE_CLAMP_WORKING_LINEAR;
    renderRequest.purpose = TG_ANALYSIS;
    TGError error{};
    error.struct_size = sizeof(error);

    auto layer = localLayer(expose, 1, fullMask.data(), fullMask.size(), 1, 1);
    TGResolvedLocalLayersV1 local{sizeof(local), 0, 1, 1, &layer};
    std::array<TGResolvedAppearanceBaselineV1, 2> baselines{{
        {sizeof(TGResolvedAppearanceBaselineV1), digest, frame(baseline.data(), 4, 2, TG_PROFILE_LINEAR)},
        {sizeof(TGResolvedAppearanceBaselineV1), otherDigest, frame(otherBaseline.data(), 4, 2, TG_PROFILE_LINEAR)}
    }};
    std::array<TGResolvedAppearanceLockV1, 2> locks{{
        {sizeof(TGResolvedAppearanceLockV1), firstID, digest, -5, 3, 6, 5, rightMask.data(), rightMask.size(), 2, 1},
        {sizeof(TGResolvedAppearanceLockV1), secondID, digest, -2, 3, 4, 5, halfMask.data(), halfMask.size(), 1, 1}
    }};
    TGResolvedAppearanceLocksV1 binding{sizeof(binding), 0, 4, 1, locks.data(), 1, baselines.data()};
    auto render = [&](TGFrameView &destination) {
        return tg_render_with_appearance_locks_v1(
            engine, compiled, &input, &destination, &renderRequest, &local, &binding, &error);
    };

    expect(render(output) == TG_OK, error.detail);
    close(result[0], 0.4);
    close(result[1], 0.6);
    close(result[2], 0.8);
    close(result[4], 0.2525);
    close(result[5], 0.5);
    close(result[6], 0.95);
    close(result[10], 1.25);
    expect(result[12] == baseline[12] && result[13] == baseline[13] && result[14] == baseline[14],
           "C10 full lock should restore all signed working RGB channels exactly");
    expect(diagnostics.negative_channels == 3 && diagnostics.above_one_channels == 3 &&
           diagnostics.pixels_clipped == 3, "Final diagnostics must use the restored signed RGB");
    for (size_t i = 3; i < source.size(); i += 4) {
        expect(std::bit_cast<uint32_t>(result[i]) == std::bit_cast<uint32_t>(source[i]), "Lock changed source alpha");
    }
    expect(result[28] == 0 && result[29] == 0 && result[30] == 0, "Transparent RGB must stay zero");

    std::array<float, 4 * 2> tile{};
    auto tileOutput = frame(tile.data(), 2, 1, TG_PROFILE_LINEAR);
    renderRequest.region_x = 1;
    renderRequest.region_y = 1;
    renderRequest.region_width = 2;
    renderRequest.region_height = 1;
    expect(render(tileOutput) == TG_OK, error.detail);
    expect(std::equal(tile.begin(), tile.end(), result.begin() + 20), "Lock tile must use full-source coordinates");
    renderRequest.region_x = renderRequest.region_y = renderRequest.region_width = renderRequest.region_height = 0;

    renderRequest.output_stage = TG_WORKING_LINEAR;
    expect(render(output) == TG_OK, error.detail);
    expect(result[12] == 0 && result[13] == baseline[13] && result[14] == 1, "Clamp only after applying locks");
    binding.lock_count = 2;
    expect(render(output) == TG_OK, error.detail);
    constexpr double halfCoverage = 32768.0 / 65535.0;
    close(result[0], 0.4 * (1 - halfCoverage) - 0.2 * halfCoverage);
    close(result[5], 0.6 * (1 - halfCoverage) + 0.2 * halfCoverage);
    close(result[9], 0.3);
    auto unionResult = result;
    std::swap(locks[0], locks[1]);
    expect(render(output) == TG_OK && result == unionResult, "Same-baseline mask union must be a commutative maximum");

    binding.baseline_count = 2;
    locks[0].baseline_recipe_sha256 = otherDigest;
    result.fill(-123.0f);
    expect(render(output) == TG_E_LOCK_CONFLICT, "Distinct baselines must conflict at overlapping pixels");
    const std::string conflict = error.detail;
    expect(conflict.find(firstID) != std::string::npos && conflict.find(secondID) != std::string::npos &&
           conflict.find("[-5/3,6/5)") != std::string::npos && conflict.find("[-2/3,4/5)") != std::string::npos,
           "Conflict should identify both lock IDs and exact source ranges");
    expect(std::all_of(result.begin(), result.end(), [](float sample) { return sample == -123.0f; }),
           "Conflict should be rejected before writing output");
    std::swap(locks[0], locks[1]);
    expect(render(output) == TG_E_LOCK_CONFLICT && error.detail == conflict, "Conflict must not depend on lock order");
    // A tile of just the unprotected left column cannot hide a conflict elsewhere on the source sample.
    renderRequest.region_width = 1;
    renderRequest.region_height = 1;
    auto firstColumn = frame(tile.data(), 1, 1, TG_PROFILE_LINEAR);
    expect(render(firstColumn) == TG_E_LOCK_CONFLICT && error.detail == conflict, "Tile missed source-frame conflict");
    renderRequest.region_width = renderRequest.region_height = 0;

    const std::array<uint8_t, 8> firstColumnMask{255, 255, 0, 0, 0, 0, 0, 0};
    const std::array<uint8_t, 8> lastColumnMask{0, 0, 0, 0, 0, 0, 255, 255};
    locks[0].mask_uint16le = lastColumnMask.data();
    locks[0].mask_byte_length = lastColumnMask.size();
    locks[0].mask_width = 4;
    locks[1].mask_uint16le = firstColumnMask.data();
    locks[1].mask_byte_length = firstColumnMask.size();
    locks[1].mask_width = 4;
    expect(render(output) == TG_OK, error.detail);
    expect(std::equal(result.begin(), result.begin() + 3, otherBaseline.begin()), "Disjoint left lock failed");
    close(result[4], 0.4);
    expect(result[12] == 0 && result[13] == baseline[13] && result[14] == 1, "Disjoint right lock failed");

    // Different nonzero texels can still share a source pixel after interpolation.
    const std::array<uint8_t, 4> oppositeTexel{255, 255, 0, 0};
    locks[0].mask_uint16le = rightMask.data();
    locks[0].mask_byte_length = rightMask.size();
    locks[0].mask_width = 2;
    locks[1].mask_uint16le = oppositeTexel.data();
    locks[1].mask_byte_length = oppositeTexel.size();
    locks[1].mask_width = 2;
    result.fill(-123.0f);
    expect(render(output) == TG_E_LOCK_CONFLICT, "Bilinear support of adjacent lock texels must overlap");
    expect(std::all_of(result.begin(), result.end(), [](float sample) { return sample == -123.0f; }),
           "Bilinear lock conflict wrote output");

    // A single UNORM16 count fades to zero at x=0.75. The other mask starts at x=0.7421875.
    // At source column 95 the first coverage is 0.0078125 / 65535, below the conflict threshold.
    const std::array<uint8_t, 4> tinyMask{1, 0, 0, 0};
    std::array<uint8_t, 128> narrowMask{};
    narrowMask[96] = narrowMask[97] = 255;
    std::array<float, 128 * 4> wideSource{}, wideBaseline{}, wideOther{};
    for (size_t i = 0; i < wideSource.size(); i += 4) {
        wideSource[i] = wideSource[i + 1] = wideSource[i + 2] = 0.25f;
        wideSource[i + 3] = 0.5f;
        wideOther[i] = wideOther[i + 1] = wideOther[i + 2] = 0.25f;
    }
    input = frame(wideSource.data(), 128, 1, TG_PROFILE_LINEAR);
    baselines[0].working_linear = frame(wideBaseline.data(), 128, 1, TG_PROFILE_LINEAR);
    baselines[1].working_linear = frame(wideOther.data(), 128, 1, TG_PROFILE_LINEAR);
    locks[0].mask_uint16le = tinyMask.data();
    locks[0].mask_byte_length = tinyMask.size();
    locks[0].mask_width = 2;
    locks[1].mask_uint16le = narrowMask.data();
    locks[1].mask_byte_length = narrowMask.size();
    locks[1].mask_width = 64;
    renderRequest.region_x = 95;
    renderRequest.region_width = renderRequest.region_height = 1;
    expect(render(firstColumn) == TG_OK, error.detail);
    close(tile[0], 0.4375);
    expect(tile[3] == 0.5f, "Tolerated overlap changed source alpha");

    const std::array<uint8_t, 2> lowWeight{32, 0};
    std::array<float, 4> extremeSource{1e6f, 1e6f, -1e6f, 1};
    std::array<float, 4> extremeBaseline{1e6f, 999999.9375f, -1e6f, 1};
    input = frame(extremeSource.data(), 1, 1, TG_PROFILE_LINEAR);
    baselines[0].working_linear = frame(extremeBaseline.data(), 1, 1, TG_PROFILE_LINEAR);
    binding.lock_count = binding.baseline_count = 1;
    local.layer_count = 0;
    locks[0].mask_uint16le = lowWeight.data();
    locks[0].mask_byte_length = lowWeight.size();
    locks[0].mask_width = 1;
    renderRequest.region_x = renderRequest.region_width = renderRequest.region_height = 0;
    renderRequest.output_stage = TG_PRE_CLAMP_WORKING_LINEAR;
    expect(render(firstColumn) == TG_OK, error.detail);
    expect(tile[0] == 1e6f && tile[1] <= 1e6f && tile[2] == -1e6f, "Lock blend exceeded the working domain");

    renderRequest.output_stage = TG_PRE_CLAMP_WORKING_LINEAR;
    renderRequest.purpose = TG_EXPORT;
    expect(render(firstColumn) == TG_E_SCHEMA, "Pre-clamp working output must remain an analysis stage");
    renderRequest.purpose = TG_ANALYSIS;
    expect(tg_render(engine, compiled, &input, &firstColumn, &renderRequest, &error) == TG_E_SCHEMA,
           "Legacy render path must retain its output-stage contract");
    tg_recipe_destroy(compiled);
}

void localMaskFixtures(TGEngine *engine) {
    auto *compiled = compile(engine, recipe());
    const auto expose = opsFromRecipe(recipe("1"));
    const auto flatten = opsFromRecipe(recipe("0", "srgb_display_v1", "[0.5,0.5,0.5,0.5,0.5]"));
    const std::array<uint8_t, 8> corners{0, 0, 255, 255, 255, 255, 0, 0};
    const std::array<uint8_t, 2> fullMask{255, 255};
    std::array<TGResolvedLocalLayerV1, 2> layers{
        localLayer(expose, 1, corners.data(), corners.size(), 2, 2),
        localLayer(flatten, 1, fullMask.data(), fullMask.size(), 1, 1)
    };
    TGResolvedLocalLayersV1 local{sizeof(TGResolvedLocalLayersV1), 0, 1, 1, layers.data()};
    std::array<float, 4 * 4 * 4> source{};
    for (size_t i = 0; i < source.size(); i += 4) {
        source[i] = source[i + 1] = source[i + 2] = 0.25f;
        source[i + 3] = i == 0 ? 0.25f : 0.75f;
    }
    auto input = frame(source.data(), 4, 4, TG_PROFILE_LINEAR);
    std::array<float, 4 * 4 * 4> result{};
    auto output = frame(result.data(), 4, 4, TG_PROFILE_LINEAR);
    auto renderRequest = request();
    TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), TG_PROFILE_SRGB, digest, "tg-color-1", 0, 1};
    renderRequest.source_sha256 = digest;
    renderRequest.decode_provenance = &provenance;
    renderRequest.input_stage = TG_WORKING_LINEAR;
    renderRequest.output_stage = TG_WORKING_LINEAR;
    TGError error{};
    error.struct_size = sizeof(error);
    auto render = [&](TGFrameView &destination) {
        return tg_render_with_local_layers_v1(engine, compiled, &input, &destination, &renderRequest, &local, &error);
    };

    expect(render(output) == TG_OK, error.detail);
    expect(std::equal(result.begin(), result.begin() + 4, source.begin()), "zero mask must preserve every channel");
    expect(result[12] == 0.5f, "full mask must use the exact exposure target");
    close(result[4], 0.3125);
    close(result[8], 0.4375);
    close(result[20], 0.34375);
    for (size_t i = 3; i < source.size(); i += 4) expect(result[i] == source[i], "masked alpha changed");

    std::array<float, 2 * 2 * 4> tile{};
    auto tileOutput = frame(tile.data(), 2, 2, TG_PROFILE_LINEAR);
    renderRequest.region_x = renderRequest.region_y = 1;
    renderRequest.region_width = renderRequest.region_height = 2;
    expect(render(tileOutput) == TG_OK, error.detail);
    expect(std::equal(tile.begin(), tile.begin() + 8, result.begin() + 20) &&
           std::equal(tile.begin() + 8, tile.end(), result.begin() + 36),
           "mask tile must use the same full-source pixel centers");
    renderRequest.region_x = renderRequest.region_y = renderRequest.region_width = renderRequest.region_height = 0;

    layers[0].opacity = 0.5;
    expect(render(output) == TG_OK, error.detail);
    close(result[12], 0.375);
    close(result[20], 0.296875);
    layers[0].opacity = 0;
    expect(render(output) == TG_OK && result == source, "zero opacity must preserve every channel");

    layers[0] = localLayer(expose, 1, fullMask.data(), fullMask.size(), 1, 1);
    local.layer_count = 2;
    expect(render(output) == TG_OK, error.detail);
    close(result[0], 0.21404114048223255);
    std::swap(layers[0], layers[1]);
    expect(render(output) == TG_OK, error.detail);
    close(result[0], 0.4280822809644651);

    auto completed = result;
    auto reject = [&](TGStatus status) {
        expect(render(output) == static_cast<int>(status), "invalid local layer input accepted");
        expect(result == completed, "invalid local inputs modified output");
    };
    local.source_ticks = 1;
    reject(TG_E_SCHEMA);
    local.source_ticks = 0;
    local.layer_count = 9;
    reject(TG_E_RESOURCE_LIMIT);
    local.layer_count = 2;
    layers[1].mask_byte_length = 1;
    reject(TG_E_SCHEMA);
    layers[1].mask_byte_length = 2;
    layers[1].mask_width = 513;
    reject(TG_E_RESOURCE_LIMIT);
    layers[1].mask_width = 1;
    layers[1].opacity = std::numeric_limits<double>::quiet_NaN();
    reject(TG_E_SCHEMA);
    layers[1].opacity = 1;
    layers[1].ops_json_length = 2;
    reject(TG_E_SCHEMA);

    tg_recipe_destroy(compiled);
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
    run(recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "1", "1", "1"),
        {0.25f, 0.25f, 0.25f, 1}, TG_PROFILE_LINEAR, {0.23955900292158028, 0.26124094511556234, 0.16939379546013733});
    run(recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "1", "0", "0", "[0.1,0,0]", "[0,0,0.1]"),
        {0.25f, 0.25f, 0.25f, 1}, TG_PROFILE_LINEAR, {0.2929375, 0.2366875, 0.2554375});
    auto reduced = recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "0.5");
    run(reduced, {0.18f, 0.18f, 0.18f, 1}, TG_PROFILE_LINEAR, {0.18, 0.18, 0.18});
    run(reduced, {0.045f, 0.045f, 0.045f, 1}, TG_PROFILE_LINEAR, {0.09, 0.09, 0.09});
    run(recipe("0", "srgb_display_v1", "[0.1,0.25,0.5,0.75,1]"),
        {0, 0, 0, 1}, TG_PROFILE_SRGB, {0.1, 0.1, 0.1});
}

void profileTransferFixtures(TGEngine *engine) {
    TGError error{};
    error.struct_size = sizeof(error);
    auto *srgb = compile(engine, recipe());
    auto rec709Wire = recipe();
    const std::string srgbInput = R"("input_profile_id":"srgb_display_v1")";
    rec709Wire.replace(rec709Wire.find(srgbInput), srgbInput.size(),
                       R"("input_profile_id":"rec709_bt1886_zero_black_v1")");
    auto *rec709 = compile(engine, rec709Wire);

    std::array<float, 4> rgba{0.04044f, 0.04046f, 0.5f, 0.625f};
    std::array<float, 4> rendered{};
    auto input = frame(rgba.data(), 1, 1, TG_PROFILE_SRGB);
    auto output = frame(rendered.data(), 1, 1, TG_PROFILE_LINEAR);
    auto renderRequest = request();
    renderRequest.output_stage = TG_WORKING_LINEAR;
    expect(tg_render(engine, srgb, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    // 05 transfer equations evaluated from the actual float32 inputs.
    close(rendered[0], 0.0031300310057014134, 5e-10);
    close(rendered[1], 0.0031315946847454176, 5e-10);
    close(rendered[2], 0.21404114048223255);
    expect(std::bit_cast<uint32_t>(rendered[3]) == std::bit_cast<uint32_t>(rgba[3]), "transfer changed alpha bits");

    input.profile = TG_PROFILE_REC709;
    expect(tg_render(engine, rec709, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    close(rendered[2], 0.18946457081379978);

    const auto previous = rendered;
    expect(tg_render(engine, srgb, &input, &output, &renderRequest, &error) == TG_E_COLOR_PROFILE_UNKNOWN,
           "mismatched input profile accepted");
    expect(rendered == previous, "mismatched profile modified output");

    rgba = {0.0031307f, 0.0031309f, 0.25f, 0.625f};
    input.profile = TG_PROFILE_LINEAR;
    output.profile = TG_PROFILE_SRGB;
    TGDecodeProvenance provenance{sizeof(TGDecodeProvenance), TG_PROFILE_SRGB, digest, "tg-color-1", 0, 1};
    renderRequest.input_stage = TG_WORKING_LINEAR;
    renderRequest.output_stage = TG_PROFILE_ENCODED;
    renderRequest.source_sha256 = digest;
    renderRequest.decode_provenance = &provenance;
    expect(tg_render(engine, srgb, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    close(rendered[0], 0.04044864365831018, 2e-9);
    close(rendered[1], 0.04045117746199647, 2e-9);
    close(rendered[2], 0.5370987304831942);
    tg_recipe_destroy(rec709);
    tg_recipe_destroy(srgb);

    for (const std::string rejected : {"unknown", "pq", "hlg", "log"}) {
        auto wire = recipe();
        wire.replace(wire.find(srgbInput), srgbInput.size(), "\"input_profile_id\":\"" + rejected + "\"");
        assertCompileRejection(engine, wire, TG_E_COLOR_PROFILE_UNKNOWN);
    }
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

    encoded[7] = 0.5f;
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    expect(rendered[4] == 1 && rendered[5] == 0 && rendered[6] == 1 && rendered[7] == encoded[7],
           "visible out-of-range RGB or alpha changed unexpectedly");
    expect(diagnostics.input_range_clipped == 2 && diagnostics.above_one_channels == 2 &&
           diagnostics.negative_channels == 0 && diagnostics.pixels_clipped == 1, "import and gamut clipping counts");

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
    const auto renderedBeforeFailure = rendered;
    for (float invalid : {std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity(),
                          -std::numeric_limits<float>::infinity()}) {
        input.rgba[0] = invalid;
        expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_UNSUPPORTED_MEDIA,
               "nonfinite RGB accepted");
        expect(rendered == renderedBeforeFailure, "nonfinite RGB modified output");
    }
    input.rgba[0] = 0.38857286f;
    for (float invalidAlpha : {-0.01f, 1.01f, std::numeric_limits<float>::quiet_NaN()}) {
        input.rgba[3] = invalidAlpha;
        expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_UNSUPPORTED_MEDIA,
               "invalid alpha accepted");
        expect(rendered == renderedBeforeFailure, "invalid alpha modified output");
    }
    input.rgba[3] = 1;
    input.straight_alpha = 0;
    expect(tg_render(engine, compiled, &input, &output, &renderRequest, &error) == TG_E_SCHEMA,
           "premultiplied frame admitted into the straight-alpha ABI");
    input.straight_alpha = 1;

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
    expect(std::string_view(error.detail) == "NUMERICAL_RANGE_EXCEEDED", "numerical range diagnostic changed");
    expect(rendered == renderedBeforeFailure, "numerical resource failure modified output");
    tg_recipe_destroy(compiled);

    assertCompileRejection(engine, recipe("0", "srgb_display_v1", "[0,0.5,0.4,0.75,1]"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("4.1"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "2.01"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "0.49"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "1", "1.01"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "1", "0", "-1.01"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1.01]"), TG_E_SCHEMA);
    assertCompileRejection(engine,
        recipe("0", "srgb_display_v1", "[0,0.25,0.5,0.75,1]", "null", "1", "1", "0", "0", "[0.101,0,0]"), TG_E_SCHEMA);
    assertCompileRejection(engine, recipe("0", "invented_profile"), TG_E_COLOR_PROFILE_UNKNOWN);
    auto duplicate = recipe();
    duplicate.insert(1, "\"schema_version\":\"1.0.0\",");
    assertCompileRejection(engine, duplicate, TG_E_SCHEMA);
    auto oldRecipe = recipe();
    oldRecipe.replace(oldRecipe.find("tg-color-1"), 10, "tg-color-0");
    assertCompileRejection(engine, oldRecipe, TG_E_VERSION);
    auto unresolved = recipe();
    const std::string emptyLocals = "\"local_layers\":[]";
    unresolved.replace(unresolved.find(emptyLocals), emptyLocals.size(), "\"local_layers\":[{}]");
    assertCompileRejection(engine, unresolved, TG_E_OUT_OF_SCOPE);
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
    // C14 includes all cube corners and exact grid vertices.
    std::vector<float> nodes;
    for (int blue = 0; blue < 17; ++blue) {
        for (int green = 0; green < 17; ++green) {
            for (int red = 0; red < 17; ++red) {
                nodes.insert(nodes.end(), {red / 16.0f, green / 16.0f, blue / 16.0f, 0.625f});
            }
        }
    }
    std::vector<float> sampled(nodes.size());
    auto nodesInput = frame(nodes.data(), nodes.size() / 4, 1, TG_PROFILE_SRGB);
    auto nodesOutput = frame(sampled.data(), nodes.size() / 4, 1, TG_PROFILE_SRGB);
    expect(tg_render(engine, identity, &nodesInput, &nodesOutput, &renderRequest, &error) == TG_OK, error.detail);
    double maxError = 0;
    for (size_t c = 0; c < nodes.size(); c += 4) {
        for (size_t channel = 0; channel < 3; ++channel) {
            const double absoluteError = std::abs(static_cast<double>(sampled[c + channel]) - nodes[c + channel]);
            if (!std::isfinite(absoluteError) || absoluteError > 2e-6) {
                std::fprintf(stderr, "C14 failed at grid vertex %zu, channel %zu\n", c / 4, channel);
                close(sampled[c + channel], nodes[c + channel]);
            }
            maxError = std::max(maxError, absoluteError);
        }
        expect(std::bit_cast<uint32_t>(sampled[c + 3]) == std::bit_cast<uint32_t>(nodes[c + 3]),
               "identity LUT changed alpha bits");
    }
    std::printf("C14 CPU max encoded error on %zu grid vertices: %.9g\n", nodes.size() / 4, maxError);
    expect(tg_render(engine, product, &input, &output, &renderRequest, &error) == TG_OK, error.detail);
    close(rendered[0], 0.02);
    close(rendered[1], 0.3);
    close(rendered[2], 0.1);
    tg_recipe_destroy(product);
    tg_recipe_destroy(identity);
}

void spatialRequestOrdering(TGEngine *engine) {
    constexpr size_t width = 18, height = 10, sampleCount = 4;
    using Pixels = std::array<float, width * height * 4>;
    using Mask = std::array<uint8_t, 4 * 3 * 2>;
    const std::array profiles{TGProfile(TG_PROFILE_SRGB), TGProfile(TG_PROFILE_REC709)};
    const auto localOps = opsFromRecipe(recipe("0.75"));
    std::array<TGCompiledRecipe *, 2> grades{
        compile(engine, recipe("0.5")), compile(engine, recipe("-0.5", "rec709_bt1886_zero_black_v1"))
    };
    std::array<std::array<Pixels, sampleCount>, 2> source{}, expected{};
    std::array<std::array<Mask, sampleCount>, 2> masks{};
    for (size_t stream = 0; stream < source.size(); ++stream) {
        for (size_t sample = 0; sample < sampleCount; ++sample) {
            auto &pixels = source[stream][sample];
            for (size_t i = 0; i < pixels.size(); i += 4) {
                pixels[i] = 0.125f + 0.25f * stream;
                pixels[i + 1] = float((i / 4 + 3 * sample) % 19) / 18;
                pixels[i + 2] = 0.125f * (sample + 1);
                pixels[i + 3] = i % 8 == 0 ? 0.25f : 1;
            }
            auto &mask = masks[stream][sample];
            const size_t texel = (sample + 2 * stream) + 4 * stream;
            mask[texel * 2] = mask[texel * 2 + 1] = 255;
        }
    }
    constexpr size_t tileX = 5, tileY = 3, tileWidth = 7, tileHeight = 4;
    auto render = [&](size_t stream, size_t sample, bool tile, Pixels &result) {
        auto input = frame(source[stream][sample].data(), width, height, TG_PROFILE_SRGB);
        auto output = frame(result.data(), tile ? tileWidth : width, tile ? tileHeight : height, profiles[stream]);
        auto config = request();
        config.source_ticks = static_cast<int64_t>(sample);
        config.source_timescale = 24;
        if (tile) {
            config.region_x = tileX;
            config.region_y = tileY;
            config.region_width = tileWidth;
            config.region_height = tileHeight;
        }
        const auto &mask = masks[stream][sample];
        const auto layer = localLayer(localOps, 0.75, mask.data(), mask.size(), 4, 3);
        const TGResolvedLocalLayersV1 packet{sizeof(packet), config.source_ticks, 24, 1, &layer};
        TGError error{};
        error.struct_size = sizeof(error);
        expect(tg_render_with_local_layers_v1(engine, grades[stream], &input, &output, &config, &packet, &error)
               == TG_OK, error.detail);
    };
    for (size_t stream = 0; stream < source.size(); ++stream) {
        for (size_t sample = 0; sample < sampleCount; ++sample) {
            render(stream, sample, false, expected[stream][sample]);
        }
    }
    expect(expected[0][0] != expected[0][1] && expected[0][0] != expected[1][0],
           "Spatial concurrency fixture must distinguish samples and render streams");
    auto check = [&](size_t stream, size_t sample, bool tile) {
        Pixels result{};
        render(stream, sample, tile, result);
        const auto &reference = expected[stream][sample];
        const size_t stride = 4 * (tile ? tileWidth : width);
        for (size_t y = 0; y < (tile ? tileHeight : height); ++y) {
            const size_t start = (tile ? (y + tileY) * width + tileX : y * width) * 4;
            expect(std::equal(result.begin() + y * stride, result.begin() + (y + 1) * stride,
                              reference.begin() + start, [](float a, float b) {
                                  return std::bit_cast<uint32_t>(a) == std::bit_cast<uint32_t>(b);
                              }), "Spatial output differs by request order, ROI, or concurrent stream");
        }
    };
    for (size_t sample : {3, 2, 1, 0, 2, 0, 3, 1}) check(0, sample, false);
    auto first = std::async(std::launch::async, [&] {
        for (size_t sample : {2, 0, 3, 1, 3, 1}) check(0, sample, true);
    });
    auto second = std::async(std::launch::async, [&] {
        for (size_t sample : {1, 3, 0, 2, 1, 0}) check(1, sample, true);
    });
    first.get();
    second.get();
    for (auto *grade : grades) tg_recipe_destroy(grade);
}

void metalParity(TGEngine *cpu) {
#ifdef __APPLE__
    TGError error{};
    error.struct_size = sizeof(error);
    auto *metal = tg_engine_create("metal", &error);
    expect(metal, error.detail);
    signedLocalFixtures(metal);
    appearanceLockFixtures(metal);
    localMaskFixtures(metal);
    spatialRequestOrdering(metal);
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
    auto compare = [&](const char *label) {
        double maximum = 0;
        for (size_t c = 0; c < result.size(); ++c) {
            close(result[c], reference[c], 2e-5);
            maximum = std::max(maximum, std::abs(double(result[c]) - reference[c]));
            if (c % 4 == 3) expect(result[c] == rgba[c], "Metal alpha mismatch");
        }
        std::printf("CPU/Metal max error on %zu samples (%s): %.9g\n", result.size(), label, maximum);
    };
    compare("global Ops and LUT");

    const auto localCurve = opsFromRecipe(recipe("-0.2", "srgb_display_v1", "[0.02,0.25,0.53,0.79,0.99]",
        "null", "0.85", "1.05", "0.15", "0.12", "[0.01,0.03,0]", "[0,0,-0.02]"));
    const auto localExposure = opsFromRecipe(recipe("0.35"));
    const std::array<uint8_t, 12> matte{0, 0, 255, 255, 211, 126, 127, 128, 0, 0, 127, 220};
    const std::array<uint8_t, 4> secondaryMatte{255, 255, 48, 168};
    const std::array<TGResolvedLocalLayerV1, 2> layers{
        localLayer(localCurve, 0.7, matte.data(), matte.size(), 3, 2),
        localLayer(localExposure, 0.6, secondaryMatte.data(), secondaryMatte.size(), 1, 2)
    };
    TGResolvedLocalLayersV1 local{sizeof(TGResolvedLocalLayersV1), 0, 1, layers.size(), layers.data()};
    expect(tg_render_with_local_layers_v1(cpu, cpuRecipe, &input, &cpuOutput, &renderRequest, &local, &error)
           == TG_OK, error.detail);
    expect(tg_render_with_local_layers_v1(metal, metalRecipe, &input, &metalOutput, &renderRequest, &local, &error)
           == TG_OK, error.detail);
    compare("global Ops, LUT and ordered local layers");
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
    profileTransferFixtures(engine);
    signedLocalFixtures(engine);
    appearanceLockFixtures(engine);
    localMaskFixtures(engine);
    spatialRequestOrdering(engine);
    frameValidation(engine);
    lutFixtures(engine);
    metalParity(engine);
    tg_engine_destroy(engine);
}
