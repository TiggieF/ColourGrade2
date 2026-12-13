import Foundation
import CoreGraphics
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Immutable snapshot shared by the still and video review sheets. A preview
/// does not write artifacts or create a grade until the user applies it.
struct LookCalibration: Identifiable, Sendable {
    let id = UUID()
    let project: ProjectRecord
    let clip: ClipRecord
    let selection: SelectedReferenceRecord
    let base: RecipeV1
    let savedLUT: CubeLUT?
    let sample: StillImage
    let target: StillImage
    let stillPlan: StillGradeFramePlan?
    let movie: Movie?

    struct Movie: Sendable {
        let source: VideoSource
        let frame: VideoFrameSample
        let local: FrozenLocalGrade?
    }

    enum Method: Equatable, Sendable {
        case aligned(dx: Int, dy: Int, count: Int, before: Double, after: Double)
        case palette

        var title: String {
            switch self {
            case .aligned: "Same scene"
            case .palette: "Tonal palette"
            }
        }
    }

    enum DetailMode: String, CaseIterable, Sendable {
        case off = "Off"
        case matched = "Match"
        case manual = "Manual"
    }

    struct Settings: Equatable, Sendable {
        var strength = 1.0
        var mix = CalibrationMix()
        var detailMode: DetailMode = .off
        var manualDetail = LocalContrast(shadows: 0, midtones: 0, highlights: 0)

        func applying(to cube: CubeLUT, estimate: LocalContrast?) throws -> CubeLUT {
            try mix.applying(to: cube).withLocalContrast(detail(estimate))
        }

        private func detail(_ estimate: LocalContrast?) throws -> LocalContrast? {
            var adjustment: LocalContrast
            switch detailMode {
            case .off: return nil
            case .matched:
                guard let estimate else {
                    throw ContractError.invalid("No reliable aligned texture. Choose manual local contrast or turn it off.")
                }
                adjustment = estimate
            case .manual: adjustment = manualDetail
            }
            if adjustment.shadows == 0 && adjustment.midtones == 0 && adjustment.highlights == 0 { return nil }
            adjustment.skinRetention = mix.skinRetention
            adjustment.protectedColour = mix.protectedColour
            adjustment.tolerance = mix.tolerance
            return adjustment
        }
    }

    struct Fit: Sendable {
        fileprivate let requestID: UUID
        let method: Method
        let matchedDetail: LocalContrast?
        let viewpoint: Bool
        let cube: CubeLUT
        let input: CGImage
        let saved: CGImage
        let reference: CGImage
        fileprivate let sourceVersion: VideoSourceVersion?
    }

    struct Review: Sendable {
        fileprivate let fit: Fit
        let settings: Settings
        let cube: CubeLUT
        let proposed: CGImage
        let recipe: RecipeV1
        let diagnostics: RenderDiagnostics

        fileprivate init(fit: Fit, settings: Settings, cube: CubeLUT, proposed: CGImage,
                         recipe: RecipeV1, diagnostics: RenderDiagnostics) {
            self.fit = fit
            self.settings = settings
            self.cube = cube
            self.proposed = proposed
            self.recipe = recipe
            self.diagnostics = diagnostics
        }
    }

    @MainActor static func capture(_ studio: Studio, video: VideoStudio? = nil) throws -> Self {
        guard let state = studio.coordinator, let project = studio.project, let clip = studio.clip,
              let base = studio.recipe, let selection = studio.primaryReference, let target = studio.reference,
              try state.recipe(gradeID: clip.workingGradeID) == base else { throw stale }
        let movie: Movie?
        let sample: StillImage
        let stillPlan: StillGradeFramePlan?
        if let video {
            video.stop()
            guard video.canFitCurrentFrame, let source = video.source, let frame = video.currentFrame(source),
                  let proxy = video.sourcePreview, let index = video.sourceFrameIndexDigest else { throw stale }
            let plan = try base.hasSpatialEdits ? state.previewLocalGrade(gradeID: clip.workingGradeID) : nil
            try plan?.validatePreview(recipe: base, sourceDigest: source.sha256, frameIndexDigest: index)
            movie = Movie(source: source, frame: frame, local: plan)
            sample = proxy.preview(maxEdge: 1280, profile: .rec709)
            stillPlan = nil
        } else {
            guard let proxy = studio.preview else { throw stale }
            sample = proxy
            movie = nil
            stillPlan = try studio.stillPreviewPlan(for: base, gradeID: clip.workingGradeID)
        }
        let snapshot = Self(project: project, clip: clip, selection: selection, base: base,
                            savedLUT: try studio.lut(for: base), sample: sample, target: target.preview(),
                            stillPlan: stillPlan, movie: movie)
        _ = try snapshot.check(studio, video: video)
        return snapshot
    }

    private static var stale: ContractError {
        .invalid("The source, frame, saved grade or reference changed. Open Calibrate Look again.")
    }

    @MainActor func check(_ studio: Studio, video: VideoStudio?) throws -> ProjectCoordinator {
        guard let state = studio.coordinator, studio.project == project, studio.clip == clip,
              studio.recipe == base, studio.primaryReference == selection, studio.draft == nil,
              studio.reference?.sourceDigest == target.sourceDigest,
              studio.asset?.sha256 == sample.sourceDigest, studio.importing == nil, !studio.isBusy,
              try state.project(id: project.id).revision == project.revision,
              try state.clip(id: clip.id).workingGradeID == clip.workingGradeID else { throw Self.stale }
        if let movie {
            guard let video, video.studio === studio, video.canFitCurrentFrame, !video.playing,
                  video.clip == clip, video.recipe == base, video.sample == movie.frame.sampleIndex,
                  video.source?.sha256 == movie.source.sha256 else { throw Self.stale }
        } else {
            guard video == nil, studio.canFitStillReference, studio.activeCandidate == nil,
                  studio.preview?.sourceDigest == sample.sourceDigest else { throw Self.stale }
        }
        return state
    }

    /// Match exactly what feeds the table, including any reviewed lighting
    /// masks, while excluding finishing layers, the old table and locks.
    static func lutInput(_ image: StillImage, recipe: RecipeV1, time: RationalTime?, sampleIndex: Int,
                         plan: FrozenLocalGrade?, renderer: ColorRenderer,
                         proposed: [ResolvedLocalColorLayer] = []) throws -> [Float] {
        var input = time.map { recipe.resolved(at: $0) } ?? recipe
        input.globalLUT = nil
        input.appearanceLocks = []
        input.localLayers.removeAll { $0.placement != .beforeGrade }
        if input.localLayers.isEmpty {
            guard proposed.isEmpty else { throw ContractError.invalid("The proposed lighting has no matching layer.") }
            return try renderer.render(image.rgba, width: image.width, height: image.height,
                                       recipe: input, viewProfile: .sRGB).rgba
        }
        guard let time else { throw ContractError.invalid("Select an indexed frame to measure lighting.") }
        let samples = try plan?.samples(at: time, sampleIndex: sampleIndex) ?? []
        let existing = try samples.filter { $0.placement == .beforeGrade }.map {
            try ResolvedLocalColorLayer(operations: $0.operations, opacity: $0.opacity,
                maskWidth: $0.width, maskHeight: $0.height, maskUInt16LE: $0.coverage, placement: .beforeGrade)
        }
        return try renderer.render(image.rgba, width: image.width, height: image.height, recipe: input,
            sourceTime: time, localLayers: existing + proposed, viewProfile: .sRGB).rgba
    }

    /// Calibrate at the actual LUT input. Local layers and saved appearance locks
    /// are rendered on the comparisons but do not train a global colour table.
    func fit(paletteOnly: Bool = false) async throws -> Fit {
        try Task.checkCancellation()
        var verifier = VideoPreviewSourceVerifier()
        let version = try movie.map { try verifier.verify($0.source) }
        let renderer = try ColorRenderer(backend: .cpu)
        let source = try Self.lutInput(sample, recipe: base, time: movie?.frame.pts ?? stillPlan?.time,
            sampleIndex: movie?.frame.sampleIndex ?? 0, plan: movie?.local ?? stillPlan?.grade, renderer: renderer)
        let data: Data
        let method: Method
        var training: [CalibrationSample] = []
        var viewpoint = false
        if !paletteOnly, let alignment = try ReferenceAlignment.estimate(
            source: source, width: sample.width, height: sample.height, reference: target.rgba,
            referenceWidth: target.width, referenceHeight: target.height) {
            guard let result = try CalibratedLUT.fit(samples: alignment.samples, validation: alignment.validation) else {
                throw ContractError.invalid("No reliable improvement on the aligned areas. Keep your grade or try Tonal palette.")
            }
            data = result.data
            viewpoint = alignment.usesHomography
            training = alignment.samples
            method = .aligned(dx: alignment.offsetX, dy: alignment.offsetY, count: alignment.validation.count,
                              before: result.before, after: result.after)
        } else {
            guard let table = try TonalPaletteLUT.fit(source: source, width: sample.width, height: sample.height,
                reference: target.rgba, referenceWidth: target.width, referenceHeight: target.height) else {
                throw ContractError.invalid("Too little tonal variation. Choose a different source frame or reference.")
            }
            data = table
            method = .palette
        }
        try Task.checkCancellation()
        let cube = try CubeLUT.parse(data, inputProfile: .sRGB, outputProfile: .sRGB)
        let detail = try LocalContrast.estimate(matched: training, lut: cube)
        let saved = try await render(base, lut: savedLUT, renderer: renderer)
        let reference = try StillMedia.displayImage(target.rgba, width: target.width, height: target.height)
        try version?.checkCurrent()
        let inputImage = try StillMedia.displayImage(source, width: sample.width, height: sample.height)
        return Fit(requestID: id, method: method, matchedDetail: detail, viewpoint: viewpoint,
                   cube: cube, input: inputImage, saved: saved.image, reference: reference,
                   sourceVersion: version)
    }

    func review(_ fit: Fit, settings: Settings) async throws -> Review {
        guard fit.requestID == id, (0...1).contains(settings.strength) else { throw Self.stale }
        try fit.sourceVersion?.checkCurrent()
        let cube = try settings.applying(to: fit.cube, estimate: fit.matchedDetail)
        var recipe = base
        recipe.globalLUT = try cube.reference(strength: settings.strength)
        let shown = try await render(recipe, lut: cube, renderer: ColorRenderer(backend: .cpu))
        try fit.sourceVersion?.checkCurrent()
        return Review(fit: fit, settings: settings, cube: cube, proposed: shown.image,
                      recipe: recipe, diagnostics: shown.diagnostics)
    }

    private func render(_ recipe: RecipeV1, lut: CubeLUT?, renderer: ColorRenderer) async throws
        -> (image: CGImage, diagnostics: RenderDiagnostics) {
        try Task.checkCancellation()
        let rgba: [Float]
        let diagnostics: RenderDiagnostics
        if let movie {
            let resolved = recipe.resolved(at: movie.frame.pts)
            let full = try await VideoStudio.rememberedLockInput(source: movie.source, frame: movie.frame, recipe: resolved)
            let result = try VideoStudio.renderVideoPreviewGrade(sample.rgba, width: sample.width, height: sample.height,
                recipe: resolved, renderer: renderer, lut: lut, frame: movie.frame, localGrade: movie.local, lockedSource: full)
            rgba = result.rgba
            diagnostics = result.diagnostics
        } else {
            let result = try StillGradeFramePlan.render(sample, recipe: recipe, lut: lut, renderer: renderer, plan: stillPlan)
            rgba = result.rgba
            diagnostics = result.diagnostics
        }
        try Task.checkCancellation()
        return try (StillMedia.displayImage(rgba, width: sample.width, height: sample.height), diagnostics)
    }

    @MainActor func apply(_ review: Review, settings: Settings, studio: Studio, video: VideoStudio? = nil) throws {
        let state = try check(studio, video: video)
        guard review.fit.requestID == id, review.settings == settings, settings.strength > 0,
              settings.mix.tone > 0 || settings.mix.colour > 0, review.recipe != base else {
            throw ContractError.invalid("Review a changed look before applying it.")
        }
        try review.fit.sourceVersion?.checkCurrent()
        if movie == nil { _ = try state.sourceURL(assetID: clip.sourceAssetID) }
        try studio.storeLUT(review.cube, in: state)
        let label = "Calibrate Look · " + review.fit.method.title
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
            clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: review.recipe, label: label)
        studio.bypass = false
        studio.viewerMode = .result
        try studio.refreshProject(choose: clip.id)
        video?.synchronizeGrade()
        video?.previewMode = .result
        studio.status = label + " saved"
        video?.status = studio.status
    }
}
