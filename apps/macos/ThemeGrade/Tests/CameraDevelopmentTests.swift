import CoreMedia
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
@testable import ThemeGrade

struct CameraDevelopmentTests {
    private let profile = "Synthetic Log / Test gamut"
    private let files = FileManager.default

    @Test func developFourRenditions() async throws {
        let destination = ProcessInfo.processInfo.environment["THEMEGRADE_CAMERA_MATRIX_DIR"]
        let root = destination.map { URL(fileURLWithPath: $0) } ?? files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { if destination == nil { try? files.removeItem(at: root) } }
        let fixtures = try CameraTestFixtures.make(in: root.appending(path: UUID().uuidString))
        let input = fixtures.cube.deletingLastPathComponent().appending(path: "Log.png")
        let pixels = [Float](repeating: 0.5, count: 256 * 128 * 4)
        var source = pixels
        for i in stride(from: 0, to: source.count, by: 4) {
            source[i] = Float((i / 4) % 256) / 255
            source[i + 1] = Float(i / 1024) / 127
            source[i + 3] = 1
        }
        try StillMedia.encode(source, width: 256, height: 128, preset: .png).write(to: input)
        let logStill = try await CameraDevelopment.prepare(input: input, route: .logPhoto, library: root,
                                                           cube: fixtures.cube, profile: profile)
        try await logStill.verifyForImport()
        let still = try StillMedia.open(logStill.url)
        #expect(!still.profileWasDeclared && still.width == 256 && still.height == 128)
        #expect(abs(still.rgba[1020] - 0.5) < 0.0001)
        #expect(abs(still.rgba[1022] - 0.5) < 0.0001)
        #expect(logStill.record.originalSHA256 == (try StillMedia.open(input)).sourceDigest)
        #expect(logStill.record.transform.cubeSHA256 == (try VideoMedia.sourceIdentity(fixtures.cube)).digest)
        let rawPhoto = try await CameraDevelopment.prepare(input: fixtures.dng, route: .rawPhoto, library: root)
        try await rawPhoto.verifyForImport()
        let photo = try StillMedia.open(rawPhoto.url)
        #expect(photo.width == 512 && photo.height == 384 && !photo.profileWasDeclared)
        #expect(photo.rgba[0] < photo.rgba[500 * 4])
        #expect(rawPhoto.record.transform.sensor?.model == "ThemeGrade Synthetic Chart")
        let rawVideo = try await CameraDevelopment.prepare(input: fixtures.sequence, route: .rawVideo, library: root, fps: 24)
        try await rawVideo.verifyForImport()
        let movie = try #require(rawVideo.movie)
        #expect(movie.frameIndex.samples.count == 3 && movie.audio == nil)
        #expect(movie.frameIndex.coverage.duration == CMTime(value: 3, timescale: 24))
        func readFrame(_ index: Int) async throws -> (pts: CMTime, rgba: [Float]) {
            let reader = try await VideoMedia.openFrameSource(movie, startingAt: movie.frameIndex.samples[index].time)
            return try #require(try reader.frame())
        }
        let sample = try await readFrame(0)
        let end = try await readFrame(2)
        #expect(sample.rgba[0] < end.rgba[0])
        // Compare independently encoded still/movie patches in display linear RGB.
        for y in [32, 96, 160, 224, 288, 352] {
            for c in 0..<3 {
                let i = (y * 512 + 96) * 4 + c
                let linear = powf((photo.rgba[i] + 0.055) / 1.055, 2.4)
                #expect(abs(powf(sample.rgba[i], 2.4) - linear) < 0.02)
            }
        }
        let rotated = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                     subdirectory: "Fixtures"))
        var inputs = [rotated]
        let audioURL = URL(fileURLWithPath: files.currentDirectoryPath).appending(path: ".build/video-fixtures/cfr-h264.mp4")
        if files.fileExists(atPath: audioURL.path) { inputs.append(audioURL) }
        var paths = ["logPhoto": logStill.url.path, "rawPhoto": rawPhoto.url.path, "rawVideo": rawVideo.url.path]
        var references = [String: String]()
        for input in inputs {
            let logVideo = try await CameraDevelopment.prepare(input: input, route: .logVideo, library: root,
                                                               cube: fixtures.cube, profile: profile)
            try await logVideo.verifyForImport()
            let original = try await VideoMedia.inspect(input)
            let developed = try #require(logVideo.movie)
            #expect(original.orientedWidth == developed.width && original.orientedHeight == developed.height)
            #expect(original.audio?.channels == developed.audio?.channels)
            #expect(original.frameIndex.samples.map(\.length) == developed.frameIndex.samples.map(\.length))
            if input == rotated { references["logVideo"] = logVideo.url.path }
            paths["logVideo"] = logVideo.url.path
        }
        if destination != nil {
            let alternate = fixtures.cube.deletingLastPathComponent().appending(path: "Alternate.png")
            for offset in stride(from: 0, to: source.count, by: 4) {
                source[offset + 2] = source[offset + 1] * 0.8
                source[offset + 1] = 0.2 + source[offset] * 0.6
            }
            try StillMedia.encode(source, width: 256, height: 128, preset: .png).write(to: alternate)
            references["logPhoto"] = try await CameraDevelopment.prepare(input: alternate, route: .logPhoto,
                library: root, cube: fixtures.cube, profile: profile).url.path
            references["rawPhoto"] = try await CameraDevelopment.prepare(input: fixtures.dng, route: .rawPhoto,
                library: root, exposure: 0.5).url.path
            references["rawVideo"] = try await CameraDevelopment.prepare(input: fixtures.sequence, route: .rawVideo,
                library: root, exposure: -0.5).url.path
            try CanonicalJSON.encode(references).write(to: root.appending(path: "references.json"), options: .atomic)
            try CanonicalJSON.encode(paths).write(to: root.appending(path: "matrix.json"), options: .atomic)
        }
    }

    @Test func rejectAmbiguousOrChangedMedia() async throws {
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let fixture = try CameraTestFixtures.make(in: root)
        let truncated = root.appending(path: "truncated.dng")
        try Data([73, 73, 42, 0, 8, 0, 0, 0]).write(to: truncated)
        #expect(throws: (any Error).self) { try CameraRawFrame.read(truncated, exposure: 0) }
        let image = root.appending(path: "image.png")
        try StillMedia.encode([1, 0, 0, 1], width: 1, height: 1, preset: .png).write(to: image)
        await #expect(throws: (any Error).self) {
            try await CameraDevelopment.prepare(input: image, route: .logPhoto, library: root, cube: fixture.cube)
        }
        await #expect(throws: (any Error).self) {
            try await CameraDevelopment.prepare(input: image, route: .rawPhoto, library: root)
        }
        let result = try await CameraDevelopment.prepare(input: image, route: .logPhoto, library: root,
                                                          cube: fixture.cube, profile: profile)
        await #expect(throws: (any Error).self) {
            try await CameraDevelopment.prepare(input: result.url, route: .logPhoto, library: root,
                                                 cube: fixture.cube, profile: self.profile)
        }
        try Data("invalid".utf8).write(to: fixture.cube)
        await #expect(throws: (any Error).self) { try await result.verifyForImport() }
        try Data().write(to: fixture.sequence.appending(path: "sound.wav"))
        #expect(throws: (any Error).self) { try CameraRawFrame.inputs(fixture.sequence, sequence: true, fps: 25) }
        try files.removeItem(at: fixture.sequence.appending(path: "sound.wav"))
        try files.removeItem(at: fixture.sequence.appending(path: "frame001.dng"))
        #expect(throws: (any Error).self) { try CameraRawFrame.inputs(fixture.sequence, sequence: true, fps: 25) }
        result.discardPreview()
        #expect(!files.fileExists(atPath: result.url.path) && files.fileExists(atPath: image.path))
    }
}
