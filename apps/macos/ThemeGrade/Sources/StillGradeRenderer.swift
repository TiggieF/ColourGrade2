import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

struct StillGradeFramePlan: Sendable {
    let grade: FrozenLocalGrade
    let time: RationalTime

    static func load(recipe: RecipeV1, gradeID: UUID, state: ProjectCoordinator,
                     cached: FrozenLocalGrade? = nil) throws -> StillGradeFramePlan {
        let frame = try state.stillMaskFrame(clipID: recipe.clipInstanceID)
        let plan = try cached ?? state.previewLocalGrade(gradeID: gradeID)
        try plan.validatePreview(recipe: recipe, sourceDigest: frame.sourceMediaDigest, frameIndexDigest: frame.frameIndexDigest)
        return StillGradeFramePlan(grade: plan, time: frame.pts)
    }

    static func render(
        _ image: StillImage, recipe: RecipeV1, lut: CubeLUT?, renderer: ColorRenderer,
        plan: StillGradeFramePlan?, preClampWorkingLinear: Bool = false, liveLayers: [ResolvedLocalColorLayer]? = nil,
        effects: Bool = true
    ) throws -> RenderedFrame {
        let view: ColorProfile? = preClampWorkingLinear ? nil : .sRGB
        let frame = try colours(image, recipe: recipe, lut: lut, renderer: renderer, plan: plan,
                                preClampWorkingLinear: preClampWorkingLinear, liveLayers: liveLayers, view: view)
        // Glow, soft highlights and grain go on the shown and exported picture, never into an analysis (N33).
        guard effects, view != nil, let finish = recipe.finish, finish.addsEffects else { return frame }
        return frame.replacing(rgba: PhotoFinish.addEffects(frame.rgba, width: image.width, height: image.height, finish: finish,
                                                            seed: PhotoFinish.seed(image.sourceDigest)))
    }

    private static func colours(
        _ image: StillImage, recipe: RecipeV1, lut: CubeLUT?, renderer: ColorRenderer, plan: StillGradeFramePlan?,
        preClampWorkingLinear: Bool, liveLayers: [ResolvedLocalColorLayer]?, view: ColorProfile?
    ) throws -> RenderedFrame {
        let pixels = try ClearerPhotos.shared.pixels(of: image, recipe)
        if let liveLayers {
            // Unsaved area edits (N18): the same renderer and order, with the layers given instead of read.
            var base = recipe
            base.localLayers = []
            guard let plan else {
                return try renderer.render(pixels, width: image.width, height: image.height, recipe: base,
                    sourceTime: RationalTime(ticks: 0, timescale: 1), localLayers: liveLayers, lut: lut, viewProfile: view)
            }
            return try AppearanceLockFrameRenderer.render(image.rgba, width: image.width, height: image.height,
                recipe: base, renderer: renderer, lut: lut, time: plan.time, sampleIndex: 0, plan: plan.grade,
                viewProfile: view, finalWorkingLinear: false, preClampWorkingLinear: preClampWorkingLinear,
                liveLayers: liveLayers, detailed: { try ClearerPhotos.shared.pixels(of: image, $0) })
        }
        guard recipe.hasSpatialEdits else {
            if preClampWorkingLinear {
                return try renderer.render(pixels, width: image.width, height: image.height, recipe: recipe,
                    sourceTime: RationalTime(ticks: 0, timescale: 1), localLayers: [], appearanceLocks: [], lut: lut,
                    preClampWorkingLinear: true, purpose: .analysis)
            }
            return try renderer.render(pixels, width: image.width, height: image.height, recipe: recipe,
                                       lut: lut, viewProfile: view)
        }
        guard let plan else { throw ContractError.invalid("The still grade's saved region bindings are unavailable.") }
        return try AppearanceLockFrameRenderer.render(image.rgba, width: image.width, height: image.height,
            recipe: recipe, renderer: renderer, lut: lut, time: plan.time, sampleIndex: 0, plan: plan.grade,
            viewProfile: view, finalWorkingLinear: false, preClampWorkingLinear: preClampWorkingLinear,
            detailed: { try ClearerPhotos.shared.pixels(of: image, $0) })
    }
}

/// The last few photos made clearer, so that a colour change doesn't repeat the work.
final class ClearerPhotos: @unchecked Sendable {
    static let shared = ClearerPhotos()
    private struct Key: Equatable {
        let digest: String, width: Int, height: Int, detail: DetailV1?, noise: Double
    }
    private let lock = NSLock()
    private var kept: [(key: Key, rgba: [Float])] = []
    /// Enough for one 24-megapixel photo beside its preview. Larger ones are made again when needed.
    private let limit = 32_000_000

    /// The photo with its noise reduced, then made clearer, as `recipe` asks (N33: noise before sharpening).
    func pixels(of image: StillImage, _ recipe: RecipeV1) throws -> [Float] {
        let noise = recipe.finish?.noise ?? 0
        guard recipe.detail != nil || noise > 0 else { return image.rgba }
        let key = Key(digest: image.sourceDigest, width: image.width, height: image.height, detail: recipe.detail, noise: noise)
        if let found = lock.withLock({ kept.first { $0.key == key }?.rgba }) { return found }
        var rgba = PhotoFinish.reduceNoise(image.rgba, width: image.width, height: image.height, strength: noise)
        if let detail = recipe.detail { rgba = try PhotoDetail.apply(detail, to: rgba, width: image.width, height: image.height) }
        guard rgba.count / 4 <= limit else { return rgba }
        lock.withLock {
            kept.removeAll { $0.key == key }
            kept.insert((key, rgba), at: 0)
            while kept.reduce(0, { $0 + $1.rgba.count / 4 }) > limit || kept.count > 4 { kept.removeLast() }
        }
        return rgba
    }

    func forget() { lock.withLock { kept = [] } }
}

extension Studio {
    func stillPreviewPlan(for recipe: RecipeV1, gradeID: UUID) throws -> StillGradeFramePlan? {
        guard recipe.hasSpatialEdits else { return nil }
        guard let coordinator, let clip, clip.id == recipe.clipInstanceID else {
            throw ContractError.invalid("The still grade is outside the current photograph.")
        }
        let cached = stillPreviewGrade.flatMap { $0.id == gradeID ? $0.plan : nil }
        let plan = try StillGradeFramePlan.load(recipe: recipe, gradeID: gradeID, state: coordinator, cached: cached)
        stillPreviewGrade = (gradeID, plan.grade)
        return plan
    }
}
