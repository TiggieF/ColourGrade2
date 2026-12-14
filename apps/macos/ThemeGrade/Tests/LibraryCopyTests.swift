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

    @Test func reopeningABundleThatIsAlreadyHereSaysSoInPlainWords() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.createProject("Bundled")
        await studio.startStillImport(try photo("Photo.png", in: root), copyIntoLibrary: true)?.value
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project, Comment(rawValue: studio.error ?? "Import failed"))
        let bundle = root.appending(path: "Bundled.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)

        let same = try state.importBundle(from: bundle)
        #expect(Studio.bundleOpenStatus(same, alreadyHere: true) == "This project is already in the library. Nothing changed.")
        #expect(Studio.bundleOpenStatus(same, alreadyHere: false) == "Project opened.")

        let clip = try #require(studio.clip)
        var recipe = try state.recipe(gradeID: clip.workingGradeID)
        recipe.globalOps.contrast = 1.2
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                                        clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: recipe, label: "Later edit")
        let revision = try state.project(id: project.id).revision
        do {
            _ = try state.importBundle(from: bundle)
            Issue.record("An older copy of a project that is already here must be refused")
        } catch {
            let shown = Studio.bundleOpenIssue(error)
            #expect((shown as? BundleOpenIssue).map { if case .differentVersionHere = $0 { true } else { false } } == true)
            #expect(shown.localizedDescription.contains("already in this library"))
            #expect(!shown.localizedDescription.contains("BUNDLE_ID_COLLISION"))
        }
        #expect(try state.project(id: project.id).revision == revision)

        #expect(Studio.bundleProjectID(at: bundle) == project.id)
        let current = try state.project(id: project.id)
        _ = try state.removeProject(projectID: project.id, expectedRevision: current.revision)
        do {
            _ = try state.importBundle(from: bundle)
            Issue.record("A bundle of a removed project must be refused")
        } catch {
            let removed = try state.removedProjects().first { $0.id == Studio.bundleProjectID(at: bundle) }
            let shown = Studio.bundleOpenIssue(error, removedName: removed?.name)
            #expect(shown.localizedDescription.hasPrefix("“Bundled” was removed from this library"))
        }

        let plain = PersistenceError.invalid("Choose a .themegrade file on this Mac.")
        #expect(Studio.bundleOpenIssue(plain).localizedDescription == "Choose a .themegrade file on this Mac.")
        let damaged = Studio.bundleOpenIssue(PersistenceError.corrupt("Bundle manifest or entity checksum mismatch"))
        #expect(damaged.localizedDescription.hasPrefix("Nothing was opened."))
        #expect(Studio.bundleOpenIssue(PersistenceError.diskFull).localizedDescription == PersistenceError.diskFull.localizedDescription)
    }
}
