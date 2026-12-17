import AVFoundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

extension AdaptiveLightingTests {
    @Test func parallelProbesAgreeOnExactFrameIndex() async throws {
        let url = try #require(Bundle.module.url(forResource: "portrait-reference-vfr",
                                                withExtension: "mov", subdirectory: "Fixtures"))
        let reference = try await VideoMedia.inspect(url)
        let indices = try await withThrowingTaskGroup(of: VideoFrameIndex.self) { group in
            for _ in 0..<24 {
                group.addTask {
                    let source = try await VideoMedia.inspect(url)
                    let reader = try await VideoMedia.openFrameSource(source)
                    let decoded = try reader.frame()
                    guard decoded?.pts == source.frameIndex.samples.first?.time else {
                        throw VideoMediaError.read("A parallel reader returned the wrong first picture.")
                    }
                    return source.frameIndex
                }
            }
            var results = [VideoFrameIndex]()
            for try await index in group { results.append(index) }
            return results
        }
        #expect(indices.count == 24 && indices.allSatisfy { $0 == reference.frameIndex })
    }

    @Test func sourceGridAndAnimationArePreservedOnRotatedVFR() async throws {
        let url = try #require(Bundle.module.url(forResource: "portrait-reference-vfr",
                                                withExtension: "mov", subdirectory: "Fixtures"))
        let source = try await VideoMedia.inspect(url)
        let samples = source.frameIndex.samples
        let patch = StillReferenceRectangle(0, 0, 1_000_000, 1_000_000)
        var base = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        base.globalKeyframes = [
            GradeKeyframe(sourceTime: samples[2].pts, ops: .identity, interpolation: .linear),
            GradeKeyframe(sourceTime: samples[4].pts, ops: OpsV1(exposureEV: 0.5), interpolation: .hold)
        ]
        let analysis = try await VideoLightingAnalysis.analyse(source: source, base: base, frames: samples.indices,
                                                                cuts: [], patch: patch, balance: false)
        #expect(analysis.readings.map(\.time) == samples.map(\.time))
        #expect(analysis.readings.suffix(3).allSatisfy { $0.skip == .animated })
        let result = try analysis.propose(LightingSettings(exposure: true, anchors: [0]))
        let replay = try CanonicalJSON.decode(RecipeV1.self, from: CanonicalJSON.encode(result.recipe))
        for frame in samples.suffix(3).reversed() {
            #expect(replay.resolved(at: frame.pts) == base.resolved(at: frame.pts))
        }
    }

    @Test func addingLightingKeysAfterATrailingLinearKeyDoesNotActivateAnEarlierRamp() async throws {
        let url = try #require(Bundle.module.url(forResource: "portrait-reference-vfr",
                                                withExtension: "mov", subdirectory: "Fixtures"))
        let source = try await VideoMedia.inspect(url)
        let samples = source.frameIndex.samples
        try #require(samples.count >= 5)
        let selected = 2..<4
        var base = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        base.globalKeyframes = [GradeKeyframe(sourceTime: samples[0].pts, ops: OpsV1(exposureEV: 0.2),
                                               interpolation: .linear)]
        let readings = selected.map { index in
            LightingMeasurement(index: index, time: samples[index].time, duration: samples[index].length,
                meter: LightingMeter(luminance: index == 2 ? 0.18 : 0.09, redGreen: 0, blueGreen: 0))
        }
        var verifier = VideoPreviewSourceVerifier()
        let analysis = VideoLightingAnalysis(source: source, sourceVersion: try verifier.verify(source), base: base,
            track: nil, frames: selected, readings: readings, taperAtEnd: false, measuredBalance: false)
        let settings = LightingSettings(exposure: true, anchors: [2])
        let result = try analysis.propose(settings)
        #expect(!result.changesFrame(at: 0) && result.changesFrame(at: 1))
        #expect(!result.changesFrame(at: -1) && !result.changesFrame(at: 2))
        let replay = try CanonicalJSON.decode(RecipeV1.self, from: CanonicalJSON.encode(result.recipe))
        for index in samples.indices where index != 3 {
            #expect(replay.resolved(at: samples[index].pts) == base.resolved(at: samples[index].pts))
        }
        #expect(replay.resolved(at: samples[3].pts).globalOps.exposureEV > 0.2)
        var fixed = settings
        fixed.strength = 0
        #expect(try analysis.propose(fixed).recipe == base)
        var colour = settings
        colour.balance = true
        #expect(throws: ContractError.self) { try analysis.propose(colour) }
    }

    // Optional, generated 24 fps 20 s Rec.709 charts with a stable central 0.18 card and PCM audio.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LIGHTING_MOV"] != nil,
                   "Needs a prepared lighting clip."))
    @MainActor func exposureNativeRoundTrip() async throws {
        try await roundTrip("THEMEGRADE_TEST_LIGHTING_MOV", balance: false)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LIGHTING_WB_MOV"] != nil,
                   "Needs a prepared lighting clip."))
    @MainActor func exposureAndWhiteBalanceNativeRoundTrip() async throws {
        try await roundTrip("THEMEGRADE_TEST_LIGHTING_WB_MOV", balance: true)
    }

    private func audioInterval(_ movie: URL) async throws -> CMTimeRange {
        let tracks = try await AVURLAsset(url: movie).loadTracks(withMediaType: .audio)
        let track = try #require(tracks.first)
        return try await track.load(.timeRange)
    }

    @MainActor private func roundTrip(_ key: String, balance: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment[key]))
        let renderer = try ColorRenderer(backend: .cpu)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { renderer })
        studio.createProject("Light test")
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project)
        let source = try await VideoMedia.inspect(url)
        let samples = source.frameIndex.samples
        try #require(samples.count == 480)
        let asset = try VideoAssetInput(url: url, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(source.frameIndex.coverage.start), sourceEnd: RationalTime(source.frameIndex.coverage.end),
            frameIndex: CanonicalJSON.encode(source.frameIndex), codec: source.codec, bitDepth: source.bitDepth,
            orientation: source.orientation, expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        let base = RecipeV1(sourceAssetID: asset.id, clipInstanceID: asset.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: project.revision, asset: asset, recipe: base)
        try studio.refreshProject(choose: asset.clipID)
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        video.reopenSelected()
        await video.operation?.value
        await video.frameTask?.value
        try #require(video.canFitCurrentFrame)
        let settings = LightingSettings(exposure: true, balance: balance, anchors: [0])
        let patch = StillReferenceRectangle(375_000, 375_000, 625_000, 625_000)
        var pending: LightingReview?
        try video.prepareLighting(settings: settings, patch: patch, mask: nil) { pending = $0 }
        await video.operation?.value
        let review = try #require(pending, "\(video.issue ?? "No proposal")")
        try #require(review.proposal.corrections.allSatisfy { $0.skipped == nil })
        #expect(video.recipe == base)
        // The chart's light is known exactly: two-second holds at 0, -1, +1 and 0 EV with four-second ramps between.
        // Before export rounds to whole 10-bit steps, the correction has to sit closer to it than the moving average did.
        let truth = samples.indices.map { i -> Double in
            let t = Double(i) / 24
            func ramp(_ start: Double) -> Double { min(1, max(0, (t - start) / 4)) }
            return -ramp(2) + 2 * ramp(8) - ramp(14)
        }
        func left(_ curve: [Double]) -> (ramp: Double, all: Double) {
            let off = zip(curve, truth).map { abs($0 + $1) }
            return ([2, 8, 14].map { off[($0 * 24)..<(($0 + 4) * 24)].sorted()[91] }.max()!,
                    (off.reduce(0) { $0 + $1 * $1 } / Double(off.count)).squareRoot())
        }
        let light = review.proposal.analysis.readings, curve = review.proposal.corrections.map(\.changes.x)
        let old = left(SteadyLightTests.before(light)), new = left(curve)
        print("\(key) ramp p95 \(old.ramp) to \(new.ramp) EV, all \(old.all) to \(new.all) EV, keys \(review.proposal.recipe.globalKeyframes.count)")
        #expect(new.ramp <= old.ramp && new.all <= old.all)
        let anchor = try await video.compareLighting(review, offset: 0, mask: nil)
        #expect(anchor.savedClipping == anchor.proposedClipping)
        #expect(throws: ContractError.self) { try video.applyLighting(review, comparison: anchor, mask: nil) }
        let pair = try await video.compareLighting(review, offset: 168, mask: nil)
        #expect(pair.before.width == pair.after.width)
        #expect((0...1).contains(pair.savedClipping) && (0...1).contains(pair.proposedClipping))
        var revised = settings
        revised.strength = 0.5
        let edit = try review.editing(revised)
        #expect(throws: ContractError.self) { try video.applyLighting(edit, comparison: pair, mask: nil) }
        video.cuts = [200]
        #expect(throws: ContractError.self) { try video.applyLighting(review, comparison: pair, mask: nil) }
        video.cuts = []
        try video.applyLighting(review, comparison: pair, mask: nil)
        let savedID = try #require(studio.clip?.workingGradeID)
        let reopened = try ProjectCoordinator(root: root.appending(path: "Library"))
        let replay = try reopened.recipe(gradeID: savedID)
        #expect(replay == review.proposal.recipe)
        studio.history(redo: false)
        #expect(studio.recipe == base)
        studio.history(redo: true)
        #expect(studio.recipe == replay)
        for frame in samples.reversed() {
            #expect(replay.resolved(at: frame.pts) == review.proposal.recipe.resolved(at: frame.pts))
        }
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                               review: false)
        let destination = root.appending(path: "native-export.mov")
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: true, expectedFrameRateNumerator: 24,
            sourcePixelFormat: source.decoderPixelFormat)
        let output = try await Task.detached {
            try await VideoStudio.encodeVideo(source: source, recipe: replay, renderer: renderer, lut: nil,
                                        destination: destination, options: options, geometry: geometry)
        }.value
        #expect(output.frameCount == samples.count)
        #expect(output.audio?.channels == 2)
        let exported = try await VideoMedia.inspect(destination)
        #expect(exported.frameIndex.samples.map(\.pts) == samples.map(\.pts))
        #expect(exported.frameIndex.samples.map(\.duration) == samples.map(\.duration))
        #expect(exported.audio?.sampleRate == source.audio?.sampleRate)
        let originalAudio = try await audioInterval(url)
        let exportedAudio = try await audioInterval(destination)
        #expect(originalAudio.start == exportedAudio.start && originalAudio.duration == exportedAudio.duration)
        let measured = try await VideoLightingAnalysis.analyse(source: exported, base: base, frames: samples.indices,
                                                               cuts: [], patch: patch, balance: true)
        let meters = measured.readings.compactMap(\.meter)
        try #require(meters.count == samples.count)
        let errors = meters.map { log2($0.luminance / 0.18) }
        let maxCast = meters.map { max(abs($0.redGreen), abs($0.blueGreen)) }.max() ?? .infinity
        #expect(maxCast <= 0.04)
        var maxBias = 0.0, maxStd = 0.0, maxP95 = 0.0
        for start in [0, 6, 12, 18] {
            let hold = errors[(start * 24)..<((start + 2) * 24)]
            let mean = hold.reduce(0, +) / Double(hold.count)
            let variance = hold.reduce(0) { $0 + pow($1 - mean, 2) } / Double(hold.count)
            maxBias = max(maxBias, abs(mean))
            maxStd = max(maxStd, sqrt(variance))
        }
        for start in [2, 8, 14] {
            let ramp = errors[(start * 24)..<((start + 4) * 24)].map(abs).sorted()
            maxP95 = max(maxP95, ramp[Int(ceil(Double(ramp.count) * 0.95)) - 1])
        }
        print("\(key) frames=\(meters.count) max_abs_hold_mean_ev=\(maxBias) max_hold_sd_ev=\(maxStd) max_ramp_p95_ev=\(maxP95) max_colour_ratio_stops=\(maxCast)")
        #expect(maxBias <= 0.05)
        #expect(maxStd <= 0.03)
        #expect(maxP95 <= 0.15)
    }
}

/// Reuse the reviewed tracking fixture before its first saved adjustment.
@MainActor
func checkIndependentMeters(_ video: VideoStudio, mask: VideoLocalGradeMask, anchor: Int) async throws {
    let old = try #require(video.recipe)
    let settings = LightingSettings(exposure: true, subjectOnly: true, separateBackground: true,
                                    subjectTolerance: 0.25, anchors: [anchor])
    // This part of the chart stays outside the tracked card, under the
    // same changing light. Only the subject is allowed to drift by 0.25 EV.
    let outside = StillReferenceRectangle(240_000, 300_000, 290_000, 700_000)
    var pending: LightingReview?
    try video.prepareLighting(settings: settings, patch: outside, mask: mask) { pending = $0 }
    await video.operation?.value
    let review = try #require(pending, Comment(rawValue: video.issue ?? "Missing two-region review"))
    let result = review.proposal
    let offset = 14
    let frame = result.analysis.source.frameIndex.samples[anchor + offset]
    let background = try #require(result.backgroundCorrections)
    let local = try #require(result.recipe.localLayers.last)
    let operations = try #require(local.operations(at: frame.pts))
    let global = result.recipe.resolved(at: frame.pts).globalOps
    #expect(result.corrections[offset].changes == .zero)
    #expect(abs(background[offset].changes.x) > 0.09)
    #expect(abs(global.exposureEV + operations.exposureEV) < 1e-8)
    #expect(local.placement == .beforeGrade)
    #expect(result.changesFrame(at: offset))
    let pair = try await video.compareLighting(review, offset: offset, mask: mask)
    #expect(pair.before.width == pair.after.width)
    #expect(video.recipe == old)
    var keep = settings
    keep.keep = [anchor + 5]
    let stopped = try review.editing(keep).proposal
    #expect(stopped.corrections[5].skipped == .kept)
    #expect(stopped.backgroundCorrections?[offset].skipped == .missing)
    #expect(!stopped.changesFrame(at: offset))
}
