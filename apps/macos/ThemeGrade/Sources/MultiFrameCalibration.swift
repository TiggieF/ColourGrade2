import CoreGraphics
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradeMasks
import ThemeGradePersistence

/// The checked frames share a creative table. Optional upstream lighting keys
/// compensate only the measured interval of a single shot.
struct MultiFrameCalibration: Identifiable, Sendable {
    let request: LookCalibration
    let movie: LookCalibration.Movie
    let scope: LightingSelection
    let subject: VideoLocalGradeMask?
    private let library: Studio.SourceLibrary
    var id: UUID { request.id }

    struct Settings: Sendable, Equatable {
        var frames: Set<Int>
        var patch: StillReferenceRectangle?
        var exposure = true
        var balance = false
        var separateBackground = false
        var paletteOnly = false
        var look = LookCalibration.Settings()
        var adapting: Bool { exposure || balance }
    }

    struct Comparison: Sendable, Identifiable {
        let id: Int
        fileprivate let proxy: StillImage
        let input: CGImage
        let saved: CGImage
        let graded: CGImage
        let correction: LightingCorrection
        let clipped: Double
        let clippedAtInput: UInt64
    }

    struct Review: Sendable {
        fileprivate let requestID: UUID
        fileprivate let version: VideoSourceVersion
        fileprivate let originalFit: CubeLUT
        fileprivate let lighting: LightingProposal?
        let matchedDetail: LocalContrast?
        let reference: CGImage
        let settings: Settings
        let recipe: RecipeV1
        let cube: CubeLUT
        let frames: [Comparison]
        let aligned: Bool
        let limited: Int
        let flicker: Int
    }

    @MainActor static func capture(_ video: VideoStudio, subject: VideoLocalGradeMask? = nil) throws -> Self {
        let request = try LookCalibration.capture(video.studio, video: video)
        guard let movie = request.movie, let scope = video.lightingSelection(mask: subject),
              scope.range.count >= 2, let state = video.studio.coordinator else {
            throw ContractError.invalid("Pause within a shot or marked range of at least two frames.")
        }
        if let subject {
            _ = try state.regionPlanningScope(projectID: scope.project.id, expectedRevision: scope.project.revision,
                clipID: scope.clip.id, baseGradeID: scope.clip.workingGradeID,
                maskRevisionDigest: subject.manifestDigest, sourceRange: subject.sourceRange)
        }
        return Self(request: request, movie: movie, scope: scope, subject: subject, library: Studio.SourceLibrary(state))
    }

    func initialSettings() throws -> Settings {
        let frames = try VideoReferenceCapture.representativeSamples(in: movie.source.frameIndex,
            from: scope.range.lowerBound, through: scope.range.upperBound - 1)
        return Settings(frames: Set(frames).union([movie.frame.sampleIndex]))
    }

    /// Measure all intervening samples at exact PTS. Never continue a gain across
    /// an uncertain interval, an animated operation or a user-marked cut.
    private func lighting(_ settings: Settings, range: Range<Int>) async throws -> LightingProposal? {
        guard settings.adapting else { return nil }
        let patch = subject == nil || settings.separateBackground ? settings.patch : nil
        guard (subject != nil || !settings.separateBackground),
              (subject != nil && !settings.separateBackground) || patch?.isValid == true else {
            throw ContractError.invalid("Mark a stable surface throughout the interval.")
        }
        let track = try subject.map { mask in
            let bundle = try MaskBundle.decode(library.artifact(digest: mask.manifestDigest))
            guard bundle.binding.sourceAssetID == scope.clip.sourceAssetID,
                  bundle.binding.sourceMediaDigest == movie.source.sha256,
                  bundle.binding.frameIndexDigest == scope.index, bundle.reviewState == .approved else {
                throw MaskBundleError.sourceMismatch
            }
            return LightingTrack(bundle: bundle, digest: mask.manifestDigest, library: library)
        }
        guard range.count <= 10_000 else {
            throw ContractError.invalid("Narrow the lighting interval to at most 10,000 frames.")
        }
        let analysis = try await VideoLightingAnalysis.analyse(source: movie.source, base: request.base,
            frames: range, cuts: scope.cuts, patch: patch, track: track, balance: settings.balance)
        let controls = LightingSettings(exposure: settings.exposure, balance: settings.balance,
            subjectOnly: track != nil, separateBackground: settings.separateBackground, anchors: [range.lowerBound])
        let result = try analysis.propose(controls)
        if let failed = result.corrections.firstIndex(where: { $0.skipped != nil }) {
            let reason = result.corrections[failed].skipped?.rawValue ?? "Uncertain measurement"
            throw ContractError.invalid("\(reason) at frame \(range.lowerBound + failed + 1). Change the patch or interval, or turn off lighting adjustments.")
        }
        // A redundant hold key can still express deliberate timing.
        for key in request.base.globalKeyframes {
            if result.recipe.resolved(at: key.sourceTime).globalOps != key.ops {
                throw ContractError.invalid("The lighting interval overlaps a saved key. Shorten the interval or turn off lighting adjustments.")
            }
        }
        return result
    }

    func analyse(_ settings: Settings) async throws -> Review {
        let indices = settings.frames.sorted()
        guard (2...5).contains(indices.count), (0...1).contains(settings.look.strength), settings.look.strength > 0,
              indices.allSatisfy(scope.range.contains), let first = indices.first, let last = indices.last,
              !scope.cuts.contains(where: { first < $0 && $0 <= last }) else {
            throw ContractError.invalid("Choose two to five frames from one shot and a positive look strength.")
        }
        try Task.checkCancellation()
        var verifier = VideoPreviewSourceVerifier()
        let version = try verifier.verify(movie.source)
        let lighting = try await lighting(settings, range: first..<(last + 1))
        var recipe = lighting?.recipe ?? request.base
        let renderer = try ColorRenderer(backend: .cpu)
        let target = request.target.preview(maxEdge: 640)
        var pool = MultiFrameSamplePool(count: indices.count, paletteOnly: settings.paletteOnly)
        var inputs = [(proxy: StillImage, input: CGImage, saved: CGImage)]()
        for index in indices {
            try Task.checkCancellation()
            let frame = movie.source.frameIndex.samples[index]
            let raw = try await decode(frame, version: version)
            let proxy = VideoMedia.preview(raw, source: movie.source, maxEdge: 640)
            var extra = [ResolvedLocalColorLayer]()
            if recipe.localLayers.count > request.base.localLayers.count {
                guard let layer = recipe.localLayers.last, layer.placement == .beforeGrade,
                      let ops = layer.operations(at: frame.pts), let plane = try lighting?.analysis.track?.planes(frame)?.coverage else {
                    throw ContractError.invalid("The tracked subject is unavailable on a checked frame.")
                }
                extra.append(try ResolvedLocalColorLayer(operations: ops, opacity: layer.opacity,
                    maskWidth: plane.size.width, maskHeight: plane.size.height,
                    maskUInt16LE: plane.littleEndianBytes, placement: .beforeGrade))
            }
            let rgb = try LookCalibration.lutInput(proxy, recipe: recipe, time: frame.pts, sampleIndex: index,
                plan: movie.local, renderer: renderer, proposed: extra)
            try pool.add(rgb, width: proxy.width, height: proxy.height, target: target)
            let saved = try VideoStudio.renderPreview(proxy: proxy, recipe: request.base.resolved(at: frame.pts),
                renderer: renderer, lut: request.savedLUT, frame: frame, localGrade: movie.local,
                lockedSource: request.base.appearanceLocks.isEmpty ? nil : (raw, movie.source))
            inputs.append((proxy, try StillMedia.displayImage(rgb, width: proxy.width, height: proxy.height), saved.graded))
        }
        let fit = try pool.fit(reference: target)
        let cube = try settings.look.applying(to: fit.cube, estimate: fit.detail)
        recipe.globalLUT = try cube.reference(strength: settings.look.strength)
        try recipe.validated()
        guard recipe != request.base else { throw ContractError.invalid("The current grade already matches this proposal.") }

        var frames: [Comparison] = []
        for (index, input) in zip(indices, inputs) {
            let correction = lighting?.corrections[index - first] ?? LightingCorrection()
            frames.append(try await comparison(index, input.proxy, input.input, input.saved, correction, recipe, cube, renderer, version, lighting))
        }
        try Task.checkCancellation()
        try version.checkCurrent()
        let reference = try StillMedia.displayImage(target.rgba, width: target.width, height: target.height)
        return Review(requestID: id, version: version, originalFit: fit.cube, lighting: lighting, matchedDetail: fit.detail,
                      reference: reference,
                      settings: settings, recipe: recipe, cube: cube, frames: frames,
                      aligned: fit.aligned, limited: flagged(lighting, by: \.limited),
                      flicker: flagged(lighting, by: \.possibleFlicker))
    }

    private func flagged(_ proposal: LightingProposal?, by key: KeyPath<LightingCorrection, Bool>) -> Int {
        guard let proposal else { return 0 }
        return proposal.corrections.indices.filter {
            proposal.corrections[$0][keyPath: key] || proposal.backgroundCorrections?[$0][keyPath: key] == true
        }.count
    }

    /// Reuse the original fit and lighting keys for interactive colour edits.
    /// Only appearance locks require decoding the full-resolution frame again.
    func remix(_ review: Review, settings: Settings) async throws -> Review {
        var expected = review.settings
        expected.look = settings.look
        guard review.requestID == id, expected == settings, settings.look.strength > 0, settings.look.strength <= 1 else {
            throw ContractError.invalid("Choose a positive strength and analyse any new lighting or frame selection.")
        }
        try review.version.checkCurrent()
        let cube = try settings.look.applying(to: review.originalFit, estimate: review.matchedDetail)
        var recipe = review.recipe
        recipe.globalLUT = try cube.reference(strength: settings.look.strength)
        try recipe.validated()
        guard recipe != request.base else { throw ContractError.invalid("The current grade already matches this proposal.") }
        let renderer = try ColorRenderer(backend: .cpu)
        var frames = [Comparison]()
        for frame in review.frames {
            frames.append(try await comparison(frame.id, frame.proxy, frame.input, frame.saved, frame.correction,
                                              recipe, cube, renderer, review.version, review.lighting))
        }
        try Task.checkCancellation()
        try review.version.checkCurrent()
        return Review(requestID: id, version: review.version, originalFit: review.originalFit, lighting: review.lighting,
                      matchedDetail: review.matchedDetail, reference: review.reference,
                      settings: settings, recipe: recipe, cube: cube, frames: frames,
                      aligned: review.aligned, limited: review.limited, flicker: review.flicker)
    }

    private func comparison(_ index: Int, _ proxy: StillImage, _ input: CGImage, _ saved: CGImage,
                            _ correction: LightingCorrection, _ recipe: RecipeV1, _ cube: CubeLUT,
                            _ renderer: ColorRenderer, _ version: VideoSourceVersion,
                            _ lighting: LightingProposal?) async throws -> Comparison {
        try Task.checkCancellation()
        let frame = movie.source.frameIndex.samples[index]
        if let lighting, recipe.localLayers.count > request.base.localLayers.count {
            let raw = try await decode(frame, version: version)
            let graded = try lighting.renderAdjusted(raw, frame: frame, recipe: recipe, lut: cube,
                renderer: renderer, plan: movie.local, maxEdge: 640)
            return Comparison(id: index, proxy: proxy, input: input, saved: saved, graded: graded.image,
                correction: correction, clipped: graded.clippedFraction, clippedAtInput: graded.lutDomainClipped)
        }
        let locked = recipe.appearanceLocks.isEmpty ? nil : (try await decode(frame, version: version), movie.source)
        let graded = try VideoStudio.renderPreview(proxy: proxy, recipe: recipe.resolved(at: frame.pts),
            renderer: renderer, lut: cube, frame: frame, localGrade: movie.local, lockedSource: locked)
        return Comparison(id: index, proxy: proxy, input: input, saved: saved, graded: graded.graded,
            correction: correction, clipped: graded.diagnostics.clippedFraction, clippedAtInput: graded.diagnostics.lutDomainClipped)
    }

    private func decode(_ frame: VideoFrameSample, version: VideoSourceVersion) async throws -> [Float] {
        try version.checkCurrent()
        let reader = try await VideoMedia.openFrameSource(movie.source, startingAt: frame.time)
        while let decoded = try reader.frame() {
            try Task.checkCancellation()
            if decoded.pts < frame.time { continue }
            guard decoded.pts == frame.time else { break }
            try version.checkCurrent()
            return decoded.rgba
        }
        throw VideoMediaError.read("Frame \(frame.sampleIndex + 1) could not be decoded at the selected time.")
    }

    @MainActor func apply(_ review: Review, settings: Settings, checked: Set<Int>, video: VideoStudio) throws {
        guard review.requestID == id, settings == review.settings, checked == settings.frames,
              scope == video.lightingSelection(mask: subject) else {
            throw ContractError.invalid("Check all selected frames against the current shot and settings before applying.")
        }
        let studio = video.studio
        let state = try request.check(studio, video: video)
        try review.version.checkCurrent()
        try studio.storeLUT(review.cube, in: state)
        _ = try state.commitManualGrade(projectID: scope.project.id, expectedRevision: scope.project.revision,
            clipID: scope.clip.id, baseGradeID: scope.clip.workingGradeID, recipe: review.recipe,
            label: "Calibrate across \(review.frames.count) frames")
        try studio.refreshProject(choose: scope.clip.id)
        studio.bypass = false
        video.synchronizeGrade()
        video.previewMode = .result
        video.status = "Saved the shared look across the clip. Undo restores the previous grade."
    }
}

/// Each frame gets the same number of palette samples. Only use registered
/// colours when every checked frame has reliable correspondence to the target.
private struct MultiFrameSamplePool {
    let count: Int
    private var canAlign: Bool
    private var added = 0
    private var palette = [Float]()
    private var samples = [CalibrationSample]()
    private var validation = [CalibrationSample]()
    private var width = 0
    private var rows = 0

    init(count: Int, paletteOnly: Bool) {
        self.count = count
        canAlign = !paletteOnly
    }

    mutating func add(_ rgba: [Float], width: Int, height: Int, target: StillImage) throws {
        let perFrame = min(height, 1280 / count)
        if added == 0 { self.width = width; rows = perFrame }
        guard self.width == width, rows == perFrame else {
            throw ContractError.invalid("The selected frames have inconsistent dimensions.")
        }
        for row in 0..<rows {
            try Task.checkCancellation()
            let first = ((2 * row + 1) * height / (2 * rows)) * width * 4
            palette.append(contentsOf: rgba[first..<(first + width * 4)])
        }
        defer { added += 1 }
        guard canAlign else { return }
        guard let pair = try ReferenceAlignment.estimate(source: rgba, width: width, height: height,
            reference: target.rgba, referenceWidth: target.width, referenceHeight: target.height) else {
            canAlign = false
            return
        }
        // Preserve the spatial holdout per frame and make each coordinate unique.
        func take(_ pairs: [CalibrationSample], limit: Int) -> [CalibrationSample] {
            let quota = min(limit / count, pairs.count)
            return (0..<quota).map { n in
                let pair = pairs[n * pairs.count / quota]
                return CalibrationSample(source: pair.source, target: pair.target,
                                         x: pair.x, y: pair.y + added * 1280)
            }
        }
        let training = take(pair.samples, limit: 200_000)
        let withheld = take(pair.validation, limit: 50_000)
        samples += training
        validation += withheld
    }

    func fit(reference: StillImage) throws -> (cube: CubeLUT, aligned: Bool, detail: LocalContrast?) {
        let data: Data
        if canAlign {
            guard let fit = try CalibratedLUT.fit(samples: samples, validation: validation) else {
                throw ContractError.invalid("No reliable improvement across the aligned frames. Choose different frames or try Tonal palette.")
            }
            data = fit.data
        } else {
            guard let table = try TonalPaletteLUT.fit(source: palette, width: width, height: rows * added,
                reference: reference.rgba, referenceWidth: reference.width, referenceHeight: reference.height) else {
                throw ContractError.invalid("The selected frames need more tonal variation for a shared look.")
            }
            data = table
        }
        let cube = try CubeLUT.parse(data, inputProfile: .sRGB, outputProfile: .sRGB)
        let detail = try canAlign ? LocalContrast.estimate(matched: samples, lut: cube) : nil
        return (cube, canAlign, detail)
    }
}
