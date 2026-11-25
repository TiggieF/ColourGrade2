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
        request.source_timescale = 1
        request.view_profile = viewProfile?.native ?? TGProfile(TG_PROFILE_DEFAULT)
        request.cancel = { _ in
            withUnsafeCurrentTask { task in task?.isCancelled == true ? 1 : 0 }
        }
        var nativeDiagnostics = TGRenderDiagnostics()
        nativeDiagnostics.struct_size = UInt32(MemoryLayout<TGRenderDiagnostics>.size)
        var error = Self.errorStorage()
        var output = [Float](repeating: 0, count: pixels.count)

        let status = pixels.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                var sourceView = Self.frame(
                    UnsafeMutablePointer(mutating: source.baseAddress!), width: width,
                    height: height, profile: recipe.inputProfileID.native
                )
                var destinationView = Self.frame(
                    destination.baseAddress!, width: width, height: height, profile: outputProfile
                )
                return withUnsafeMutablePointer(to: &nativeDiagnostics) { diagnostics in
                    request.diagnostics = diagnostics
                    return tg_render(engine, compiled, &sourceView, &destinationView, &request, &error)
                }
            }
        }
        if status == TG_E_CANCELLED { throw CancellationError() }
        guard status == TG_OK else { throw RenderError(error) }
        return RenderedFrame(rgba: output, diagnostics: RenderDiagnostics(nativeDiagnostics))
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
