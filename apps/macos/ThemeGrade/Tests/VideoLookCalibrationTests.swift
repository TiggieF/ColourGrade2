import CoreMedia
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct VideoLookCalibrationTests {
    @Test func paletteReviewRejectsSeekAndSurvivesLightingAndVFRExport() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = try #require(Bundle.module.url(forResource: "portrait-reference-vfr",
                                                   withExtension: "mov", subdirectory: "Fixtures"))
        let movie = root.appending(path: "Neutral.mov")
        try await Self.makeNeutralRamp(clock: clock, movie: movie)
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

        // A vertical cyan ramp is independent of the video's horizontal ramp.
        var pixels = [Float]()
        for row in 0..<64 {
            let value = 0.18 + 0.7 * Float(row) / 63
            for _ in 0..<32 { pixels += [value - 0.13, value, value + 0.02, 1] }
        }
        let reference = root.appending(path: "Cyan.png")
        try StillMedia.encode(pixels, width: 32, height: 64, preset: .png).write(to: reference)
        studio.importStill(reference, asReference: true)
        try #require(studio.primaryReference != nil, Comment(rawValue: studio.error ?? "No reference"))

        let project = try #require(studio.project)
        let clip = try #require(studio.clip)
        var base = try #require(studio.recipe)
        base.globalKeyframes = [
            GradeKeyframe(sourceTime: samples[0].pts, ops: .identity, interpolation: .linear),
            GradeKeyframe(sourceTime: samples[4].pts, ops: OpsV1(exposureEV: 0.65), interpolation: .hold)
        ]
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
            baseGradeID: clip.workingGradeID, recipe: base, label: "Lighting ramp")
        try studio.refreshProject(choose: clip.id)
        video.synchronizeGrade()
        await video.frameTask?.value
        try #require(video.canFitCurrentFrame)
        let request = try LookCalibration.capture(studio, video: video)
        let fit = try await request.fit(paletteOnly: true)
        #expect(fit.method == .palette)
        let review = try await request.review(fit, settings: .init())
        #expect(review.recipe.globalKeyframes == base.globalKeyframes)
        #expect(review.recipe.globalLUT?.sha256 == fit.cube.digest)
        #expect(studio.recipe == base)

        video.seek(2)
        await video.frameTask?.value
        try #require(video.canFitCurrentFrame && video.sample == 2)
        #expect(throws: ContractError.self) {
            try request.apply(review, settings: .init(), studio: studio, video: video)
        }
        #expect(try state.project(id: project.id).revision == request.project.revision)
        #expect(try state.clip(id: clip.id).workingGradeID == request.clip.workingGradeID)

        let fresh = try LookCalibration.capture(studio, video: video)
        let next = try await fresh.fit(paletteOnly: true)
        let current = try await fresh.review(next, settings: .init())
        try fresh.apply(current, settings: .init(), studio: studio, video: video)
        await video.frameTask?.value
        #expect(video.recipe == current.recipe && studio.recipe == current.recipe)
        let reopened = Studio(root: library, acquireMetalRenderer: { renderer })
        let replay = try #require(reopened.recipe)
        let cube = try #require(try reopened.lut(for: replay))
        #expect(cube.digest == next.cube.digest)
        var withoutLUT = replay
        withoutLUT.globalLUT = nil
        #expect(withoutLUT == base)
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
            // Every frame should have acquired the reference's cyan cast.
            #expect(frame.rgba[middle + 1] - frame.rgba[middle] > 0.06)
            greens.append(frame.rgba[middle + 1])
        }
        // Source frames are identical, so the saved exposure keys must survive.
        #expect(greens[4] - greens[0] > 0.05)
    }

    /// Use the bundled clip only as a VFR clock. The generated grey ramp has
    /// enough distinct tones for palette fitting and requires no external tools.
    private static func makeNeutralRamp(clock: URL, movie: URL) async throws {
        let source = try await VideoMedia.inspect(clock)
        let geometry = try VideoOutputGeometry(sourceWidth: 96, sourceHeight: 64, review: false)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: false, sourcePixelFormat: source.decoderPixelFormat)
        try await Task.detached {
            var ramp = [Float]()
            for _ in 0..<geometry.height {
                for column in 0..<geometry.width {
                    let value = powf(0.10 + 0.70 * Float(column) / Float(geometry.width - 1), 2.4)
                    ramp += [value, value, value, 1]
                }
            }
            _ = try await VideoEncoder.encode(source: clock, destination: movie, options: options) { _ in
                try VideoOutputPixels.pack(ramp, sourceWidth: geometry.width, sourceHeight: geometry.height,
                    geometry: geometry, format: options.preset.outputPixelFormat)
            }
        }.value
    }
}
