import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct StillExportRecoveryTests {
    enum PublishedFileChange: Sendable, CaseIterable {
        case unchanged, replacementWithSameBytes, editedInPlace, cancelledAfterRename
    }

    @Test(arguments: PublishedFileChange.allCases)
    func reopenAfterReceiptWriteFailureRequiresPublishedIdentityAndDigest(change: PublishedFileChange) async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let original = root.appending(path: "Original.png")
        let target = root.appending(path: "Export.png")
        let source = try writeOriginal(to: original)
        var receiptWriteFailed = false
        var rejectReceiptWrite = true
        let studio = Studio(root: library, persistenceFault: { point in
            if point == .installedBlob && rejectReceiptWrite && FileManager.default.fileExists(atPath: target.path) {
                receiptWriteFailed = true
                throw PersistenceError.diskFull
            }
        }) { try ColorRenderer(backend: .cpu) }
        studio.importStill(original)
        studio.edit { $0.exposureEV = 1 }
        studio.commitDraft(label: "Exposure +1 EV")
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project, Comment(rawValue: studio.error ?? "Import established no project."))
        let clip = try #require(studio.clip)
        let recipe = try #require(studio.recipe)
        let sourceBinding = try #require(studio.asset)
        var staged: URL?
        studio.exportStill(.png, to: target) { staged = $0 }
        let ticket = try #require(studio.nativeExport?.ticket)
        let operation = try #require(studio.nativeExport?.task)
        await operation.value

        #expect(receiptWriteFailed)
        #expect(try state.jobState(ticket) == .running)
        #expect(try state.jobOutput(ticket) == nil)
        #expect(!studio.status.hasPrefix("Exported "))
        let stagedURL = try #require(staged)
        let output = try StillMedia.open(target)
        let receipt = try CanonicalJSON.encode(JSONValue.object([
            "output_sha256": .string(output.sourceDigest), "preset_id": .string(StillExportPreset.png.rawValue)
        ]))
        #expect(output.width == 2 && output.height == 1)
        #expect(output.sourceDigest != ContentDigest.sha256(source))

        let files = FileManager.default
        let savedBytes = try Data(contentsOf: target)
        let finalBytes: Data
        switch change {
        case .unchanged:
            finalBytes = savedBytes
        case .cancelledAfterRename:
            rejectReceiptWrite = false
            #expect(try state.cancelJob(ticket) == .cancelRequested)
            finalBytes = savedBytes
        case .replacementWithSameBytes:
            // Keep the renamed inode live so the replacement cannot reuse it.
            try files.moveItem(at: target, to: root.appending(path: "Moved.png"))
            try savedBytes.write(to: target, options: .withoutOverwriting)
            finalBytes = savedBytes
        case .editedInPlace:
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            try handle.write(contentsOf: Data([0]))
            finalBytes = Data([0]) + savedBytes.dropFirst()
        }

        // End the original session before simulating startup after a crash.
        _ = consume state
        _ = consume studio
        let reopened = try ProjectCoordinator(root: library)
        if change == .unchanged || change == .cancelledAfterRename {
            #expect(try reopened.jobState(ticket) == .succeeded)
            #expect(try reopened.jobOutput(ticket) == receipt)
        } else {
            #expect(try reopened.jobState(ticket) == .interrupted)
            #expect(try reopened.jobOutput(ticket) == nil)
        }
        #expect(try reopened.recoverableVideoExports(projectID: project.id).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: stagedURL.deletingLastPathComponent().path))
        #expect(try reopened.project(id: project.id) == project)
        #expect(try reopened.clip(id: clip.id) == clip)
        #expect(try reopened.recipe(gradeID: clip.workingGradeID) == recipe)
        #expect(try reopened.sourceData(assetID: sourceBinding.id) == source)
        #expect(try Data(contentsOf: original) == source)
        #expect(try Data(contentsOf: target) == finalBytes)
        try reopened.verifyIntegrity()
    }

    @Test(arguments: [false, true])
    func reopenBeforeRenameRemovesStagingWithoutCompletingTheJob(linkAtDestination: Bool) async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let original = root.appending(path: "Original.png")
        let target = root.appending(path: "Export.jpg")
        let source = try writeOriginal(to: original)
        var staged: URL?
        var stagedBytes: Data?
        var interruptedBeforeRename = false
        let studio = Studio(root: library, persistenceFault: { point in
            if point == .beforeStillPublication {
                let stagedURL = try #require(staged)
                // Even the same staged inode and digest cannot prove that rename succeeded.
                if linkAtDestination { try files.linkItem(at: stagedURL, to: target) }
                interruptedBeforeRename = true
                throw PersistenceError.diskFull
            }
            if point == .installedBlob && interruptedBeforeRename { throw PersistenceError.diskFull }
        }) { try ColorRenderer(backend: .cpu) }
        studio.importStill(original)
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project, Comment(rawValue: studio.error ?? "Import established no project."))
        studio.exportStill(.jpeg, to: target) { output in
            staged = output
            stagedBytes = try Data(contentsOf: output)
        }
        let ticket = try #require(studio.nativeExport?.ticket)
        let operation = try #require(studio.nativeExport?.task)
        await operation.value

        #expect(interruptedBeforeRename)
        #expect(try state.jobState(ticket) == .running)
        #expect(try state.jobOutput(ticket) == nil)
        #expect(!studio.status.hasPrefix("Exported "))
        let stagedURL = try #require(staged)
        #expect(files.fileExists(atPath: stagedURL.path))

        _ = consume state
        _ = consume studio
        let reopened = try ProjectCoordinator(root: library)
        #expect(try reopened.jobState(ticket) == .interrupted)
        #expect(try reopened.jobOutput(ticket) == nil)
        #expect(try reopened.recoverableVideoExports(projectID: project.id).isEmpty)
        #expect(!files.fileExists(atPath: stagedURL.deletingLastPathComponent().path))
        #expect(try Data(contentsOf: original) == source)
        #expect(try reopened.project(id: project.id) == project)
        if linkAtDestination {
            #expect(try Data(contentsOf: target) == stagedBytes)
        } else {
            #expect(!files.fileExists(atPath: target.path))
        }
        try reopened.verifyIntegrity()
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func writeOriginal(to url: URL) throws -> Data {
        let bytes = try StillMedia.encode([0.1, 0.3, 0.5, 1, 0.2, 0.4, 0.6, 1], width: 2, height: 1, preset: .png)
        try bytes.write(to: url, options: .withoutOverwriting)
        return bytes
    }
}
