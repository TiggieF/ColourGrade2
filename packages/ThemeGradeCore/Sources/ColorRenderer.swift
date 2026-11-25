import Foundation
import TGNativeCore
import ThemeGradeContracts

public enum RenderBackend: String, Sendable {
    case cpu
    case metal
}

public enum RenderPurpose: Sendable {
    case preview
    case analysis
    case export

    var native: TGPurpose {
        switch self {
        case .preview: TGPurpose(TG_PREVIEW)
        case .analysis: TGPurpose(TG_ANALYSIS)
        case .export: TGPurpose(TG_EXPORT)
        }
    }
}

public struct RenderError: LocalizedError, Sendable {
    public let code: UInt32
    public let detail: String
    public var errorDescription: String? { detail }

    init(code: UInt32, detail: String) {
        self.code = code
        self.detail = detail
    }

    init(_ error: TGError) {
        var detail = error.detail
        self.init(code: error.code, detail: withUnsafeBytes(of: &detail) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        })
    }
}

public struct RenderDiagnostics: Sendable, Equatable {
    public let inputRangeClipped: UInt64
    public let lutDomainClipped: UInt64
    public let negativeChannels: UInt64
    public let aboveOneChannels: UInt64
    public let pixelsClipped: UInt64
    public let pixelCount: UInt64
    public let gpuElapsedNanoseconds: UInt64

    public var clippedFraction: Double {
        pixelCount == 0 ? 0 : Double(pixelsClipped) / Double(pixelCount)
    }

    init(_ native: TGRenderDiagnostics) {
        inputRangeClipped = native.input_range_clipped
        lutDomainClipped = native.lut_domain_clipped
        negativeChannels = native.negative_channels
        aboveOneChannels = native.above_one_channels
        pixelsClipped = native.pixels_clipped
        pixelCount = native.pixel_count
        gpuElapsedNanoseconds = native.gpu_elapsed_nanoseconds
    }
}

public struct RenderedFrame: Sendable, Equatable {
    public let rgba: [Float]
    public let diagnostics: RenderDiagnostics
}

/// An active layer evaluated at a single source time, with its selected mask plane.
public struct ResolvedLocalColorLayer: Sendable {
    public let operations: OpsV1
    public let opacity: Double
    public let maskWidth: Int
    public let maskHeight: Int
    public let maskUInt16LE: Data

    public init(operations: OpsV1, opacity: Double, maskWidth: Int, maskHeight: Int,
                maskUInt16LE: Data) throws {
        try operations.validated()
        guard opacity.isFinite, (0...1).contains(opacity), maskWidth > 0, maskHeight > 0 else {
            throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Invalid local layer opacity or mask dimensions.")
        }
        let maximumDimension = Int(TG_MAX_MASK_DIMENSION_V1)
        guard maskWidth <= maximumDimension, maskHeight <= maximumDimension else {
            throw RenderError(code: UInt32(TG_E_RESOURCE_LIMIT), detail: "Mask dimensions exceed the baseline profile.")
        }
        guard maskUInt16LE.count == maskWidth * maskHeight * 2 else {
            throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Mask byte length does not match its dimensions.")
        }
        self.operations = operations
        self.opacity = opacity
        self.maskWidth = maskWidth
        self.maskHeight = maskHeight
        self.maskUInt16LE = maskUInt16LE
    }
}

// Native CPU calls have no shared mutable state. The Metal engine shares an immutable
// pipeline and a thread-safe command queue. Frame buffers and diagnostics are per call.
public final class ColorRenderer: @unchecked Sendable {
    private let engine: OpaquePointer
    public let backend: RenderBackend

    public init(backend: RenderBackend = .cpu) throws {
        self.backend = backend
        var error = Self.errorStorage()
        guard tg_abi_version() == 1 else {
            throw RenderError(code: UInt32(TG_E_VERSION), detail: "Unsupported renderer ABI version.")
        }
        guard let engine = backend.rawValue.withCString({ tg_engine_create($0, &error) }) else {
            throw RenderError(error)
        }
        self.engine = engine
    }

    deinit { tg_engine_destroy(engine) }

    public func render(
        _ pixels: [Float], width: Int, height: Int, recipe: RecipeV1, lut: CubeLUT? = nil,
        viewProfile: ColorProfile? = nil, finalWorkingLinear: Bool = false, purpose: RenderPurpose? = nil
    ) throws -> RenderedFrame {
        try renderFrame(pixels, width: width, height: height, recipe: recipe, lut: lut,
                        viewProfile: viewProfile, finalWorkingLinear: finalWorkingLinear, purpose: purpose, local: nil)
    }

    /// Renders a full oriented frame using a static global recipe and ordered active layers.
    /// The caller verifies source, orientation, artifact and review bindings and resolves
    /// the recipe controls and layer ranges at the supplied source time.
    public func render(
        _ pixels: [Float], width: Int, height: Int, recipe: RecipeV1,
        sourceTime: RationalTime, localLayers: [ResolvedLocalColorLayer], lut: CubeLUT? = nil,
        viewProfile: ColorProfile? = nil, finalWorkingLinear: Bool = false, purpose: RenderPurpose? = nil
    ) throws -> RenderedFrame {
        guard localLayers.count <= Int(TG_MAX_LOCAL_LAYERS_V1) else {
            throw RenderError(code: UInt32(TG_E_RESOURCE_LIMIT), detail: "At most eight local layers are supported.")
        }
        var nativeRecipe = recipe
        if !recipe.localLayers.isEmpty {
            try recipe.validated()
            let active = recipe.activeLocalLayers(at: sourceTime)
            guard active.count == localLayers.count,
                  zip(active, localLayers).allSatisfy({ layer, packet in
                      layer.opacity == packet.opacity && layer.operations(at: sourceTime) == packet.operations
                  }) else {
                throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Resolved local layers differ from the saved recipe.")
            }
            nativeRecipe.localLayers = []
        }
        return try renderFrame(pixels, width: width, height: height, recipe: nativeRecipe, lut: lut,
                               viewProfile: viewProfile, finalWorkingLinear: finalWorkingLinear, purpose: purpose,
                               local: (sourceTime, localLayers))
    }

    private func renderFrame(
        _ pixels: [Float], width: Int, height: Int, recipe: RecipeV1, lut: CubeLUT?,
        viewProfile: ColorProfile?, finalWorkingLinear: Bool, purpose: RenderPurpose?,
        local: (time: RationalTime, layers: [ResolvedLocalColorLayer])?
    ) throws -> RenderedFrame {
        guard (1...32_768).contains(width), (1...32_768).contains(height),
              width <= 100_000_000 / height,
              width * height * 4 == pixels.count else {
            throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Invalid RGBA frame dimensions.")
        }

        let compiled = try compile(recipe, lut: lut)
        defer { tg_recipe_destroy(compiled) }

        let outputProfile = finalWorkingLinear ? TGProfile(TG_PROFILE_LINEAR) :
            (viewProfile ?? recipe.outputProfileID).native
        var request = TGRenderRequest()
        request.struct_size = UInt32(MemoryLayout<TGRenderRequest>.size)
        request.purpose = (purpose ?? (viewProfile == nil ? .export : .preview)).native
        request.input_stage = TGStage(TG_PROFILE_ENCODED)
        request.output_stage = TGStage(finalWorkingLinear ? TG_WORKING_LINEAR : TG_PROFILE_ENCODED)
        request.source_ticks = local?.time.ticks ?? 0
        request.source_timescale = local?.time.timescale ?? 1
        request.view_profile = viewProfile?.native ?? TGProfile(TG_PROFILE_DEFAULT)
        request.cancel = { _ in
            withUnsafeCurrentTask { task in task?.isCancelled == true ? 1 : 0 }
        }
        var nativeDiagnostics = TGRenderDiagnostics()
        nativeDiagnostics.struct_size = UInt32(MemoryLayout<TGRenderDiagnostics>.size)
        var error = Self.errorStorage()
        var output = [Float](repeating: 0, count: pixels.count)

        let status = try pixels.withUnsafeBufferPointer { source in
            try output.withUnsafeMutableBufferPointer { destination in
                var sourceView = Self.frame(
                    UnsafeMutablePointer(mutating: source.baseAddress!), width: width,
                    height: height, profile: recipe.inputProfileID.native
                )
                var destinationView = Self.frame(
                    destination.baseAddress!, width: width, height: height, profile: outputProfile
                )
                return try withUnsafeMutablePointer(to: &nativeDiagnostics) { diagnostics in
                    request.diagnostics = diagnostics
                    if let local {
                        return try Self.withNativeLocalLayers(local.layers) { layers in
                            var binding = TGResolvedLocalLayersV1(
                                struct_size: UInt32(MemoryLayout<TGResolvedLocalLayersV1>.size),
                                source_ticks: local.time.ticks, source_timescale: local.time.timescale,
                                layer_count: layers.count, layers: layers.baseAddress
                            )
                            return tg_render_with_local_layers_v1(engine, compiled, &sourceView, &destinationView,
                                                                  &request, &binding, &error)
                        }
                    }
                    return tg_render(engine, compiled, &sourceView, &destinationView, &request, &error)
                }
            }
        }
        if status == TG_E_CANCELLED { throw CancellationError() }
        guard status == TG_OK else { throw RenderError(error) }
        return RenderedFrame(rgba: output, diagnostics: RenderDiagnostics(nativeDiagnostics))
    }

    private static func withNativeLocalLayers<Result>(
        _ layers: [ResolvedLocalColorLayer], render: (UnsafeBufferPointer<TGResolvedLocalLayerV1>) -> Result
    ) throws -> Result {
        let encoded = try layers.map { try CanonicalJSON.encode($0.operations) }
        var nativeLayers: [TGResolvedLocalLayerV1] = []
        nativeLayers.reserveCapacity(layers.count)

        // Keep the OpsV1 and matte bytes of every layer borrowed until the synchronous render returns.
        func borrow(_ index: Int) -> Result {
            guard index < layers.count else { return nativeLayers.withUnsafeBufferPointer(render) }
            let layer = layers[index]
            return encoded[index].withUnsafeBytes { ops in
                layer.maskUInt16LE.withUnsafeBytes { mask in
                    nativeLayers.append(TGResolvedLocalLayerV1(
                        struct_size: UInt32(MemoryLayout<TGResolvedLocalLayerV1>.size),
                        ops_json: ops.bindMemory(to: UInt8.self).baseAddress, ops_json_length: ops.count,
                        opacity: layer.opacity, mask_uint16le: mask.bindMemory(to: UInt8.self).baseAddress,
                        mask_byte_length: mask.count,
                        mask_width: UInt32(layer.maskWidth), mask_height: UInt32(layer.maskHeight)
                    ))
                    defer { nativeLayers.removeLast() }
                    return borrow(index + 1)
                }
            }
        }
        return borrow(0)
    }

    private func compile(_ recipe: RecipeV1, lut: CubeLUT?) throws -> OpaquePointer {
        var error = Self.errorStorage()
        var compiled: OpaquePointer?
        let bytes = try CanonicalJSON.encode(recipe)
        let status = bytes.withUnsafeBytes { raw in
            let input = raw.bindMemory(to: UInt8.self)
            return tg_recipe_compile(engine, input.baseAddress, input.count, &compiled, &error)
        }
        guard status == TG_OK, let compiled else { throw RenderError(error) }
        guard let reference = recipe.globalLUT else { return compiled }
        defer { tg_recipe_destroy(compiled) }

        guard let lut, reference.sha256 == lut.digest, reference.size == lut.size else {
            throw RenderError(code: UInt32(TG_E_ARTIFACT_MISSING), detail: "The pinned LUT artifact is unavailable.")
        }
        var bound: OpaquePointer?
        let boundStatus = lut.digest.withCString { digest in
            lut.vertices.withUnsafeBufferPointer { vertices in
                tg_recipe_bind_lut(compiled, digest, vertices.baseAddress, vertices.count, &bound, &error)
            }
        }
        guard boundStatus == TG_OK, let bound else { throw RenderError(error) }
        return bound
    }

    private static func frame(_ pointer: UnsafeMutablePointer<Float>, width: Int, height: Int,
                              profile: TGProfile) -> TGFrameView {
        TGFrameView(
            struct_size: UInt32(MemoryLayout<TGFrameView>.size),
            rgba: pointer, width: width, height: height,
            stride_bytes: width * 4 * MemoryLayout<Float>.stride,
            capacity_bytes: width * height * 4 * MemoryLayout<Float>.stride,
            profile: profile, top_left_normalized: 1, straight_alpha: 1
        )
    }

    private static func errorStorage() -> TGError {
        var storage = TGError()
        storage.struct_size = UInt32(MemoryLayout<TGError>.size)
        return storage
    }
}

private extension ColorProfile {
    var native: TGProfile {
        switch self {
        case .sRGB: TGProfile(TG_PROFILE_SRGB)
        case .rec709: TGProfile(TG_PROFILE_REC709)
        }
    }
}
