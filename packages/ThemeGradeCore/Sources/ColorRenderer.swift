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
    public var isAppearanceLockConflict: Bool { code == TG_E_LOCK_CONFLICT }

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

    /// The same frame with other pixels, such as effects added after the colours (N33).
    public func replacing(rgba: [Float]) -> RenderedFrame { RenderedFrame(rgba: rgba, diagnostics: diagnostics) }
}

/// An active layer evaluated at a single source time, with its selected mask plane.
public struct ResolvedLocalColorLayer: Sendable {
    public let placement: LocalLayerV1.Placement
    public let operations: OpsV1
    public let opacity: Double
    public let maskWidth: Int
    public let maskHeight: Int
    public let maskUInt16LE: Data

    public init(operations: OpsV1, opacity: Double, maskWidth: Int, maskHeight: Int,
                maskUInt16LE: Data, placement: LocalLayerV1.Placement = .afterGrade) throws {
        try placement.validate(operations)
        self.placement = placement
        try operations.validated()
        guard opacity.isFinite, (0...1).contains(opacity), maskWidth > 0, maskHeight > 0 else {
            throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Invalid local layer opacity or mask dimensions.")
        }
        try validateResolvedMask(width: maskWidth, height: maskHeight, bytes: maskUInt16LE)
        self.operations = operations
        self.opacity = opacity
        self.maskWidth = maskWidth
        self.maskHeight = maskHeight
        self.maskUInt16LE = maskUInt16LE
    }
}

/// One active lock at the selected source time, with a verified mask plane and
/// its full oriented, straight-alpha, pre-clamp working-linear baseline.
public struct ResolvedAppearanceLock: Sendable {
    public let lockID: UUID
    public let baselineRecipeDigest: String
    public let sourceRange: RationalRange
    public let maskWidth: Int
    public let maskHeight: Int
    public let maskUInt16LE: Data
    public let baselineRGBA: [Float]

    public init(lockID: UUID, baselineRecipeDigest: String, sourceRange: RationalRange,
                maskWidth: Int, maskHeight: Int, maskUInt16LE: Data, baselineRGBA: [Float]) throws {
        guard UUIDv7.isValid(lockID), ContentDigest.isValid(baselineRecipeDigest) else {
            throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Invalid appearance lock ID or baseline digest.")
        }
        try validateResolvedMask(width: maskWidth, height: maskHeight, bytes: maskUInt16LE)
        self.lockID = lockID
        self.baselineRecipeDigest = baselineRecipeDigest
        self.sourceRange = sourceRange
        self.maskWidth = maskWidth
        self.maskHeight = maskHeight
        self.maskUInt16LE = maskUInt16LE
        self.baselineRGBA = baselineRGBA
    }
}

private func validateResolvedMask(width: Int, height: Int, bytes: Data) throws {
    guard width > 0, height > 0 else {
        throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Invalid mask dimensions.")
    }
    let maximumDimension = Int(TG_MAX_MASK_DIMENSION_V1)
    guard width <= maximumDimension, height <= maximumDimension else {
        throw RenderError(code: UInt32(TG_E_RESOURCE_LIMIT), detail: "Mask dimensions exceed the baseline profile.")
    }
    guard bytes.count == width * height * 2 else {
        throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Mask byte length does not match its dimensions.")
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
        let nativeRecipe = try Self.recipeResolvingLocalLayers(recipe, at: sourceTime, as: localLayers)
        return try renderFrame(pixels, width: width, height: height, recipe: nativeRecipe, lut: lut,
                               viewProfile: viewProfile, finalWorkingLinear: finalWorkingLinear, purpose: purpose,
                               local: (sourceTime, localLayers))
    }

    /// Renders active local layers followed by the selected appearance-lock masks.
    /// The caller validates the dependency DAG and pins the baseline to this
    /// source sample and orientation. Pre-clamp output is for baseline analysis.
    public func render(
        _ pixels: [Float], width: Int, height: Int, recipe: RecipeV1,
        sourceTime: RationalTime, localLayers: [ResolvedLocalColorLayer],
        appearanceLocks: [ResolvedAppearanceLock], lut: CubeLUT? = nil,
        viewProfile: ColorProfile? = nil, finalWorkingLinear: Bool = false,
        preClampWorkingLinear: Bool = false, purpose: RenderPurpose? = nil
    ) throws -> RenderedFrame {
        guard appearanceLocks.count <= Int(TG_MAX_APPEARANCE_LOCKS_V1) else {
            throw RenderError(code: UInt32(TG_E_RESOURCE_LIMIT), detail: "At most four appearance locks are supported.")
        }
        if preClampWorkingLinear && (finalWorkingLinear || viewProfile != nil) {
            throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Baseline analysis requires its own working-linear output stage.")
        }
        var staticRecipe = recipe
        if !recipe.appearanceLocks.isEmpty {
            try recipe.validated()
            let active = recipe.appearanceLocks.filter {
                $0.sourceRange.start <= sourceTime && sourceTime < $0.sourceRange.end
            }
            guard active.count == appearanceLocks.count,
                  active.allSatisfy({ saved in
                      appearanceLocks.contains {
                          $0.lockID == saved.id && $0.baselineRecipeDigest == saved.baselineRecipeDigest &&
                          $0.sourceRange == saved.sourceRange
                      }
                  }) else {
                throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Resolved appearance locks differ from the saved recipe.")
            }
            staticRecipe.appearanceLocks = []
        }
        let nativeRecipe = try Self.recipeResolvingLocalLayers(staticRecipe, at: sourceTime, as: localLayers)
        return try renderFrame(pixels, width: width, height: height, recipe: nativeRecipe, lut: lut,
                               viewProfile: viewProfile, finalWorkingLinear: finalWorkingLinear, purpose: purpose,
                               local: (sourceTime, localLayers), appearanceLocks: appearanceLocks,
                               preClampWorkingLinear: preClampWorkingLinear)
    }

    private static func recipeResolvingLocalLayers(
        _ recipe: RecipeV1, at sourceTime: RationalTime, as localLayers: [ResolvedLocalColorLayer]
    ) throws -> RecipeV1 {
        guard localLayers.count <= Int(TG_MAX_LOCAL_LAYERS_V1) else {
            throw RenderError(code: UInt32(TG_E_RESOURCE_LIMIT), detail: "At most eight local layers are supported.")
        }
        var nativeRecipe = recipe
        if !recipe.localLayers.isEmpty {
            try recipe.validated()
            let active = recipe.activeLocalLayers(at: sourceTime)
            guard active.count == localLayers.count,
                  zip(active, localLayers).allSatisfy({ layer, packet in
                      layer.placement == packet.placement && layer.opacity == packet.opacity &&
                          layer.operations(at: sourceTime) == packet.operations
                  }) else {
                throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Resolved local layers differ from the saved recipe.")
            }
            nativeRecipe.localLayers = []
        }
        return nativeRecipe
    }

    private func renderFrame(
        _ pixels: [Float], width: Int, height: Int, recipe: RecipeV1, lut: CubeLUT?,
        viewProfile: ColorProfile?, finalWorkingLinear: Bool, purpose: RenderPurpose?,
        local: (time: RationalTime, layers: [ResolvedLocalColorLayer])?,
        appearanceLocks: [ResolvedAppearanceLock]? = nil, preClampWorkingLinear: Bool = false
    ) throws -> RenderedFrame {
        guard (1...32_768).contains(width), (1...32_768).contains(height),
              width <= 100_000_000 / height,
              width * height * 4 == pixels.count else {
            throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Invalid RGBA frame dimensions.")
        }

        let compiled = try compile(recipe, lut: lut)
        defer { tg_recipe_destroy(compiled) }

        let outputProfile = finalWorkingLinear || preClampWorkingLinear ? TGProfile(TG_PROFILE_LINEAR) :
            (viewProfile ?? recipe.outputProfileID).native
        var request = TGRenderRequest()
        request.struct_size = UInt32(MemoryLayout<TGRenderRequest>.size)
        let displayPurpose: RenderPurpose = viewProfile == nil ? .export : .preview
        request.purpose = (purpose ?? (preClampWorkingLinear ? .analysis : displayPurpose)).native
        request.input_stage = TGStage(TG_PROFILE_ENCODED)
        if preClampWorkingLinear {
            request.output_stage = TGStage(TG_PRE_CLAMP_WORKING_LINEAR)
        } else {
            request.output_stage = TGStage(finalWorkingLinear ? TG_WORKING_LINEAR : TG_PROFILE_ENCODED)
        }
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
                        // Validate in saved order, then preserve relative order within each render stage.
                        let lighting = local.layers.filter { $0.placement == .beforeGrade }
                        let ordered = lighting.isEmpty ? local.layers : lighting + local.layers.filter { $0.placement == .afterGrade }
                        return try Self.withNativeLocalLayers(ordered) { layers in
                            var binding = TGResolvedLocalLayersV1(
                                struct_size: UInt32(MemoryLayout<TGResolvedLocalLayersV1>.size),
                                source_ticks: local.time.ticks, source_timescale: local.time.timescale,
                                layer_count: layers.count, layers: layers.baseAddress
                            )
                            if let appearanceLocks {
                                return try Self.withNativeAppearanceLocks(
                                    appearanceLocks, sourceTime: local.time, width: width, height: height
                                ) { appearance in
                                    if !lighting.isEmpty {
                                        return tg_render_with_lighting_v1(engine, compiled, &sourceView, &destinationView,
                                            &request, &binding, UInt32(lighting.count), &appearance, &error)
                                    }
                                    return tg_render_with_appearance_locks_v1(
                                        engine, compiled, &sourceView, &destinationView,
                                        &request, &binding, &appearance, &error
                                    )
                                }
                            }
                            if !lighting.isEmpty {
                                return tg_render_with_lighting_v1(engine, compiled, &sourceView, &destinationView,
                                    &request, &binding, UInt32(lighting.count), nil, &error)
                            }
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
        _ layers: [ResolvedLocalColorLayer], render: (UnsafeBufferPointer<TGResolvedLocalLayerV1>) throws -> Result
    ) throws -> Result {
        let encoded = try layers.map { try CanonicalJSON.encode($0.operations) }
        var nativeLayers: [TGResolvedLocalLayerV1] = []
        nativeLayers.reserveCapacity(layers.count)

        // Keep the OpsV1 and matte bytes of every layer borrowed until the synchronous render returns.
        func borrow(_ index: Int) throws -> Result {
            guard index < layers.count else { return try nativeLayers.withUnsafeBufferPointer(render) }
            let layer = layers[index]
            return try encoded[index].withUnsafeBytes { ops in
                try layer.maskUInt16LE.withUnsafeBytes { mask in
                    nativeLayers.append(TGResolvedLocalLayerV1(
                        struct_size: UInt32(MemoryLayout<TGResolvedLocalLayerV1>.size),
                        ops_json: ops.bindMemory(to: UInt8.self).baseAddress, ops_json_length: ops.count,
                        opacity: layer.opacity, mask_uint16le: mask.bindMemory(to: UInt8.self).baseAddress,
                        mask_byte_length: mask.count,
                        mask_width: UInt32(layer.maskWidth), mask_height: UInt32(layer.maskHeight)
                    ))
                    defer { nativeLayers.removeLast() }
                    return try borrow(index + 1)
                }
            }
        }
        return try borrow(0)
    }

    private static func withNativeAppearanceLocks<Result>(
        _ locks: [ResolvedAppearanceLock], sourceTime: RationalTime, width: Int, height: Int,
        render: (inout TGResolvedAppearanceLocksV1) -> Result
    ) throws -> Result {
        var baselines: [(digest: String, rgba: [Float])] = []
        for lock in locks {
            guard lock.baselineRGBA.count == width * height * 4 else {
                throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "Appearance baseline RGBA dimensions differ from the source.")
            }
            if let baseline = baselines.first(where: { $0.digest == lock.baselineRecipeDigest }) {
                guard baseline.rgba == lock.baselineRGBA else {
                    throw RenderError(code: UInt32(TG_E_SCHEMA), detail: "One appearance baseline digest has different pixel buffers.")
                }
            } else {
                baselines.append((lock.baselineRecipeDigest, lock.baselineRGBA))
            }
        }
        var nativeBaselines: [TGResolvedAppearanceBaselineV1] = []
        var nativeLocks: [TGResolvedAppearanceLockV1] = []
        nativeBaselines.reserveCapacity(baselines.count)
        nativeLocks.reserveCapacity(locks.count)

        // Borrow the Swift buffers and C strings for the synchronous native call.
        func borrowLocks(_ index: Int) -> Result {
            guard index < locks.count else {
                return nativeBaselines.withUnsafeBufferPointer { baselineBuffer in
                    nativeLocks.withUnsafeBufferPointer { lockBuffer in
                        var appearance = TGResolvedAppearanceLocksV1(
                            struct_size: UInt32(MemoryLayout<TGResolvedAppearanceLocksV1>.size),
                            source_ticks: sourceTime.ticks, source_timescale: sourceTime.timescale,
                            lock_count: lockBuffer.count, locks: lockBuffer.baseAddress,
                            baseline_count: baselineBuffer.count, baselines: baselineBuffer.baseAddress
                        )
                        return render(&appearance)
                    }
                }
            }
            let lock = locks[index]
            return lock.lockID.uuidString.lowercased().withCString { id in
                lock.baselineRecipeDigest.withCString { digest in
                    lock.maskUInt16LE.withUnsafeBytes { mask in
                        nativeLocks.append(TGResolvedAppearanceLockV1(
                            struct_size: UInt32(MemoryLayout<TGResolvedAppearanceLockV1>.size),
                            lock_id: id, baseline_recipe_sha256: digest,
                            start_ticks: lock.sourceRange.start.ticks, start_timescale: lock.sourceRange.start.timescale,
                            end_ticks: lock.sourceRange.end.ticks, end_timescale: lock.sourceRange.end.timescale,
                            mask_uint16le: mask.bindMemory(to: UInt8.self).baseAddress, mask_byte_length: mask.count,
                            mask_width: UInt32(lock.maskWidth), mask_height: UInt32(lock.maskHeight)
                        ))
                        defer { nativeLocks.removeLast() }
                        return borrowLocks(index + 1)
                    }
                }
            }
        }

        func borrowBaselines(_ index: Int) -> Result {
            guard index < baselines.count else { return borrowLocks(0) }
            let baseline = baselines[index]
            return baseline.digest.withCString { digest in
                baseline.rgba.withUnsafeBufferPointer { pixels in
                    nativeBaselines.append(TGResolvedAppearanceBaselineV1(
                        struct_size: UInt32(MemoryLayout<TGResolvedAppearanceBaselineV1>.size),
                        recipe_sha256: digest, working_linear: frame(
                            UnsafeMutablePointer(mutating: pixels.baseAddress!), width: width,
                            height: height, profile: TGProfile(TG_PROFILE_LINEAR)
                        )
                    ))
                    defer { nativeBaselines.removeLast() }
                    return borrowBaselines(index + 1)
                }
            }
        }
        return borrowBaselines(0)
    }

    private func compile(_ recipe: RecipeV1, lut: CubeLUT?) throws -> OpaquePointer {
        var error = Self.errorStorage()
        var compiled: OpaquePointer?
        // The colour engine works on single pixels. PhotoDetail and noise reduction have already changed the photo it is
        // given; effects and the crop come after it (N33).
        var colour = recipe
        colour.detail = nil
        colour.finish = nil
        colour.frame = nil
        let bytes = try CanonicalJSON.encode(colour)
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
                if let detail = lut.localContrast {
                    var settings = TGDetailContrastV1()
                    settings.struct_size = UInt32(MemoryLayout<TGDetailContrastV1>.size)
                    settings.shadows = detail.shadows
                    settings.midtones = detail.midtones
                    settings.highlights = detail.highlights
                    settings.retain_warm = detail.skinRetention
                    settings.tolerance = detail.tolerance
                    if let rgb = detail.protectedColour {
                        settings.protect_colour = 1
                        settings.red = rgb.x
                        settings.green = rgb.y
                        settings.blue = rgb.z
                    }
                    return tg_recipe_bind_lut_detail_v1(compiled, digest, vertices.baseAddress, vertices.count,
                                                        &settings, &bound, &error)
                }
                return tg_recipe_bind_lut(compiled, digest, vertices.baseAddress, vertices.count, &bound, &error)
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
