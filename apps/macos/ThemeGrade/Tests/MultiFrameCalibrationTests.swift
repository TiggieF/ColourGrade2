import CoreMedia
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct MultiFrameCalibrationTests {
    @Test func changingLightStopsAtCutAndRetainsGradeAndTiming() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "Changing light.mov")
        try await Self.makeMovie(movie)
        let library = root.appending(path: "Library")
        let renderer = try ColorRenderer(backend: .cpu)
        let studio = Studio(root: library, acquireMetalRenderer: { renderer })
        let state = try #require(studio.coordinator)
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        video.open(movie)
        await video.operation?.value
        await video.frameTask?.value
        let source = try #require(video.source, Comment(rawValue: video.issue ?? "No video"))
        let samples = source.frameIndex.samples
        try #require(samples.count == 5 && source.frameIndex.isVariableFrameRate)

        // An unrelated reference needs a palette fit, never a pixel copy.
        var pixels = [Float]()
        for row in 0..<64 {
            let value = 0.18 + 0.7 * Float(row) / 63
            for _ in 0..<32 { pixels += [value - 0.13, value, value + 0.02, 1] }
        }
        let reference = root.appending(path: "Cyan.png")
        try StillMedia.encode(pixels, width: 32, height: 64, preset: .png).write(to: reference)
        studio.importStill(reference, asReference: true)
        let project = try #require(studio.project)
        let clip = try #require(studio.clip)
        var base = try #require(studio.recipe)
        let saved = GradeKeyframe(sourceTime: samples[4].pts, ops: OpsV1(exposureEV: 0.25), interpolation: .hold)
        base.globalKeyframes = [saved]
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
            baseGradeID: clip.workingGradeID, recipe: base, label: "Deliberate shot change")
        try studio.refreshProject(choose: clip.id)
        video.synchronizeGrade()
        await video.frameTask?.value
        video.cuts = [4]
        let session = try MultiFrameCalibration.capture(video)
        #expect(session.scope.range == 0..<4)
        #expect(try session.initialSettings().frames.isSubset(of: Set(0..<4)))
        let patch = StillReferenceRectangle(400_000, 300_000, 600_000, 700_000)
        let settings = MultiFrameCalibration.Settings(frames: [0, 2, 3], patch: patch, balance: true, paletteOnly: true)
        var crossing = settings
        crossing.frames = [0, 4]
        await #expect(throws: ContractError.self) { try await session.analyse(crossing) }
        var mixed = settings
        mixed.patch = StillReferenceRectangle(0, 0, 1_000_000, 1_000_000)
        await #expect(throws: ContractError.self) { try await session.analyse(mixed) }

        let cancelled = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await session.analyse(settings)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(studio.recipe == base)
        let review = try await session.analyse(settings)
        #expect(review.frames.map(\.id) == [0, 2, 3])
        #expect(review.recipe.globalKeyframes.contains(saved))
        #expect(review.recipe.globalLUT?.sha256 == review.cube.digest)
        #expect(review.frames[0].correction.changes == .zero)
        #expect(review.frames[2].correction.changes.x < -0.05)
        #expect(review.frames[2].correction.changes.y < 0)
        var previous = 0.0
        for i in 1...3 {
            let ev = review.recipe.resolved(at: samples[i].pts).globalOps.exposureEV
            let elapsed = samples[i].time.seconds - samples[i-1].time.seconds
            #expect(ev < previous && previous - ev <= elapsed + 0.0001)
            previous = ev
        }
        #expect(throws: ContractError.self) {
            try session.apply(review, settings: settings, checked: [0, 2], video: video)
        }
        var edited = settings
        edited.look.mix.guides = [.init(from: SIMD3(0.25, 0.30, 0.35), to: SIMD3(0.20, 0.32, 0.39))]
        #expect(throws: ContractError.self) {
            try session.apply(review, settings: edited, checked: edited.frames, video: video)
        }
        let guided = try await session.remix(review, settings: edited)
        #expect(guided.cube.digest != review.cube.digest)
        #expect(guided.recipe.globalKeyframes == review.recipe.globalKeyframes)
        video.seek(2)
        await video.frameTask?.value
        #expect(throws: ContractError.self) {
            try session.apply(review, settings: settings, checked: settings.frames, video: video)
        }
        #expect(try state.project(id: project.id).revision == session.scope.project.revision)
        #expect(studio.recipe == base)

        let fresh = try MultiFrameCalibration.capture(video)
        var withDetail = settings
        withDetail.look.detailMode = .matched
        await #expect(throws: ContractError.self) { try await session.remix(review, settings: withDetail) }
        withDetail.look.detailMode = .manual
        withDetail.look.manualDetail = .init(shadows: 0.10, midtones: 0.25, highlights: 0.05)
        let current = try await fresh.analyse(withDetail)
        try fresh.apply(current, settings: withDetail, checked: withDetail.frames, video: video)
        await video.frameTask?.value
        let reopened = Studio(root: library, acquireMetalRenderer: { renderer })
        let replay = try #require(reopened.recipe)
        let cube = try #require(try reopened.lut(for: replay))
        #expect(replay == current.recipe && replay == video.recipe)
        #expect(cube.digest == current.cube.digest)
        #expect(cube.localContrast == withDetail.look.manualDetail)
        try state.verifyIntegrity()

        let destination = root.appending(path: "Graded.mov")
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                               review: false)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: false, sourcePixelFormat: source.decoderPixelFormat)
        let result = try await Task.detached {
            try await VideoStudio.encodeVideo(source: source, recipe: replay, renderer: renderer, lut: cube,
                                        destination: destination, options: options, geometry: geometry)
        }.value
        #expect(result.frameCount == samples.count)
        let exported = try await VideoMedia.inspect(destination)
        #expect(exported.frameIndex.samples.map(\.pts) == samples.map(\.pts))
        #expect(exported.frameIndex.samples.map(\.duration) == samples.map(\.duration))
        let reader = try await VideoMedia.openFrameSource(exported)
        let middle = (geometry.height / 2 * geometry.width + geometry.width / 2) * 4
        var greens: [Float] = []
        for sample in samples {
            let frame = try #require(try reader.frame())
            #expect(frame.pts == sample.time)
            #expect(frame.rgba[middle + 1] - frame.rgba[middle] > 0.06)
            greens.append(frame.rgba[middle + 1])
        }
        // The central card stays consistent until the deliberate exposure cut.
        for green in greens[1...3] { #expect(abs(green - greens[0]) < 0.015) }
        #expect(greens[4] - greens[0] > 0.03)
    }

    /// A grey card and ramp brighten and warm over the bundled VFR clock.
    private static func makeMovie(_ movie: URL) async throws {
        let clock = try #require(Bundle.module.url(forResource: "portrait-reference-vfr",
                                                   withExtension: "mov", subdirectory: "Fixtures"))
        let source = try await VideoMedia.inspect(clock)
        let geometry = try VideoOutputGeometry(sourceWidth: 96, sourceHeight: 64, review: false)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: false, sourcePixelFormat: source.decoderPixelFormat)
        try await Task.detached {
            _ = try await VideoEncoder.encode(source: clock, destination: movie, options: options) { sample in
                let t = Float(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                let gain = exp2f(0.65 * t)
                let warmth = exp2f(0.12 * t)
                var ramp = [Float]()
                for _ in 0..<geometry.height {
                    for column in 0..<geometry.width {
                        let shade = 0.1 + 0.7 * Float(column) / Float(geometry.width - 1)
                        let value = ((32..<64).contains(column) ? 0.18 : powf(shade, 2.4)) * gain
                        ramp += [value * warmth, value, value / warmth, 1]
                    }
                }
                return try VideoOutputPixels.pack(ramp, sourceWidth: geometry.width, sourceHeight: geometry.height,
                    geometry: geometry, format: options.preset.outputPixelFormat)
            }
        }.value
    }
}
