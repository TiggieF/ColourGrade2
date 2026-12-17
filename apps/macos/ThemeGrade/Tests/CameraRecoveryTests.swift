import CoreMedia
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

struct CameraRecoveryTests {
    private let tone = CameraRecovery(highlights: 80, shadows: 50)
    private var rootURL: URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }

    @Test func boundedMonotoneShoulderAndShadowsRetainRatios() throws {
        let peaks: [Float] = [0, 0.015, 0.08, 0.18, 0.29, 0.7, 1, 1.5, 4, 12]
        var pixels = peaks.flatMap { [$0, $0 / 2, $0 / 4, Float(1)] }
        let original = pixels
        try CameraRecovery().apply(to: &pixels, domain: .rawLinear)
        #expect(pixels == original)
        try tone.apply(to: &pixels, domain: .rawLinear)
        #expect(pixels[0] == 0 && pixels[4] > original[4] && pixels[16] == original[16])
        #expect(pixels[24] < 1 && pixels[28] > pixels[24])
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            #expect((0...1).contains(pixels[offset]))
            #expect(pixels[offset + 1] == pixels[offset] / 2)
            #expect(pixels[offset + 2] == pixels[offset] / 4)
            #expect(pixels[offset + 3] == 1)
            if offset > 0 { #expect(pixels[offset] > pixels[offset - 4]) }
        }
        #expect(throws: ContractError.self) { try CameraRecovery(highlights: -1).validate() }
        #expect(throws: ContractError.self) { try CameraRecovery(shadows: 101).validate() }
        var invalid: [Float] = [.infinity, 0, 0, 1]
        #expect(throws: ContractError.self) { try tone.apply(to: &invalid, domain: .sRGB) }
    }

    @Test func cameraCodeRecoveryPrecedesLUTAndAppliesToEachMovieFrame() async throws {
        let root = rootURL
        defer { try? FileManager.default.removeItem(at: root) }
        let chart = try CameraTestFixtures.make(in: root)
        let photo = root.appending(path: "Log.png")
        try StillMedia.encode([0.95, 0.76, 0.38, 1, 0.05, 0.025, 0.0125, 1],
                              width: 2, height: 1, preset: .png).write(to: photo)
        let developed = try await CameraDevelopment.prepare(input: photo, route: .logPhoto, library: root,
            cube: chart.cube, profile: "Synthetic Log / Test gamut", recovery: tone)
        try await developed.verifyForImport()
        let rgb = try StillMedia.open(developed.url).rgba
        // The chart cube halves red. A pre-conversion shoulder uses the
        // original peak 0.95, not the converted peak 0.76.
        let knee: Float = 1 - 0.46 * 0.8
        let rolled = knee + (1 - knee) * (0.95 - knee) / (1 - knee + 0.95 - knee)
        #expect(abs(rgb[0] - rolled / 2) < 0.0001)
        #expect(rgb[4] > 0.025)
        let clock = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                   subdirectory: "Fixtures"))
        let original = try await VideoMedia.inspect(clock)
        for route in [CameraRoute.logVideo, .sdrVideo] {
            let result = try await CameraDevelopment.prepare(input: clock, route: route, library: root,
                cube: route.isLog ? chart.cube : nil, profile: route.isLog ? "Synthetic Log / Test gamut" : "",
                recovery: tone)
            try await result.verifyForImport()
            let movie = try #require(result.movie)
            #expect(movie.frameIndex.samples.map(\.length) == original.frameIndex.samples.map(\.length))
            #expect(movie.audio?.channels == original.audio?.channels)
            #expect(result.record.transform.recovery == tone)
            #expect((result.record.transform.cubeSHA256 == nil) == route.isSDR)
        }
    }

    @Test func rawAndSequenceShareFixedToneSettings() async throws {
        let root = rootURL
        defer { try? FileManager.default.removeItem(at: root) }
        let chart = try CameraTestFixtures.make(in: root)
        let photo = try await CameraDevelopment.prepare(input: chart.dng, route: .rawPhoto, library: root, recovery: tone)
        let movie = try await CameraDevelopment.prepare(input: chart.sequence, route: .rawVideo, library: root, recovery: tone)
        try await photo.verifyForImport()
        try await movie.verifyForImport()
        #expect(photo.record.transform.recovery == tone && movie.record.transform.recovery == tone)
        let reference = try StillMedia.open(photo.url)
        let source = try #require(movie.movie)
        let reader = try await VideoMedia.openFrameSource(source)
        let decoded = try #require(try reader.frame())
        for y in [32, 160, 288] {
            for x in [96, 352, 480] {
                let i = (y * reference.width + x) * 4
                let linear = powf((reference.rgba[i] + 0.055) / 1.055, 2.4)
                #expect(abs(powf(decoded.rgba[i], 2.4) - linear) < 0.02)
            }
        }
    }

    @MainActor @Test func sdrRecoverySurvivesProjectTransfer() async throws {
        _ = try await NativeCapabilities.current()
        let root = rootURL
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let original = root.appending(path: "Original.png")
        let pixel: [Float] = [0.94, 0.81, 0.45, 1]
        let pixels = Array(repeating: pixel, count: 1024).flatMap { $0 }
        try StillMedia.encode(pixels, width: 32, height: 32, preset: .png).write(to: original)
        let studio = Studio(root: root.appending(path: "Author"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let coordinator = try #require(studio.coordinator)
        await #expect(throws: ContractError.self) {
            try await CameraDevelopment.prepare(input: original, route: .sdrPhoto, library: root)
        }
        let still = try await CameraDevelopment.prepare(input: original, route: .sdrPhoto, library: studio.root, recovery: tone)
        try await still.verifyForImport()
        #expect(try StillMedia.open(still.url).rgba[0] < 0.94)
        let task = studio.startStillImport(still.url, expectedDigest: still.record.outputSHA256,
                                           development: try CanonicalJSON.encode(still.record))
        await task?.value
        let project = try #require(studio.project, Comment(rawValue: studio.error ?? "Missing project"))
        let clip = try #require(studio.clip)
        let copy = root.appending(path: "Replay.themegrade")
        _ = try coordinator.exportProjectBundle(projectID: project.id, to: copy, mediaPolicy: .includeSources)
        let recipient = try ProjectCoordinator(root: root.appending(path: "Recipient"))
        _ = try recipient.importBundle(from: copy)
        let asset = try recipient.asset(id: clip.sourceAssetID)
        let saved = try #require(try MatchInput(library: recipient, asset: asset).development)
        #expect(saved.transform.recovery == tone)
        #expect(saved.outputSHA256 == asset.sha256)
        #expect(try CanonicalJSON.encode(saved) == CanonicalJSON.encode(still.record))
        try recipient.verifyIntegrity()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_RICOH_DNG"] != nil,
                   "Needs a Ricoh camera file that can't be shared here."))
    func realRicohUseExtendedRangeBeforeWritingPNG16() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["THEMEGRADE_TEST_RICOH_DNG"])
        let root = rootURL
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try await CameraDevelopment.prepare(input: URL(fileURLWithPath: path), route: .rawPhoto,
                                                        library: root, recovery: tone)
        try await photo.verifyForImport()
        let record = photo.record
        #expect(record.transform.sensor?.model == "RICOH GR III")
        #expect(record.width == 6000 && record.height == 4000)
        #expect(record.transform.recovery == tone)
        // The unchanged default route has a separate exact golden hash.
        #expect(record.outputSHA256 != "04b0cc09fd62998744e013805a2d4203da782510c4e2d6c05c210be82a84a6e5")
        print("RICOH GR III · roll-off 80%, shadow lift 50% · \(record.outputSHA256)")
    }
}
