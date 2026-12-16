import AVFoundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

/// Mask artifacts are read by digest for each indexed sample, without retaining a movie of mask planes.
struct LightingTrack: Sendable {
    let bundle: MaskBundle
    let digest: String
    let library: Studio.SourceLibrary

    func planes(_ frame: VideoFrameSample) throws -> (coverage: MaskPlane, confidence: MaskPlane)? {
        let identity = MaskFrameIdentity(sampleIndex: frame.sampleIndex, pts: frame.pts)
        let sample: MaskBundleSample
        do { sample = try bundle.sample(for: identity, forFinalExport: true) }
        catch MaskBundleError.missingSample { return nil }
        guard sample.visibility == .visible, sample.frameConfidence >= 0.8 else { return nil }
        return try bundle.loadPlanes(for: identity, forFinalExport: true, read: library.artifact(digest:))
    }
}

struct VideoLightingAnalysis: Sendable {
    let source: VideoSource
    let sourceVersion: VideoSourceVersion
    let base: RecipeV1
    let track: LightingTrack?
    let frames: Range<Int>
    let readings: [LightingMeasurement]
    let taperAtEnd: Bool
    let measuredBalance: Bool
    var measuredBackground = false

    static func analyse(source: VideoSource, base: RecipeV1, frames: Range<Int>, cuts: Set<Int>,
                        patch: StillReferenceRectangle?, track: LightingTrack? = nil, balance: Bool) async throws -> Self {
        let samples = source.frameIndex.samples
        guard base.inputProfileID == .rec709, frames.count > 1, frames.count <= 10_000,
              samples.indices.contains(frames.lowerBound), frames.upperBound <= samples.count,
              track != nil || patch != nil, patch?.isValid ?? true else {
            throw ContractError.invalid("Choose a patch or reviewed track and 2 to 10,000 indexed SDR frames.")
        }
        var verifier = VideoPreviewSourceVerifier()
        let version = try verifier.verify(source)
        let decoder = try await VideoMedia.openFrameSource(source, startingAt: samples[frames.lowerBound].time)
        var readings: [LightingMeasurement] = []
        var key = 0
        let keys = base.globalKeyframes
        for index in frames {
            try Task.checkCancellation()
            let frame = samples[index]
            var decoded = try decoder.frame()
            while let pts = decoded?.pts, pts < frame.time { decoded = try decoder.frame() }
            guard let decoded, decoded.pts == frame.time else {
                throw VideoMediaError.read("A lighting sample missed its indexed source time.")
            }
            while key < keys.count, keys[key].sourceTime < frame.pts { key += 1 }
            let incoming = key > 0 && key < keys.count && keys[key - 1].interpolation == .linear
            let atKey = key < keys.count && keys[key].sourceTime == frame.pts
            let outgoing = atKey && key + 1 < keys.count && keys[key].interpolation == .linear
            let changed = index > frames.lowerBound && !cuts.contains(index)
                && base.resolved(at: samples[index - 1].pts).globalOps != base.resolved(at: frame.pts).globalOps
            var reading = LightingMeasurement(index: index, time: frame.time, duration: frame.length,
                                             meter: nil, cut: cuts.contains(index))
            if incoming || outgoing || changed {
                reading.skip = .animated
            } else {
                let planes = try track?.planes(frame)
                if track != nil && planes == nil {
                    reading.skip = .hidden
                } else {
                    let measured = try LightingMeter.measure(decoded.rgba, width: source.orientedWidth,
                        height: source.orientedHeight, patch: planes == nil ? patch : nil, track: planes, balance: balance)
                    reading = LightingMeasurement(index: index, time: frame.time, duration: frame.length,
                                                  meter: measured, cut: cuts.contains(index))
                    if let patch, let planes, measured != nil {
                        reading.backgroundMeter = try LightingMeter.measure(decoded.rgba, width: source.orientedWidth,
                            height: source.orientedHeight, patch: patch, balance: balance, excluding: planes.coverage)
                        if reading.backgroundMeter == nil { reading.skip = .background }
                    }
                }
            }
            readings.append(reading)
        }
        try version.checkCurrent()
        let next = frames.upperBound
        let taper = next < samples.count && !cuts.contains(next) &&
            CMTimeAdd(samples[next - 1].time, samples[next - 1].length) == samples[next].time
        return Self(source: source, sourceVersion: version, base: base, track: track, frames: frames,
                    readings: readings, taperAtEnd: taper, measuredBalance: balance,
                    measuredBackground: track != nil && patch != nil)
    }

    func propose(_ settings: LightingSettings) throws -> LightingProposal {
        guard !settings.balance || measuredBalance else {
            throw ContractError.invalid("Analyse this shot with white balance enabled to measure colour changes.")
        }
        guard settings.separateBackground == measuredBackground,
              !settings.separateBackground || settings.subjectOnly else {
            throw ContractError.invalid("Analyse the tracked subject and background patch together before adjusting both.")
        }
        let subject = settings.subjectOnly
        if subject {
            guard let track else { throw ContractError.invalid("Select a reviewed track for the subject.") }
            if base.appearanceLocks.contains(where: { lock in
                lock.maskRevisionDigest == track.digest && frames.contains { index in
                    let time = source.frameIndex.samples[index].pts
                    return lock.sourceRange.start <= time && time < lock.sourceRange.end
                }
            }) {
                throw ContractError.invalid("This subject is pinned. Unpin it to adjust its light or use it to measure the whole shot.")
            }
        }
        let corrections = try AdaptiveLighting.solve(readings, settings: settings, taperAtEnd: taperAtEnd)
        var background: [LightingCorrection]?
        var next = base
        var local = corrections
        if settings.separateBackground {
            // Both meters stop on the same unsafe frames. This prevents a
            // background correction leaking onto a lost or obstructed subject.
            var controls = settings
            controls.subjectOnly = false
            controls.separateBackground = false
            let secondary = readings.map { point in
                LightingMeasurement(index: point.index, time: point.time, duration: point.duration,
                    meter: point.backgroundMeter, cut: point.cut, skip: point.skip)
            }
            let global = try AdaptiveLighting.solve(secondary, settings: controls, taperAtEnd: taperAtEnd)
            local = try zip(corrections, global).map { target, outside in
                guard (target.skipped == nil) == (outside.skipped == nil) else {
                    throw ContractError.invalid("The two regions lost correspondence. Recheck the background patch.")
                }
                return try target.relative(to: outside)
            }
            background = global
            next.globalKeyframes = try lightingKeys(global, anchors: settings.anchors, local: false)
        } else if !subject {
            next.globalKeyframes = try lightingKeys(corrections, anchors: settings.anchors, local: false)
        }
        if subject, let track {
            let sorted = try lightingKeys(local, anchors: settings.anchors, local: true)
            if !sorted.isEmpty {
                guard next.localLayers.count < 8 else {
                    throw ContractError.invalid("Subject lighting needs one available local layer. Remove a layer or adjust the whole shot.")
                }
                let samples = source.frameIndex.samples
                let lastFrame = samples[frames.upperBound - 1]
                let range = try RationalRange(start: samples[frames.lowerBound].pts,
                                              end: RationalTime(CMTimeAdd(lastFrame.time, lastFrame.length)))
                next.localLayers.append(LocalLayerV1(id: UUIDv7.make(), maskTrackID: track.bundle.maskTrackID,
                    maskRevisionDigest: track.digest, sourceRange: range, opacity: 1, ops: .identity,
                    keyframes: sorted, placement: .beforeGrade))
            }
        }
        try next.validated()
        return LightingProposal(analysis: self, settings: settings, corrections: corrections,
                                backgroundCorrections: background, recipe: next)
    }

    private func lightingKeys(_ corrections: [LightingCorrection], anchors: Set<Int>, local: Bool) throws -> [GradeKeyframe] {
        let samples = source.frameIndex.samples
        let existing = local ? [] : base.globalKeyframes
        var plan: [LightingKeys.Frame] = []
        var key = 0
        for (offset, index) in frames.enumerated() {
            if offset.isMultiple(of: 256) { try Task.checkCancellation() }
            let time = samples[index].pts
            let saved = local ? OpsV1.identity : base.resolved(at: time).globalOps
            var frame = LightingKeys.Frame(time: time, saved: saved, wanted: try corrections[offset].applying(to: saved))
            if offset > 0 {
                let before = readings[offset - 1]
                frame.joins = corrections[offset - 1].skipped == nil && corrections[offset].skipped == nil
                    && !readings[offset].cut && CMTimeAdd(before.time, before.duration) == readings[offset].time
                    && plan[offset - 1].saved == saved
                while key < existing.count, existing[key].sourceTime <= plan[offset - 1].time { key += 1 }
            }
            let beside = key < existing.count && (index + 1 == samples.count || existing[key].sourceTime < samples[index + 1].pts)
            frame.exact = anchors.contains(index) || beside
            plan.append(frame)
        }
        // A subject layer ends with its range. The whole frame has to return to the saved grade.
        if !local, frames.upperBound < samples.count, let last = plan.last {
            let time = samples[frames.upperBound].pts
            let saved = base.resolved(at: time).globalOps
            plan.append(LightingKeys.Frame(time: time, saved: saved, wanted: saved,
                joins: taperAtEnd && corrections.last?.skipped == nil && last.saved == saved))
        }
        return try LightingKeys.write(plan, over: existing)
    }
}

struct LightingProposal: Sendable {
    let analysis: VideoLightingAnalysis
    let settings: LightingSettings
    let corrections: [LightingCorrection]
    let backgroundCorrections: [LightingCorrection]?
    let recipe: RecipeV1

    func changesFrame(at offset: Int) -> Bool {
        guard corrections.indices.contains(offset), corrections[offset].skipped == nil else { return false }
        return corrections[offset].changes != .zero || (backgroundCorrections?[offset].changes ?? .zero) != .zero
    }

    struct Preview {
        let image: CGImage
        let clippedFraction: Double
        let lutDomainClipped: UInt64
    }

    func preview(offset: Int, renderer: ColorRenderer, lut: CubeLUT?,
                 plan: FrozenLocalGrade?) async throws -> (before: Preview, after: Preview) {
        let source = analysis.source
        try analysis.sourceVersion.checkCurrent()
        let frame = source.frameIndex.samples[analysis.frames.lowerBound + offset]
        let decoder = try await VideoMedia.openFrameSource(source, startingAt: frame.time)
        while let decoded = try decoder.frame() {
            try Task.checkCancellation()
            if decoded.pts < frame.time { continue }
            guard decoded.pts == frame.time else { break }
            let before = try renderAdjusted(decoded.rgba, frame: frame, recipe: analysis.base, lut: lut,
                                            renderer: renderer, plan: plan)
            let after = changesFrame(at: offset)
                ? try renderAdjusted(decoded.rgba, frame: frame, recipe: recipe, lut: lut, renderer: renderer, plan: plan)
                : before
            try analysis.sourceVersion.checkCurrent()
            return (before, after)
        }
        throw VideoMediaError.read("Could not decode the exact lighting comparison frame.")
    }

    /// Use saved mask samples and the original baseline graph, with the one
    /// pending lighting mask injected at the root of the candidate render.
    func renderAdjusted(_ decoded: [Float], frame: VideoFrameSample, recipe: RecipeV1, lut: CubeLUT?,
                        renderer: ColorRenderer, plan: FrozenLocalGrade?, maxEdge: Int = 768) throws -> Preview {
        let source = analysis.source
        let savedCount = analysis.base.localLayers.count
        guard recipe.localLayers.count > savedCount else {
            let result = try VideoStudio.renderPreview(decoded, source: source, recipe: recipe.resolved(at: frame.pts),
                renderer: renderer, lut: lut, frame: frame, localGrade: plan, maxEdge: maxEdge)
            return Preview(image: result.graded, clippedFraction: result.diagnostics.clippedFraction,
                           lutDomainClipped: result.diagnostics.lutDomainClipped)
        }
        guard recipe.localLayers.count == savedCount + 1,
              recipe.localLayers.dropLast().elementsEqual(analysis.base.localLayers),
              recipe.appearanceLocks == analysis.base.appearanceLocks, let layer = recipe.localLayers.last,
              layer.maskRevisionDigest == analysis.track?.digest, layer.placement == .beforeGrade,
              let ops = layer.operations(at: frame.pts) else {
            throw ContractError.invalid("The reviewed subject or saved layers changed. Analyse this shot again.")
        }
        if ops == .identity {
            var without = recipe
            without.localLayers.removeLast()
            return try renderAdjusted(decoded, frame: frame, recipe: without, lut: lut,
                                      renderer: renderer, plan: plan, maxEdge: maxEdge)
        }
        guard let plane = try analysis.track?.planes(frame)?.coverage else {
            throw ContractError.invalid("The reviewed subject is unavailable. Analyse this shot again.")
        }
        let extra = try ResolvedLocalColorLayer(operations: ops, opacity: 1, maskWidth: plane.size.width,
            maskHeight: plane.size.height, maskUInt16LE: plane.littleEndianBytes, placement: .beforeGrade)
        let value = recipe.resolved(at: frame.pts)
        let shown: [Float]
        let width: Int
        let height: Int
        let result: RenderedFrame
        if let plan, !recipe.appearanceLocks.isEmpty {
            result = try AppearanceLockFrameRenderer.render(decoded, width: source.orientedWidth,
                height: source.orientedHeight, recipe: value, renderer: renderer, lut: lut, time: frame.pts,
                sampleIndex: frame.sampleIndex, plan: plan, viewProfile: .sRGB, finalWorkingLinear: false,
                additionalLayers: [extra])
            let image = VideoMedia.preview(result.rgba, source: source, maxEdge: maxEdge, profile: .sRGB)
            (shown, width, height) = (image.rgba, image.width, image.height)
        } else {
            let proxy = VideoMedia.preview(decoded, source: source, maxEdge: maxEdge)
            let samples = try plan?.samples(at: frame.pts, sampleIndex: frame.sampleIndex) ?? []
            let layers = try samples.map {
                try ResolvedLocalColorLayer(operations: $0.operations, opacity: $0.opacity,
                    maskWidth: $0.width, maskHeight: $0.height, maskUInt16LE: $0.coverage, placement: $0.placement)
            }
            result = try renderer.render(proxy.rgba, width: proxy.width, height: proxy.height,
                recipe: value, sourceTime: frame.pts, localLayers: layers + [extra], lut: lut, viewProfile: .sRGB)
            (shown, width, height) = (result.rgba, proxy.width, proxy.height)
        }
        return try Preview(image: StillMedia.displayImage(shown, width: width, height: height),
                           clippedFraction: result.diagnostics.clippedFraction,
                           lutDomainClipped: result.diagnostics.lutDomainClipped)
    }
}
