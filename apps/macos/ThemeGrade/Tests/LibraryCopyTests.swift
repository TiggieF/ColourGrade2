import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// The sample lives inside the app, which every update replaces, so it is copied into the library.
@MainActor
struct LibraryCopyTests {
    private func photo(_ name: String, in root: URL) throws -> URL {
        var pixels = [Float]()
        for i in 0..<(24 * 16) { pixels += [0.3, Float(i % 24) / 24, 0.6, 1] }
        let url = root.appending(path: name)
        try StillMedia.encode(pixels, width: 24, height: 16, preset: .png).write(to: url)
        return url
    }

    @Test func aCopiedPhotoAndReferenceStillOpenAfterTheirFilesAreGone() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let outside = root.appending(path: "App", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.createProject("Copied")
        let source = try photo("Photo.png", in: outside)
        let look = try photo("Look.png", in: outside)

        await studio.startStillImport(source, copyIntoLibrary: true)?.value
        await studio.startStillImport(look, asReference: true, copyIntoLibrary: true)?.value
        try #require(studio.clip != nil && studio.primaryReference != nil, Comment(rawValue: studio.error ?? "Import failed"))
        let asset = try #require(studio.asset)
        try FileManager.default.removeItem(at: outside)

        let state = try #require(studio.coordinator)
        let bytes = try state.sourceData(assetID: asset.id)
        #expect(ContentDigest.sha256(bytes) == asset.sha256)
        #expect(try state.sourceURL(assetID: asset.id).path.hasPrefix(root.appending(path: "Library").path))
    }

    @Test func aLinkedPhotoNeedsItsFileAndSaysSoPlainly() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let outside = root.appending(path: "Elsewhere", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        await studio.startStillImport(try photo("Linked.png", in: outside))?.value
        let asset = try #require(studio.asset, Comment(rawValue: studio.error ?? "Import failed"))
        try FileManager.default.removeItem(at: outside)

        let state = try #require(studio.coordinator)
        #expect(throws: PersistenceError.self) { try state.sourceData(assetID: asset.id) }
        do { _ = try state.sourceData(assetID: asset.id) } catch {
            #expect(error.localizedDescription.contains("Can’t find the original of Linked.png"))
            #expect(!error.localizedDescription.contains("SHA-256"))
        }
    }
}
