import CoreMedia
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
@testable import ThemeGrade

struct CameraSafetyTests {
    private let profile = "Synthetic Log / Test gamut"
    private let files = FileManager.default
    private var temporaryLibrary: URL { files.temporaryDirectory.appending(path: UUID().uuidString) }

    @Test func preventRepeatedConversionAndConflictingGamut() async throws {
        let root = temporaryLibrary
        defer { try? files.removeItem(at: root) }
        let fixture = try CameraTestFixtures.make(in: root)
        let original = root.appending(path: "Original.png")
        try StillMedia.encode([0.8, 0.6, 0.3, 1], width: 1, height: 1, preset: .png).write(to: original)
        let developed = try await CameraDevelopment.prepare(input: original, route: .logPhoto, library: root,
                                                            cube: fixture.cube, profile: profile)
        try await developed.verifyForImport()
        let pixels = try StillMedia.open(developed.url).rgba
        #expect(abs(pixels[0] - 0.4) < 0.0001)
        let renamed = root.appending(path: "Another camera.png")
        try files.copyItem(at: developed.url, to: renamed)
        // Neither a renamed copy nor changing the active library should bypass a known development record.
        for (input, library) in [(renamed, root), (developed.url, root.appending(path: "Other library"))] {
            await #expect(throws: ContractError.self) {
                try await CameraDevelopment.prepare(input: input, route: .logPhoto, library: library,
                                                     cube: fixture.cube, profile: self.profile)
            }
        }
        let renamedCube = root.appending(path: "Unrelated name.cube")
        try files.copyItem(at: fixture.cube, to: renamedCube)
        await #expect(throws: ContractError.self) {
            try await CameraDevelopment.prepare(input: original, route: .logPhoto, library: root,
                                                 cube: renamedCube, profile: "V-Log / V-Gamut")
        }
        let archived = developed.url.deletingLastPathComponent().appending(path: "Technical.cube")
        try Data("replacement".utf8).write(to: archived)
        await #expect(throws: ContractError.self) { try await developed.verifyForImport() }
    }

    @Test func requireMatchingLogContainerRangeAndUnitDomain() async throws {
        let root = temporaryLibrary
        defer { try? files.removeItem(at: root) }
        let fixture = try CameraTestFixtures.make(in: root)
        let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr",
                                                    withExtension: "mov", subdirectory: "Fixtures"))
        let source = try await VideoMedia.inspect(movie)
        await #expect(throws: ContractError.self) {
            try await CameraDevelopment.prepare(input: movie, route: .logVideo, library: root,
                cube: fixture.cube, profile: self.profile, expectedFullRange: !source.fullRange)
        }
        let converted = try await CameraDevelopment.prepare(input: movie, route: .logVideo, library: root,
            cube: fixture.cube, profile: profile, expectedFullRange: source.fullRange)
        try await converted.verifyForImport()
        let table = try String(contentsOf: fixture.cube, encoding: .utf8)
        let limited = table.replacingOccurrences(of: "DOMAIN_MIN 0 0 0", with: "DOMAIN_MIN 0.0625 0.0625 0.0625")
        #expect(throws: ContractError.self) { try CameraTechnicalCube(Data(limited.utf8)) }
        #expect(throws: ContractError.self) {
            try CameraTechnicalCube(Data(table.utf8)).convert([0.5, 0.5, 0.5, 0.2], forVideo: false)
        }
    }

    @Test func rejectReducedLinearMissingAndMalformedSensorImages() throws {
        for bytes in [
            CameraTestFixtures.chart(index: 0, photometric: 34892),
            CameraTestFixtures.chart(index: 0, reduced: true),
            CameraTestFixtures.chart(index: 0, includeNeutral: false),
            CameraTestFixtures.chart(index: 0, frameRate: (24_000, 1_001)),
            CameraTestFixtures.chart(index: 0, frameRate: (24, 0)),
            CameraTestFixtures.chart(index: 0, frameRate: (-24, 1)),
            Data([73, 73, 42, 0, 255, 255, 255, 255, 0, 0])
        ] {
            #expect(throws: ContractError.self) { try CameraDNGMetadata(reading: bytes) }
        }
    }

    @Test func approveOrientedRawOnlyWithSameDecoderAndOriginal() async throws {
        let root = temporaryLibrary
        defer { try? files.removeItem(at: root) }
        let fixture = try CameraTestFixtures.make(in: root)
        try CameraTestFixtures.chart(index: 0, orientation: 6).write(to: fixture.dng)
        let developed = try await CameraDevelopment.prepare(input: fixture.dng, route: .rawPhoto,
                                                            library: root, exposure: 0.5)
        let record = developed.record
        #expect(record.width == 384 && record.height == 512)
        let sensor = try #require(record.transform.sensor)
        #expect(sensor.orientation == 6 && sensor.exposure == 0.5)
        #expect(sensor.mosaic?.bitDepth == 16 && sensor.mosaic?.cfaPattern == [0, 1, 1, 2])
        #expect(sensor.processing != nil && record.transform.decoderBuildSHA256?.count == 64)
        try await developed.verifyForImport()
        let current = try CameraRawFrame.read(fixture.dng, exposure: 0.5)
        var changed = try #require(try JSONSerialization.jsonObject(with: CanonicalJSON.encode(sensor)) as? [String: Any])
        changed["decoder"] = "different decoder"
        let incompatible = try JSONDecoder().decode(CameraRawSettings.self,
                                                     from: JSONSerialization.data(withJSONObject: changed))
        #expect(throws: ContractError.self) {
            try current.verify(settings: incompatible, width: record.width, height: record.height)
        }
        try CameraTestFixtures.chart(index: 1, orientation: 6).write(to: fixture.dng)
        await #expect(throws: ContractError.self) { try await developed.verifyForImport() }
        let offline = try StillMedia.open(developed.url)
        #expect(offline.sourceDigest == record.outputSHA256)
    }

    @Test func rejectCadenceAndCalibrationChangesWithoutPublishing() async throws {
        let root = temporaryLibrary
        defer { try? files.removeItem(at: root) }
        let fixture = try CameraTestFixtures.make(in: root)
        for i in 0...2 {
            try CameraTestFixtures.chart(index: i, frameRate: (25, 1))
                .write(to: fixture.sequence.appending(path: "frame00\(i).dng"))
        }
        await #expect(throws: ContractError.self) {
            try await CameraDevelopment.prepare(input: fixture.sequence, route: .rawVideo, library: root, fps: 24)
        }
        let valid = try await CameraDevelopment.prepare(input: fixture.sequence, route: .rawVideo, library: root, fps: 25)
        try await valid.verifyForImport()
        #expect(valid.record.transform.sensor?.mosaic?.frameRate == 25)
        try CameraTestFixtures.chart(index: 1, illuminant: 17, frameRate: (25, 1))
            .write(to: fixture.sequence.appending(path: "frame001.dng"))
        await #expect(throws: ContractError.self) { try await valid.verifyForImport() }
        valid.discardPreview()
        await #expect(throws: ContractError.self) {
            try await CameraDevelopment.prepare(input: fixture.sequence, route: .rawVideo, library: root, fps: 25)
        }
        #expect(try files.contentsOfDirectory(atPath: root.appending(path: "DevelopedMedia").path).isEmpty)
    }

    @Test func cancelAfterFirstFrameAndSeekFinishedSequenceOffline() async throws {
        let root = temporaryLibrary
        defer { try? files.removeItem(at: root) }
        let fixture = try CameraTestFixtures.make(in: root)
        let cancelled = Task {
            try await CameraDevelopment.prepare(input: fixture.sequence, route: .rawVideo, library: root, fps: 24) { done, count in
                #expect(done == 1 && count == 3)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(try files.contentsOfDirectory(atPath: root.appending(path: "DevelopedMedia").path).isEmpty)
        let complete = try await CameraDevelopment.prepare(input: fixture.sequence, route: .rawVideo, library: root, fps: 24)
        try await complete.verifyForImport()
        let movie = try #require(complete.movie)
        let sequential = try await VideoMedia.openFrameSource(movie)
        var frames = [[Float]]()
        for point in movie.frameIndex.samples {
            let frame = try #require(try sequential.frame())
            #expect(frame.pts == point.time)
            frames.append(frame.rgba)
        }
        try files.moveItem(at: fixture.sequence, to: root.appending(path: "Offline"))
        let reopened = try await VideoMedia.inspect(complete.url)
        #expect(reopened.sha256 == complete.record.outputSHA256)
        for index in [2, 0, 1, 2] {
            let time = reopened.frameIndex.samples[index].time
            let random = try await VideoMedia.openFrameSource(reopened, startingAt: time)
            let frame = try #require(try random.frame())
            #expect(frame.pts == time)
            #expect(frame.rgba.elementsEqual(frames[index]))
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_RICOH_DNG"] != nil,
                   "Needs a Ricoh camera file that can't be shared here."))
    func verifyRicohSensorSubimageAndPreviousRendition() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["THEMEGRADE_TEST_RICOH_DNG"])
        let original = URL(fileURLWithPath: path)
        let root = temporaryLibrary
        defer { try? files.removeItem(at: root) }
        let result = try await CameraDevelopment.prepare(input: original, route: .rawPhoto, library: root)
        try await result.verifyForImport()
        let record = result.record
        let sensor = try #require(record.transform.sensor)
        #expect(sensor.model == "RICOH GR III")
        #expect(sensor.mosaic?.bitDepth == 14 && sensor.mosaic?.sensorWidth == 6112 && sensor.mosaic?.sensorHeight == 4064)
        #expect(sensor.processing?.iso == 100 && sensor.processing?.aperture == 5)
        #expect(record.width == 6000 && record.height == 4000)
        // This opt-in run compares the exact archived sample and local decoder build.
        #expect(record.originalSHA256 == "05513ee72f7cac4165534c9f64995412084f414a033c80c473c79fd94154292e")
        #expect(record.outputSHA256 == "04b0cc09fd62998744e013805a2d4203da782510c4e2d6c05c210be82a84a6e5")
    }
}
