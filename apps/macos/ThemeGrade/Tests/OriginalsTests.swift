import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
@testable import ThemeGrade
@testable import ThemeGradeMedia
@testable import ThemeGradePersistence

/// Phone photos, moved originals and backups (N23).
@MainActor
struct OriginalsTests {
    /// A folder with a library and some phone photos.
    private struct Phone {
        let root: URL, library: URL, photos: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "Phone-" + UUID().uuidString, directoryHint: .isDirectory)
            library = root.appending(path: "Library", directoryHint: .isDirectory)
            photos = root.appending(path: "Photos", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        @MainActor func studio() throws -> Studio {
            Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        }

        func photo(_ name: String, width: Int = 320, height: Int = 240) throws -> URL {
            let url = photos.appending(path: name)
            try ConvertedPhotoTests.picture(.heic, width: width, height: height).write(to: url)
            return url
        }

        func size() throws -> Int64 {
            let files = FileManager.default.enumerator(at: library, includingPropertiesForKeys: [.fileSizeKey])
            return try (files?.allObjects as? [URL] ?? []).reduce(0) { try $0 + Int64($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        }
    }

    /// What a photo looks like when it is opened.
    private func pixels(_ studio: Studio, _ assetID: UUID? = nil) throws -> Data {
        let state = try #require(studio.coordinator)
        return try Studio.SourceLibrary(state).readStill(state.asset(id: try #require(assetID ?? studio.asset?.id))).floatData
    }

    /// Stores a photo the way ThemeGrade 0.2 did: as a 16-bit copy with a record of its original.
    private func storeOldCopy(of url: URL, in studio: Studio) throws -> (asset: UUID, pixels: Data) {
        let state = try #require(studio.coordinator), data = try Data(contentsOf: url)
        let photo = try #require(try StillMedia.convert(data, fileExtension: url.pathExtension)), copy = try photo.encoded()
        let file = url.deletingLastPathComponent().appending(path: "copy-\(UUID().uuidString).png")
        try copy.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        if studio.project == nil { studio.createProject("Old") }
        let project = try #require(studio.project)
        let input = StillAssetInput(url: file, width: photo.width, height: photo.height, profile: .sRGB, managed: true)
        let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
        _ = try state.importStill(projectID: project.id, expectedRevision: state.project(id: project.id).revision, asset: input, recipe: recipe)
        // The record that 0.2 added to the import manifest.
        let old = try state.asset(id: input.id), now = ProjectCoordinator.timestamp()
        var manifest = try #require(try state.jsonArtifact(old.probeDigest).objectValue)
        manifest["name"] = .string(url.lastPathComponent)
        manifest["camera_development"] = .object(["version": 1, "originalSHA256": .string(ContentDigest.sha256(data)),
                                                  "outputSHA256": .string(old.sha256), "transform": .object(["route": "phonePhoto"])])
        try state.db.transaction {
            let digest = try state.registerJSON(manifest, role: "import_manifest", at: now)
            try state.edge(digest, old.sha256, role: "managed_original")
            try state.db.script("DROP TRIGGER IF EXISTS source_assets_no_update; DROP TRIGGER IF EXISTS blob_edges_no_delete;")
            try state.db.execute("UPDATE source_assets SET probe_sha256=? WHERE id=?", [.text(digest), .uuid(input.id)])
            for row in try state.db.query("SELECT parent_sha256,role FROM blob_edges WHERE child_sha256=?", [.text(old.probeDigest)]) {
                try state.edge(row.text("parent_sha256"), digest, role: row.text("role"))
            }
            try state.db.execute("DELETE FROM blob_edges WHERE parent_sha256=?1 OR child_sha256=?1", [.text(old.probeDigest)])
        }
        try studio.refreshProject(choose: input.clipID)
        return (input.id, try StillMedia.open(copy).floatData)
    }

    // MARK: Phone photos (N23-T05)

    @Test func aPhonePhotoTakesLittleSpaceAndExportsTheSame() async throws {
        _ = try await NativeCapabilities.current()
        let phone = try Phone()
        defer { phone.remove() }
        let urls = try (1...3).map { try phone.photo("IMG_\($0).HEIC", width: 1600, height: 1200) }
        let studio = try phone.studio(), state = try #require(studio.coordinator)
        await studio.startStillImport(urls[0])?.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let before = try phone.size()
        for url in urls.dropFirst() { await studio.startStillImport(url)?.value }
        let added = try (phone.size() - before) / 2
        let copy = try #require(try StillMedia.convert(Data(contentsOf: urls[0]))).encoded()
        print("N23-T05: \(added) bytes of library for each photo; the stored copy was \(copy.count)")
        #expect(added < 1_000_000 && added < copy.count / 4)

        // The same grade on the stored copy and on the original gives the same file, to the last bit.
        let asset = try #require(studio.asset)
        let stored = phone.photos.appending(path: "Stored.png")
        try #require(try StillMedia.convert(Data(contentsOf: urls[2]))).encoded().write(to: stored)
        var files: [Data] = []
        for index in 0...1 {
            if index == 1 { await studio.startStillImport(stored)?.value }
            var recipe = try #require(studio.recipe)
            recipe.globalOps.exposureEV = 0.4
            recipe.globalOps.contrast = 1.2
            recipe.globalOps.saturation = 1.15
            studio.commit(recipe, label: "Look")
            let target = phone.root.appending(path: "Export \(index).png")
            studio.exportStill(.png, to: target)
            await studio.nativeExport?.task.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            files.append(try Data(contentsOf: target))
        }
        #expect(files[0] == files[1])
        #expect(asset.convertedPixels != nil && studio.asset?.convertedPixels == nil)
        try state.verifyIntegrity()
    }

    @Test func aPhotoThatConvertsDifferentlySaysSo() async throws {
        _ = try await NativeCapabilities.current()
        let phone = try Phone()
        defer { phone.remove() }
        let studio = try phone.studio(), state = try #require(studio.coordinator)
        await studio.startStillImport(try phone.photo("IMG.heic"))?.value
        let asset = try #require(studio.asset), library = Studio.SourceLibrary(state)
        #expect(try !library.readStill(asset).isConvertedDifferently && !library.readStillPreview(asset).isConvertedDifferently)
        // As if an update to macOS had changed the conversion.
        var manifest = try #require(try state.jsonArtifact(asset.probeDigest).objectValue)
        var record = try #require(manifest["camera_development"]?.objectValue)
        record["outputSHA256"] = .string(String(repeating: "0", count: 64))
        manifest["camera_development"] = .object(record)
        try state.db.transaction {
            let digest = try state.registerJSON(manifest, role: "import_manifest", at: ProjectCoordinator.timestamp())
            try state.db.script("DROP TRIGGER source_assets_no_update")
            try state.db.execute("UPDATE source_assets SET probe_sha256=? WHERE id=?", [.text(digest), .uuid(asset.id)])
        }
        let changed = try state.asset(id: asset.id)
        #expect(try library.readStill(changed).isConvertedDifferently && library.readStillPreview(changed).isConvertedDifferently)
    }

    @Test func anOldCopyGivesWayToItsOriginal() async throws {
        _ = try await NativeCapabilities.current()
        let phone = try Phone()
        defer { phone.remove() }
        let studio = try phone.studio(), state = try #require(studio.coordinator)
        let first = try phone.photo("IMG_1.HEIC", width: 800, height: 600), second = try phone.photo("IMG_2.HEIC")
        let old = try storeOldCopy(of: first, in: studio), other = try storeOldCopy(of: second, in: studio)
        #expect(try pixels(studio, old.asset) == old.pixels)
        #expect(try state.storedConversions().map(\.name) == ["IMG_1.HEIC", "IMG_2.HEIC"])
        let before = try phone.size(), copy = try #require(try state.storedConversions().first)

        // Only the original of the first one is in the folder.
        let folder = phone.root.appending(path: "From phone/2024", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let moved = folder.appending(path: "renamed.heic")
        try FileManager.default.moveItem(at: first, to: moved)
        let result = try Studio.SourceLibrary(state).useOriginals(in: folder.deletingLastPathComponent())
        #expect(result.replaced == 1 && result.kept.isEmpty && result.notFound == ["IMG_2.HEIC"])
        #expect(result.freedBytes == copy.copyBytes)
        #expect(try before - phone.size() > copy.copyBytes - 100_000)
        #expect(try state.storedConversions().map(\.name) == ["IMG_2.HEIC"])
        #expect(try pixels(studio, old.asset) == old.pixels && pixels(studio, other.asset) == other.pixels)
        #expect(try state.sourceURL(assetID: old.asset).lastPathComponent == "renamed.heic")
        try state.verifyIntegrity()

        // A bundle with originals still carries what the other Mac needs.
        let project = try #require(studio.project), bundle = phone.root.appending(path: "Trip.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)
        let elsewhere = phone.root.appending(path: "Elsewhere")
        let recipient = try ProjectCoordinator(root: elsewhere)
        #expect(try recipient.importBundle(from: bundle).linkedAssetIDs.isEmpty)
        let copyStudio = Studio(root: elsewhere, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(try pixels(copyStudio, old.asset) == old.pixels)

        // Moved once more, it is found again.
        try FileManager.default.moveItem(at: moved, to: phone.photos.appending(path: "IMG again.heic"))
        #expect(try state.missingOriginalNames() == ["IMG_1.HEIC"])
        #expect(try state.findOriginals(in: phone.photos) == OriginalSearch(found: ["IMG_1.HEIC"], missing: []))
        #expect(try pixels(studio, old.asset) == old.pixels)
    }

    @Test func aDifferentPhotoNeverReplacesACopy() throws {
        let phone = try Phone()
        defer { phone.remove() }
        let studio = try phone.studio(), state = try #require(studio.coordinator)
        let url = try phone.photo("IMG_1.HEIC")
        _ = try storeOldCopy(of: url, in: studio)
        let copy = try #require(try state.storedConversions().first), wrong = try phone.photo("IMG_9.HEIC")
        let right = try #require(try StillMedia.convert(Data(contentsOf: url)))
        #expect(throws: PersistenceError.self) { try state.replace(copy, withOriginal: wrong, rebuilt: right.encoded(), pixels: right.pixelsSHA256) }
        #expect(throws: PersistenceError.self) { try state.replace(copy, withOriginal: url, rebuilt: Data([1]), pixels: right.pixelsSHA256) }
        #expect(try state.storedConversions() == [copy])
        try state.verifyIntegrity()
    }

    // MARK: Moved originals

    @Test func movedOriginalsAreFoundInOneGo() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photos = try (1...6).map { try world.addPhoto(project, seed: $0) }
        let version = try world.state.clip(id: photos[2]).workingGradeID, before = try world.rendered(version), files = FileManager.default
        #expect(try world.state.missingOriginalNames().isEmpty)
        let archive = world.root.appending(path: "Archive/2024/June", directoryHint: .isDirectory)
        try files.createDirectory(at: archive, withIntermediateDirectories: true)
        for seed in 1...4 {
            try files.moveItem(at: world.originals.appending(path: "Photo \(seed).png"), to: archive.appending(path: "DSC_00\(seed).png"))
        }
        // The same size but other content, and one that is gone for good.
        try StillMedia.encode(LibraryWorld.pixels(99), width: LibraryWorld.width, height: LibraryWorld.height, preset: .png)
            .write(to: archive.appending(path: "Photo 5.png"))
        try files.removeItem(at: world.originals.appending(path: "Photo 5.png"))
        #expect(try world.state.missingOriginalNames().count == 5)
        let result = try world.state.findOriginals(in: world.root.appending(path: "Archive"))
        #expect(Set(result.found) == Set((1...4).map { "Photo \($0).png" }) && result.missing == ["Photo 5.png"])
        #expect(try world.state.missingOriginalNames() == ["Photo 5.png"])
        #expect(try world.rendered(version) == before)
        try world.state.verifyIntegrity()
    }

    // MARK: Backups

    @Test func aBackupPutsEverythingBack() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        for seed in 1...3 { try world.addPhoto(project, seed: seed, copied: true) }
        let before = try world.contents(), backup = world.root.appending(path: "Backups/Monday")
        try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try world.state.makeBackup(to: backup)
        #expect(throws: PersistenceError.self) { try world.state.makeBackup(to: backup) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.library.path).allSatisfy { !$0.hasPrefix(".backup-") })
        _ = try world.state.removeProject(projectID: project, expectedRevision: world.revision(project))
        _ = try world.state.purge(.everything)
        #expect(try world.contents() != before)

        try ProjectCoordinator.prepareRestoring(backup, to: world.library)
        let aside = world.root.appending(path: "Backups/Before")
        #expect(try ProjectCoordinator.finishRestoring(world.library, aside: aside))
        #expect(try !ProjectCoordinator.finishRestoring(world.library, aside: aside))
        try world.reopen()
        #expect(try world.contents() == before)
        try world.state.verifyIntegrity()
        // The library it replaced is still there.
        #expect(try ProjectCoordinator(root: aside).projects().isEmpty)
    }

    @Test func aDamagedOrForeignBackupChangesNothing() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        try world.addPhoto(project, seed: 1, copied: true)
        let backup = world.root.appending(path: "Backup")
        #expect(throws: PersistenceError.self) { try ProjectCoordinator.prepareRestoring(world.originals, to: world.library) }
        try world.state.makeBackup(to: backup)
        let files = try #require(FileManager.default.enumerator(at: backup.appending(path: "objects"), includingPropertiesForKeys: nil)?.allObjects as? [URL])
        let object = try #require(files.first { $0.lastPathComponent.count == 64 })
        try Data("broken".utf8).write(to: object)
        #expect(throws: PersistenceError.self) { try ProjectCoordinator.prepareRestoring(backup, to: world.library) }
        #expect(try !ProjectCoordinator.finishRestoring(world.library, aside: world.root.appending(path: "Aside")))
        try world.state.verifyIntegrity()
    }

    // MARK: Space

    @Test func eachProjectShowsWhatRemovingItWouldFree() throws {
        let world = try LibraryWorld(), big = try world.addProject("Big"), small = try world.addProject("Small")
        let photo = try world.addPhoto(big, seed: 1, copied: true)
        for seed in 2...6 { try world.addPhoto(big, seed: seed, copied: true) }
        try world.edit(photo) { $0.globalLUT = try world.storeLUT(5) }
        try world.addPhoto(small, seed: 7, copied: true)
        let spaces = try (world.state.space(ofProject: big), world.state.space(ofProject: small))
        #expect(spaces.0 > spaces.1 && spaces.1 > 0)
        #expect(try world.state.librarySpace() > spaces.0 + spaces.1)
        let contents = try world.contents()
        _ = try world.state.removeProject(projectID: big, expectedRevision: world.revision(big))
        #expect(try abs(world.state.purge(.everything).freedBytes - spaces.0) < 20_000)
        try world.state.restore([])
        #expect(try world.contents() != contents)
    }
}
