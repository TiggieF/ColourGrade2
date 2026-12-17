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
        plan: StillGradeFramePlan?, preClampWorkingLinear: Bool = false, liveLayers: [ResolvedLocalColorLayer]? = nil
    ) throws -> RenderedFrame {
        let view: ColorProfile? = preClampWorkingLinear ? nil : .sRGB
        if let liveLayers {
            // Unsaved area edits (N18): the same renderer and order, with the layers given instead of read.
            var base = recipe
            base.localLayers = []
            guard let plan else {
                return try renderer.render(image.rgba, width: image.width, height: image.height, recipe: base,
                    sourceTime: RationalTime(ticks: 0, timescale: 1), localLayers: liveLayers, lut: lut, viewProfile: view)
            }
            return try AppearanceLockFrameRenderer.render(image.rgba, width: image.width, height: image.height,
                recipe: base, renderer: renderer, lut: lut, time: plan.time, sampleIndex: 0, plan: plan.grade,
                viewProfile: view, finalWorkingLinear: false, preClampWorkingLinear: preClampWorkingLinear,
                liveLayers: liveLayers)
        }
        guard recipe.hasSpatialEdits else {
            if preClampWorkingLinear {
                return try renderer.render(image.rgba, width: image.width, height: image.height, recipe: recipe,
                    sourceTime: RationalTime(ticks: 0, timescale: 1), localLayers: [], appearanceLocks: [], lut: lut,
                    preClampWorkingLinear: true, purpose: .analysis)
            }
            return try renderer.render(image.rgba, width: image.width, height: image.height, recipe: recipe,
                                       lut: lut, viewProfile: view)
        }
        guard let plan else { throw ContractError.invalid("The still grade's saved region bindings are unavailable.") }
        return try AppearanceLockFrameRenderer.render(image.rgba, width: image.width, height: image.height,
            recipe: recipe, renderer: renderer, lut: lut, time: plan.time, sampleIndex: 0, plan: plan.grade,
            viewProfile: view, finalWorkingLinear: false, preClampWorkingLinear: preClampWorkingLinear)
    }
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
