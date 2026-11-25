#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include "core_internal.hpp"

#include <algorithm>
#include <cstring>

namespace {
struct Parameters {
    float exposure;
    float warmth;
    float tint;
    float contrast;
    float curve[5];
    float shadow[3];
    float highlight[3];
    float saturation;
    float strength;
    uint32_t lutSize;
    uint32_t inputProfile;
    uint32_t outputProfile;
    uint32_t count;
};

static_assert(sizeof(Parameters) == 21 * sizeof(float));

constexpr const char *shader = R"metal(
#include <metal_stdlib>
using namespace metal;

struct Parameters {
    float exposure;
    float warmth;
    float tint;
    float contrast;
    float curve[5];
    float shadow[3];
    float highlight[3];
    float saturation;
    float strength;
    uint lutSize;
    uint inputProfile;
    uint outputProfile;
    uint count;
};

constant float3 luminanceWeights = float3(0.2126f, 0.7152f, 0.0722f);

float srgbDecode(float value) {
    return value <= 0.04045f ? value / 12.92f : pow((value + 0.055f) / 1.055f, 2.4f);
}

float srgbEncode(float value) {
    return value <= 0.0031308f ? 12.92f * value : 1.055f * pow(value, 1.0f / 2.4f) - 0.055f;
}

float decodeProfile(float value, uint profile) {
    if (profile == 1) return srgbDecode(value);
    if (profile == 2) return pow(value, 2.4f);
    return value;
}

float encodeProfile(float value, uint profile) {
    if (profile == 1) return srgbEncode(value);
    if (profile == 2) return pow(value, 1.0f / 2.4f);
    return value;
}

uint countChannels(bool3 mask) {
    return uint(mask.x) + uint(mask.y) + uint(mask.z);
}

uint workingError(float3 rgb) {
    if (!all(isfinite(rgb))) return 0x400;
    if (any(abs(rgb) > 1e6f)) return 0x200;
    return 0;
}

float3 trilinear(float3 indexed, uint n, const device float *vertices) {
    uint3 i = min(uint3(floor(indexed)), uint3(n-2));
    float3 t = indexed - float3(i);
    float3 sum = 0;
    for (uint b = 0; b < 2; ++b) {
        for (uint g = 0; g < 2; ++g) {
            for (uint r = 0; r < 2; ++r) {
                uint index = (i.x+r + n*(i.y+g + n*(i.z+b)))*3;
                float weight = (r ? t.x : 1-t.x)*(g ? t.y : 1-t.y)*(b ? t.z : 1-t.z);
                sum += weight*float3(vertices[index], vertices[index+1], vertices[index+2]);
            }
        }
    }
    return sum;
}

kernel void renderStill(const device float4 *source [[buffer(0)]],
                        device float4 *result [[buffer(1)]],
                        device uint *flags [[buffer(2)]],
                        const device float *vertices [[buffer(3)]],
                        constant Parameters &p [[buffer(4)]], uint x [[thread_position_in_grid]]) {
    if (x >= p.count) return;
    float4 input = source[x];
    if (!all(isfinite(input)) || input.w < 0 || input.w > 1) {
        flags[x] = 0x100;
        return;
    }

    float3 c = input.xyz;
    uint bits = 0;
    if (p.inputProfile != 3) {
        float3 bounded = clamp(c, 0.0f, 1.0f);
        bits = countChannels(c != bounded);
        for (uint j = 0; j < 3; ++j) c[j] = decodeProfile(bounded[j], p.inputProfile);
    }
    if (input.w == 0) {
        result[x] = float4(0, 0, 0, input.w);
        flags[x] = bits;
        return;
    }
    if ((flags[x] = workingError(c))) return;

    if (p.exposure != 0) {
        c *= exp2(p.exposure);
        if ((flags[x] = workingError(c))) return;
    }
    if (p.warmth != 0 || p.tint != 0) {
        float3 g = exp2(float3(0.25f*p.warmth-0.125f*p.tint, 0.25f*p.tint,
                              -0.25f*p.warmth-0.125f*p.tint));
        c *= g / dot(luminanceWeights, g);
        if ((flags[x] = workingError(c))) return;
    }
    if (p.contrast != 1) {
        float y = dot(luminanceWeights, c);
        c *= pow(max(y, 1e-8f) / 0.18f, p.contrast-1);
        if ((flags[x] = workingError(c))) return;
    }

    if (p.curve[0] != 0 || p.curve[1] != 0.25f || p.curve[2] != 0.5f ||
        p.curve[3] != 0.75f || p.curve[4] != 1) {
        for (uint j = 0; j < 3; ++j) {
            float v = srgbEncode(c[j]) * 4;
            uint i = uint(clamp(floor(v), 0.0f, 3.0f));
            c[j] = srgbDecode(p.curve[i] + (p.curve[i+1]-p.curve[i])*(v-i));
        }
        if ((flags[x] = workingError(c))) return;
    }

    float3 shadow = float3(p.shadow[0], p.shadow[1], p.shadow[2]);
    float3 highlight = float3(p.highlight[0], p.highlight[1], p.highlight[2]);
    if (any(shadow != 0) || any(highlight != 0)) {
        shadow -= dot(luminanceWeights, shadow);
        highlight -= dot(luminanceWeights, highlight);
        float y = clamp(dot(luminanceWeights, c), 0.0f, 1.0f);
        float q = 1-y;
        c += (4*y*q*q)*shadow + (4*y*y*q)*highlight;
        if ((flags[x] = workingError(c))) return;
    }
    if (p.saturation != 1) {
        float y = dot(luminanceWeights, c);
        c = y + p.saturation*(c-y);
        if ((flags[x] = workingError(c))) return;
    }

    if (p.strength != 0) {
        float3 bounded = clamp(c, 0.0f, 1.0f);
        bits |= countChannels(c != bounded) << 2;
        for (uint j = 0; j < 3; ++j) bounded[j] = srgbEncode(bounded[j]) * (p.lutSize-1);
        float3 mapped = trilinear(bounded, p.lutSize, vertices);
        for (uint j = 0; j < 3; ++j) {
            c[j] = (1-p.strength)*c[j] + p.strength*srgbDecode(mapped[j]);
        }
        if ((flags[x] = workingError(c))) return;
    }
    bits |= countChannels(c < 0) << 4;
    bits |= countChannels(c > 1) << 6;
    c = clamp(c, 0.0f, 1.0f);
    for (uint j = 0; j < 3; ++j) c[j] = encodeProfile(c[j], p.outputProfile);
    result[x] = float4(c, input.w);
    flags[x] = bits;
}
)metal";

Parameters parameters(const TGCompiledRecipe &recipe, const TGPreparedFrame &frame) {
    Parameters p{};
    p.exposure = static_cast<float>(recipe.ops.exposure);
    p.warmth = static_cast<float>(recipe.ops.warmth);
    p.tint = static_cast<float>(recipe.ops.tint);
    p.contrast = static_cast<float>(recipe.ops.contrast);
    std::copy(recipe.ops.curve.begin(), recipe.ops.curve.end(), p.curve);
    std::copy(recipe.ops.shadow.begin(), recipe.ops.shadow.end(), p.shadow);
    std::copy(recipe.ops.highlight.begin(), recipe.ops.highlight.end(), p.highlight);
    p.saturation = static_cast<float>(recipe.ops.saturation);
    p.strength = static_cast<float>(recipe.lutStrength);
    p.lutSize = recipe.lutSize;
    p.inputProfile = frame.inputProfile;
    p.outputProfile = frame.outputProfile;
    return p;
}

void summarize(uint32_t bits, TGRenderDiagnostics &diagnostics) {
    if (bits & 0x100) throw TGCoreError(TG_E_UNSUPPORTED_MEDIA, "Nonfinite source sample or invalid alpha");
    if (bits & 0x200) throw TGCoreError(TG_E_RESOURCE_LIMIT, "NUMERICAL_RANGE_EXCEEDED");
    if (bits & 0x400) throw TGCoreError(TG_E_INTERNAL, "Unexpected nonfinite Metal working channel");
    diagnostics.input_range_clipped += bits & 3;
    diagnostics.lut_domain_clipped += (bits >> 2) & 3;
    diagnostics.negative_channels += (bits >> 4) & 3;
    diagnostics.above_one_channels += (bits >> 6) & 3;
    diagnostics.pixels_clipped += (bits & 0xf0) != 0;
}

const char *metalFailure(NSError *error, const char *fallback) {
    return error ? error.localizedDescription.UTF8String : fallback;
}

class MetalBackend final : public TGBackend {
    id<MTLDevice> device;
    id<MTLComputePipelineState> pipeline;
    id<MTLCommandQueue> queue;

public:
    MetalBackend() {
        @autoreleasepool {
            device = MTLCreateSystemDefaultDevice();
            if (!device) throw TGCoreError(TG_E_BACKEND_UNAVAILABLE, "No Metal device");
            MTLCompileOptions *options = [MTLCompileOptions new];
            if (@available(macOS 15.0, *)) {
                options.mathMode = MTLMathModeSafe;
            } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                options.fastMathEnabled = NO;
#pragma clang diagnostic pop
            }
            NSError *error = nil;
            id<MTLLibrary> library = [device newLibraryWithSource:[NSString stringWithUTF8String:shader]
                                                        options:options error:&error];
            if (!library) throw TGCoreError(TG_E_BACKEND_UNAVAILABLE, metalFailure(error, "Metal library compile failed"));
            id<MTLFunction> kernel = [library newFunctionWithName:@"renderStill"];
            if (!kernel) throw TGCoreError(TG_E_BACKEND_UNAVAILABLE, "Metal still kernel unavailable");
            pipeline = [device newComputePipelineStateWithFunction:kernel error:&error];
            if (!pipeline) throw TGCoreError(TG_E_BACKEND_UNAVAILABLE, metalFailure(error, "Metal pipeline unavailable"));
            queue = [device newCommandQueue];
            if (!queue) throw TGCoreError(TG_E_BACKEND_UNAVAILABLE, "Metal queue unavailable");
        }
    }

    void render(const TGCompiledRecipe &recipe, const TGFrameView &input,
                TGFrameView &output, const TGRenderRequest &request,
                const TGPreparedFrame &frame, TGRenderDiagnostics &diagnostics) override {
        @autoreleasepool {
            size_t rowBytes = frame.width * 4 * sizeof(float);
            size_t bufferBudget = std::min<size_t>(device.maxBufferLength, 16 * 1024 * 1024);
            size_t rowsPerBatch = std::min(frame.height, bufferBudget / rowBytes);
            if (rowsPerBatch == 0) throw TGCoreError(TG_E_RESOURCE_LIMIT, "Metal row exceeds buffer admission");
            size_t batchBytes = rowsPerBatch * rowBytes;
            id<MTLBuffer> source = [device newBufferWithLength:batchBytes options:MTLResourceStorageModeShared];
            id<MTLBuffer> result = [device newBufferWithLength:batchBytes options:MTLResourceStorageModeShared];
            id<MTLBuffer> flags = [device newBufferWithLength:rowsPerBatch * frame.width * sizeof(uint32_t)
                                                      options:MTLResourceStorageModeShared];
            constexpr float zero[3]{};
            auto *vertices = recipe.lut.empty() ? zero : recipe.lut.data();
            auto vertexBytes = recipe.lut.empty() ? sizeof(zero) : recipe.lut.size() * sizeof(float);
            id<MTLBuffer> lut = [device newBufferWithBytes:vertices length:vertexBytes options:MTLResourceStorageModeShared];
            if (!source || !result || !flags || !lut) {
                throw TGCoreError(TG_E_RESOURCE_LIMIT, "Cannot allocate Metal frame buffers");
            }
            auto p = parameters(recipe, frame);
            for (size_t y = 0; y < frame.height; y += rowsPerBatch) {
                @autoreleasepool {
                    tg_check_cancelled(request);
                    size_t rows = std::min(rowsPerBatch, frame.height - y);
                    for (size_t row = 0; row < rows; ++row) {
                        const auto *pixels = reinterpret_cast<const uint8_t *>(input.rgba) +
                            (y + row + frame.sourceY) * input.stride_bytes + 4 * sizeof(float) * frame.sourceX;
                        std::memcpy(static_cast<uint8_t *>(source.contents) + row * rowBytes, pixels, rowBytes);
                    }
                    p.count = static_cast<uint32_t>(rows * frame.width);
                    id<MTLCommandBuffer> command = [queue commandBuffer];
                    id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
                    if (!command || !encoder) throw TGCoreError(TG_E_INTERNAL, "Cannot encode Metal command");
                    [encoder setComputePipelineState:pipeline];
                    [encoder setBuffer:source offset:0 atIndex:0];
                    [encoder setBuffer:result offset:0 atIndex:1];
                    [encoder setBuffer:flags offset:0 atIndex:2];
                    [encoder setBuffer:lut offset:0 atIndex:3];
                    [encoder setBytes:&p length:sizeof(p) atIndex:4];
                    auto groupSize = std::min(pipeline.maxTotalThreadsPerThreadgroup, 4 * pipeline.threadExecutionWidth);
                    [encoder dispatchThreads:MTLSizeMake(p.count, 1, 1)
                        threadsPerThreadgroup:MTLSizeMake(groupSize, 1, 1)];
                    [encoder endEncoding];
                    [command commit];
                    [command waitUntilCompleted];
                    if (command.status != MTLCommandBufferStatusCompleted) {
                        throw TGCoreError(TG_E_INTERNAL, metalFailure(command.error, "Metal command failed"));
                    }
                    NSTimeInterval gpuStart = command.GPUStartTime;
                    NSTimeInterval gpuEnd = command.GPUEndTime;
                    if (gpuStart > 0 && gpuEnd > gpuStart) {
                        diagnostics.gpu_elapsed_nanoseconds += static_cast<uint64_t>((gpuEnd - gpuStart) * 1e9);
                    }
                    tg_check_cancelled(request);
                    auto *state = static_cast<const uint32_t *>(flags.contents);
                    for (size_t i = 0; i < p.count; ++i) summarize(state[i], diagnostics);
                    for (size_t row = 0; row < rows; ++row) {
                        auto *pixels = reinterpret_cast<uint8_t *>(output.rgba) + (y + row) * output.stride_bytes;
                        std::memcpy(pixels, static_cast<const uint8_t *>(result.contents) + row * rowBytes, rowBytes);
                    }
                }
            }
        }
    }
};
}

std::unique_ptr<TGBackend> tg_create_metal_backend() {
    return std::make_unique<MetalBackend>();
}
