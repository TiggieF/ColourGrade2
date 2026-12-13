import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct LUTExportRecoveryTests {
    enum PublishedChange: CaseIterable, Sendable {
        case unchanged, cancelledAfterRename, replacedFolder, changedCube, changedManifest, extraMember, linkedCube
    }

    enum BeforeRename: CaseIterable, Sendable {
        case interruption, interruptionWithCollision, collisionDuringRename
    }

    @Test(arguments: PublishedChange.allCases)
    func reopensOnlyThePublishedDirectoryAndExactMembers(change: PublishedChange) async throws {
        _ = try await NativeCapabilities.current()
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let files = FileManager.default
        var failReceipt = true
        var didRename = false
        var receiptFailed = false
        let studio = makeStudio(fixture) { point in
            if point == .afterLUTPublication { didRename = true }
            if point == .installedBlob, didRename, failReceipt {
                receiptFailed = true
                throw PersistenceError.diskFull
            }
        }
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project)
        let clip = try #require(studio.clip)
        studio.exportLUT(to: fixture.target)
        let ticket = try #require(studio.nativeExport?.ticket)
        let operation = try #require(studio.nativeExport?.task)
        await operation.value

        #expect(receiptFailed)
        #expect(try state.jobState(ticket) == .running)
        #expect(try state.jobOutput(ticket) == nil)
        #expect(!studio.status.hasPrefix("Exported "))
        let cube = fixture.target.appending(path: "grade.cube")
        let manifest = fixture.target.appending(path: "manifest.json")
        let cubeData = try Data(contentsOf: cube)
        let manifestData = try Data(contentsOf: manifest)
        let wire = try CanonicalJSON.decode(JSONValue.self, from: manifestData)
        #expect(wire["cube_sha256"] == .string(ContentDigest.sha256(cubeData)))
        _ = try CubeLUT.parse(cubeData, inputProfile: .sRGB, outputProfile: .sRGB)
        let staged = stagedURL(fixture, ticket)
        #expect(!files.fileExists(atPath: staged.path))

        switch change {
        case .unchanged: break
        case .cancelledAfterRename:
            failReceipt = false
            #expect(try state.cancelJob(ticket) == .cancelRequested)
        case .replacedFolder:
            let original = fixture.root.appending(path: "Retained")
            try files.moveItem(at: fixture.target, to: original)
            try files.copyItem(at: original, to: fixture.target)
        case .changedCube:
            try Data("Edited cube".utf8).write(to: cube)
        case .changedManifest:
            try Data("Edited manifest".utf8).write(to: manifest)
        case .extraMember:
            try Data("Unrelated".utf8).write(to: fixture.target.appending(path: "Notes.txt"))
        case .linkedCube:
            let linked = fixture.root.appending(path: "Linked.cube")
            try files.moveItem(at: cube, to: linked)
            try files.createSymbolicLink(at: cube, withDestinationURL: linked)
        }

        let expectedCube = try Data(contentsOf: cube)
        let expectedManifest = try Data(contentsOf: manifest)
        let expectedEntries = try files.contentsOfDirectory(atPath: fixture.target.path).sorted()
        // End the original session before simulating startup after a crash.
        _ = consume state
        _ = consume studio
        let reopened = try ProjectCoordinator(root: fixture.library)
        if change == .unchanged || change == .cancelledAfterRename {
            #expect(try reopened.jobState(ticket) == .succeeded)
            #expect(try reopened.jobOutput(ticket) == manifestData)
        } else {
            #expect(try reopened.jobState(ticket) == .interrupted)
            #expect(try reopened.jobOutput(ticket) == nil)
        }
        #expect(try reopened.recoverableVideoExports(projectID: project.id).isEmpty)
        #expect(try reopened.project(id: project.id) == project)
        #expect(try reopened.clip(id: clip.id) == clip)
        #expect(try Data(contentsOf: fixture.original) == fixture.sourceBytes)
        #expect(try Data(contentsOf: cube) == expectedCube)
        #expect(try Data(contentsOf: manifest) == expectedManifest)
        #expect(try files.contentsOfDirectory(atPath: fixture.target.path).sorted() == expectedEntries)
        try reopened.verifyIntegrity()
    }

    @Test(arguments: BeforeRename.allCases)
    func lossOfPublicationDiscardsOnlyThePrivateStage(condition: BeforeRename) async throws {
        _ = try await NativeCapabilities.current()
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let files = FileManager.default
        var interrupted = false
        let studio = makeStudio(fixture) { point in
            if point == .beforeLUTPublication {
                if condition != .interruption {
                    try files.createDirectory(at: fixture.target, withIntermediateDirectories: false)
                    try fixture.sourceBytes.write(to: fixture.target.appending(path: "Existing.png"))
                }
                if condition != .collisionDuringRename {
                    interrupted = true
                    throw PersistenceError.diskFull
                }
            }
            if point == .installedBlob, interrupted { throw PersistenceError.diskFull }
        }
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project)
        studio.exportLUT(to: fixture.target)
        let ticket = try #require(studio.nativeExport?.ticket)
        let operation = try #require(studio.nativeExport?.task)
        await operation.value
        #expect(interrupted == (condition != .collisionDuringRename))
        #expect(try state.jobState(ticket) == (interrupted ? .running : .failed))
        #expect(files.fileExists(atPath: stagedURL(fixture, ticket).path) == interrupted)

        _ = consume state
        _ = consume studio
        let reopened = try ProjectCoordinator(root: fixture.library)
        #expect(try reopened.jobState(ticket) == (interrupted ? .interrupted : .failed))
        #expect(try reopened.jobOutput(ticket) == nil)
        #expect(try reopened.recoverableVideoExports(projectID: project.id).isEmpty)
        #expect(!files.fileExists(atPath: stagedURL(fixture, ticket).path))
        if condition != .interruption {
            #expect(try files.contentsOfDirectory(atPath: fixture.target.path) == ["Existing.png"])
            #expect(try Data(contentsOf: fixture.target.appending(path: "Existing.png")) == fixture.sourceBytes)
        } else {
            #expect(!files.fileExists(atPath: fixture.target.path))
        }
        #expect(try Data(contentsOf: fixture.original) == fixture.sourceBytes)
        try reopened.verifyIntegrity()
    }

    @Test
    func partialWriteLeavesTheOriginalAndAnUnexpectedStageLinkIntact() async throws {
        _ = try await NativeCapabilities.current()
        let fixture = try makeFixture()
        let files = FileManager.default
        defer { try? files.removeItem(at: fixture.root) }
        let studio = makeStudio(fixture) { _ in }
        let state = try #require(studio.coordinator)
        studio.exportLUT(to: fixture.target)
        let ticket = try #require(studio.nativeExport?.ticket)
        let stage = stagedURL(fixture, ticket)
        let linkedManifest = stage.appending(path: "manifest.json")
        try files.createSymbolicLink(at: linkedManifest, withDestinationURL: fixture.original)
        let operation = try #require(studio.nativeExport?.task)
        await operation.value

        #expect(try state.jobState(ticket) == .failed)
        let reopened = try ProjectCoordinator(root: fixture.library)
        #expect(try reopened.jobState(ticket) == .failed)
        #expect(!files.fileExists(atPath: fixture.target.path))
        #expect(try files.contentsOfDirectory(atPath: stage.path) == ["manifest.json"])
        #expect(try files.destinationOfSymbolicLink(atPath: linkedManifest.path) == fixture.original.path)
        #expect(try Data(contentsOf: fixture.original) == fixture.sourceBytes)
        try reopened.verifyIntegrity()
    }

    @Test(arguments: [false, true])
    func exportWithoutReceiptFaultCompletesOrCancels(cancelBeforeRename: Bool) async throws {
        _ = try await NativeCapabilities.current()
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var cancel: (() throws -> Void)?
        let studio = makeStudio(fixture) { point in
            if point == .beforeLUTPublication { try cancel?() }
        }
        let state = try #require(studio.coordinator)
        studio.exportLUT(to: fixture.target)
        let ticket = try #require(studio.nativeExport?.ticket)
        if cancelBeforeRename {
            cancel = {
                let cancellation = try state.cancelJob(ticket)
                #expect(cancellation == .cancelRequested)
            }
        }
        let operation = try #require(studio.nativeExport?.task)
        await operation.value
        if cancelBeforeRename {
            #expect(try state.jobState(ticket) == .cancelled)
            #expect(!FileManager.default.fileExists(atPath: fixture.target.path))
        } else {
            #expect(try state.jobState(ticket) == .succeeded)
            #expect(try state.jobOutput(ticket) == Data(contentsOf: fixture.target.appending(path: "manifest.json")))
        }
        #expect(!FileManager.default.fileExists(atPath: stagedURL(fixture, ticket).path))
        try state.verifyIntegrity()
    }

    private struct Fixture {
        let root: URL
        let library: URL
        let original: URL
        let target: URL
        let sourceBytes: Data
    }

    private func makeFixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let original = root.appending(path: "Original.png")
        let bytes = try StillMedia.encode([0.1, 0.3, 0.5, 1, 0.2, 0.4, 0.6, 1], width: 2, height: 1, preset: .png)
        try bytes.write(to: original, options: .withoutOverwriting)
        // LUT names are folder names. A video-like suffix must not make the job a video retry.
        return Fixture(root: root, library: root.appending(path: "Library"), original: original,
                       target: root.appending(path: "LUT.mov"), sourceBytes: bytes)
    }

    private func makeStudio(_ fixture: Fixture, fault: @escaping (PersistenceCheckpoint) throws -> Void) -> Studio {
        let studio = Studio(root: fixture.library, persistenceFault: fault) { try ColorRenderer(backend: .cpu) }
        studio.importStill(fixture.original)
        return studio
    }

    private func stagedURL(_ fixture: Fixture, _ ticket: JobTicket) -> URL {
        fixture.root.appending(path: ".themegrade-lut-stage-" + ticket.attemptID.uuidString.lowercased())
    }
}
