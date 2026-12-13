import CoreMedia
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct ReferenceDriftTests {
    @Test func indexedScanHonoursGradeCutAndStaleReview() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = try #require(Bundle.module.url(forResource: "portrait-reference-vfr",
                                                   withExtension: "mov", subdirectory: "Fixtures"))
        let fixture = try await VideoMedia.inspect(clock)
        let movie = root.appending(path: "Static.mov")
        let options = VideoEncodeOptions(width: 96, height: 64, range: fixture.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: false, sourcePixelFormat: fixture.decoderPixelFormat)
        try await Task.detached {
            let pixels = Array(repeating: [0.18, 0.18, 0.18, 1] as [Float], count: 96 * 64).flatMap { $0 }
            let geometry = try VideoOutputGeometry(sourceWidth: 96, sourceHeight: 64, review: false)
            _ = try await VideoEncoder.encode(source: clock, destination: movie, options: options) { _ in
                try VideoOutputPixels.pack(pixels, sourceWidth: 96, sourceHeight: 64, geometry: geometry,
                                           format: options.preset.outputPixelFormat)
            }
        }.value

        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        video.open(movie)
        await video.operation?.value
        await video.frameTask?.value
        let source = try #require(video.source)
        let samples = source.frameIndex.samples
        try #require(samples.count == 5 && source.frameIndex.isVariableFrameRate)
        let target = root.appending(path: "Unrelated.png")
        let flat = Array(repeating: [0.3, 0.4, 0.6, 1] as [Float], count: 96 * 64).flatMap { $0 }
        try StillMedia.encode(flat, width: 96, height: 64, preset: .png).write(to: target)
        studio.importStill(target, asReference: true)

        // An invariant source. Any change comes entirely from the saved grade.
        let keys: [OpsV1] = [.identity, OpsV1(exposureEV: 1), OpsV1(warmth: 1), OpsV1(exposureEV: 4), .identity]
        var recipe = try #require(studio.recipe)
        recipe.globalKeyframes = samples.map {
            GradeKeyframe(sourceTime: $0.pts, ops: keys[$0.sampleIndex], interpolation: .hold)
        }
        var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 { text += "\(Double(r) / 16) \(Double(g) / 16) \(Double(b) / 16)\n" }
            }
        }
        let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
            .withLocalContrast(.init(shadows: 0.2, midtones: 0.3, highlights: 0.1))
        let state = try #require(studio.coordinator)
        try studio.storeLUT(cube, in: state)
        recipe.globalLUT = try cube.reference(strength: 0.5)
        studio.commit(recipe, label: "Timed verification")
        video.synchronizeGrade()
        await video.frameTask?.value
        video.cuts = [4]
        let session = try ReferenceDrift.capture(video)
        let marked = ReferenceDrift.Target.patch(.init(250_000, 250_000, 750_000, 750_000))
        let cancelled = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await session.analyse(marked)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }

        let noMatch = try await session.analyse(.reference)
        #expect(noMatch.frames.allSatisfy { $0.flags(.init()).contains(.unknown) })
        #expect(noMatch.frames[3].flags(.init()).contains(.output))
        let report = try await session.analyse(marked)
        let rows = report.frames
        #expect(rows.map(\.id) == [0, 1, 2, 3])
        #expect(rows.map(\.pts) == samples.prefix(4).map(\.pts))
        #expect(rows[0].flags(.init()).isEmpty)
        let step = try #require(rows[1].difference)
        #expect(abs(step.exposure - 1) < 0.01)
        #expect(rows[1].flags(.init()).contains(.light))
        #expect(rows[2].flags(.init()).contains(.colour))
        #expect(rows[3].flags(.init()).contains(.lut))
        #expect(rows[3].flags(.init()).contains(.output))
        #expect(studio.recipe == recipe && studio.project == session.selection.project)
        video.cuts = [2]
        #expect(throws: ContractError.self) { try session.go(to: 1, report: report, video: video) }
        video.cuts = [4]
        #expect(throws: ContractError.self) { try session.go(to: 4, report: report, video: video) }
        try session.go(to: 2, report: report, video: video)
        await video.frameTask?.value
        #expect(video.sample == 2 && video.recipe == recipe)
        #expect(throws: ContractError.self) { try session.check(report, video: video) }
    }

    @Test func alignedPixelsDistinguishColourFromBrightnessAndRejectUnreliablePatches() throws {
        var seed: UInt64 = 983
        var neutral = [Float](), tinted = [Float]()
        for _ in 0..<(192 * 192) {
            seed = 6364136223846793005 &* seed &+ 1
            let level = Float(seed >> 48) / 125000 + 0.23
            neutral += [level, level, level, 1]
            tinted += [level - 0.12, level, level + 0.08, 1]
        }
        func photo(_ rgba: [Float]) throws -> StillImage {
            try StillMedia.open(StillMedia.encode(rgba, width: 192, height: 192, preset: .png), declareSRGB: true)
        }
        let base = try photo(neutral)
        let same = try #require(try ReferenceDrift.aligned(base, base))
        #expect(same.colour < 0.0001 && abs(same.exposure) < 0.0001)
        let cast = try #require(try ReferenceDrift.aligned(photo(tinted), base))
        #expect(cast.colour > 4 && abs(cast.exposure) < 0.25)
        #expect(try ReferenceDrift.patchSamples(base, base, area: .init(0, 0, 1_000_000, 1_000_000)) == nil)
        #expect(try ReferenceDrift.patchSamples(base, base, area: .init(0, 0, 100, 100)) == nil)
    }
}
