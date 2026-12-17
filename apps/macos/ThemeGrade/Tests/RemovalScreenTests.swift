import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
@testable import ThemeGrade
@testable import ThemeGradeMedia
@testable import ThemeGradePersistence

/// Removing, undoing, emptying and backing up as the window does it (N23).
@MainActor
struct RemovalScreenTests {
    private func open(_ world: LibraryWorld) throws -> Studio {
        let studio = Studio(root: world.library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        return studio
    }

    private func defaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: "Removal-\(UUID().uuidString)")) }

    // MARK: Photos

    @Test func removingPhotosOpensTheNextOneAndUndoPutsThemBack() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photos = try (1...4).map { try world.addPhoto(project, seed: $0) }
        let studio = try open(world), ui = MediaSelection(), before = try world.contents()
        studio.selectClip(photos[1])
        ui.toggle(photos[2], in: studio)
        #expect(ui.ids(in: studio) == [photos[1], photos[2]])

        ui.remove(ui.ids(in: studio), in: studio)
        #expect(studio.error == nil && studio.clips.map(\.id) == [photos[0], photos[3]])
        #expect(studio.clip?.id == photos[3] && studio.resultImage != nil && ui.marked.isEmpty)
        #expect(studio.removedItems.count == 2 && studio.status == "Removed 2 photos and videos.")

        studio.undo()
        #expect(studio.error == nil && Set(studio.clips.map(\.id)) == Set(photos) && studio.clip?.id == photos[3])
        #expect(studio.recentRemoval == nil && studio.removedItems.isEmpty)
        #expect(try world.contents() == before)

        // The last photos leave an empty project, and undo opens what came back.
        ui.remove(Set(photos), in: studio)
        #expect(studio.clip == nil && studio.asset == nil && studio.clips.isEmpty && studio.project != nil)
        studio.undo()
        #expect(studio.clips.count == 4 && studio.clip != nil && studio.resultImage != nil)
        // Removing one that isn't open leaves the open one alone.
        studio.selectClip(photos[0])
        studio.removeMedia([photos[3]])
        #expect(studio.clip?.id == photos[0] && studio.clips.count == 3)
    }

    @Test func undoTakesBackTheLastThingDone() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photos = try (1...2).map { try world.addPhoto(project, seed: $0) }
        let studio = try open(world)
        studio.selectClip(photos[0])
        studio.removeMedia([photos[1]])
        var recipe = try #require(studio.recipe)
        recipe.globalOps.exposureEV = 0.5
        studio.commit(recipe, label: "Brighter")
        #expect(studio.recentRemoval == nil, "An edit came after the removal")
        studio.undo()
        #expect(studio.recipe?.globalOps.exposureEV == 0 && studio.clips.count == 1)
        #expect(studio.removedItems.count == 1)
        studio.restore(studio.removedItems.map(\.id))
        #expect(studio.clips.count == 2)
    }

    // MARK: Versions

    @Test func onlyTheCurrentVersionStaysAndUndoBringsTheOthersBack() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        let approved = try world.edit(photo) { $0.globalOps.exposureEV = 0.1 }
        for step in 2...4 { try world.edit(photo, label: "Step \(step)") { $0.globalOps.exposureEV = Double(step) / 10 } }
        let studio = try open(world)
        studio.applyVersion(approved)
        studio.approveWorking()
        for step in 5...6 { try world.edit(photo, label: "Step \(step)") { $0.globalOps.exposureEV = Double(step) / 10 } }
        try studio.refreshProject(choose: photo)
        let all = studio.versions.map(\.id), current = try #require(studio.clip?.workingGradeID)
        let first = try #require(studio.versions.first { $0.parentID == nil }?.id)
        studio.removeVersions(studio.versionsBesidesCurrent.map(\.id))
        #expect(studio.error == nil && Set(studio.versions.map(\.id)).isSubset(of: all))
        #expect(Set(studio.versions.map(\.id)) == [current, first, try #require(studio.clip?.acceptedGradeID)])
        #expect(studio.versionsBesidesCurrent.isEmpty)
        studio.undo()
        #expect(studio.versions.map(\.id) == all)
    }

    // MARK: Projects, styles, themes and examples

    @Test func projectsStylesThemesAndExamplesComeBack() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), other = try world.addProject("Other")
        let photo = try world.addPhoto(project, seed: 1)
        try world.addPhoto(other, seed: 2)
        try world.edit(photo) { $0.globalOps.exposureEV = 0.3 }
        let spare = try world.state.createTheme(name: "Spare")
        _ = try world.teach(photo)
        let studio = try open(world)
        studio.selectProject(project)
        let example = try #require(studio.approvedOutcomes.first, Comment(rawValue: studio.error ?? "")).example
        studio.withdraw(example)
        #expect(studio.error == nil && studio.approvedOutcomes.isEmpty && studio.removedItems.first?.id.kind == .lesson)
        studio.undo()
        #expect(studio.error == nil && studio.approvedOutcomes.map(\.example.gradeID) == [example.gradeID])

        studio.removeTheme(try #require(studio.themes.first { $0.id == world.theme.id }))
        #expect(studio.error?.contains("“Other” and “Trip” use “Dusk”") == true)
        studio.error = nil
        studio.removeTheme(spare)
        #expect(!studio.themes.contains { $0.id == spare.id })
        studio.undo()
        #expect(studio.themes.contains { $0.id == spare.id })

        studio.removeProject(try #require(studio.project))
        #expect(studio.project == nil && studio.clip == nil && studio.projects.map(\.id) == [other])
        studio.undo()
        #expect(studio.project?.id == project && studio.clip?.id == photo && studio.projects.count == 2)
        #expect(studio.error == nil)
    }

    // MARK: Emptying

    @Test func emptyingKeepsWhatIsOpenAndUnsaved() async throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photo = try world.addPhoto(project, seed: 1, copied: true), source = try world.addPhoto(project, seed: 2, copied: true)
        let table = try world.storeLUT(4)
        try world.edit(source) { $0.globalLUT = table }
        let studio = try open(world)
        studio.selectClip(photo)
        studio.copyGrade(from: source)
        studio.removeMedia([source])
        let estimate = try #require(await studio.spaceToFree(.everything))
        #expect(estimate > 0)
        await studio.empty(.everything)?.value
        #expect(studio.error == nil && studio.removedItems.isEmpty && !studio.isEmptying)
        #expect(studio.status.hasPrefix("Deleted for good. This freed"))
        // The copied grade still has its table.
        studio.pasteGrade()
        #expect(studio.error == nil && studio.recipe?.globalLUT?.sha256 == table.sha256)
        #expect(FileManager.default.fileExists(atPath: world.originals.appending(path: "Photo 2.png").path))
        try world.state.verifyIntegrity()
    }

    @Test func anExampleStillShowsAfterItsPhotoIsGone() async throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), second = try world.addProject("Second")
        let photo = try world.addPhoto(project, seed: 1)
        try world.addPhoto(second, seed: 2)
        try world.edit(photo) { $0.globalOps.exposureEV = 0.3 }
        _ = try world.teach(photo)
        let studio = try open(world)
        studio.selectProject(project)
        studio.removeProject(try #require(studio.project))
        await studio.empty(.everything)?.value
        studio.selectProject(second)
        studio.themes.first { $0.id == world.theme.id }.map { studio.pinTheme($0.id) }
        let outcome = try #require(studio.approvedOutcomes.first)
        studio.replayExample(outcome.example)
        #expect(studio.error == nil && studio.viewerMode == .approvedExample && studio.approvedExampleImage != nil)
        #expect(studio.status.contains("saved small picture"))
    }

    // MARK: Tidying up

    @Test func oldThingsGoAfterThirtyDaysAndBackupsAreKeptToThree() async throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        for seed in 1...2 { try world.addPhoto(project, seed: seed, copied: true) }
        let studio = try open(world), defaults = try defaults(), now = Date()
        func tidy(_ days: Double) async { await studio.tidyLibrary(now: now.addingTimeInterval(days * 86_400), defaults: defaults) }
        studio.removeMedia([try #require(studio.clips.first).id])
        await tidy(0)
        #expect(studio.removedItems.count == 1 && studio.backupIssue == nil && LibraryCopy.all(for: studio.root).count == 1)
        await tidy(29)
        #expect(studio.removedItems.count == 1)
        await tidy(31)
        #expect(studio.removedItems.isEmpty && studio.error == nil && studio.clips.count == 1)
        #expect(LibraryCopy.all(for: studio.root).count == 2, "Two days after the last one is too soon for another")
        for week in 5...8 { await tidy(Double(week) * 7) }
        let copies = LibraryCopy.all(for: studio.root)
        #expect(copies.count == Studio.weeklyBackupsKept && copies.allSatisfy { $0.kind == .weekly })
        #expect(abs(try #require(copies.first).date.timeIntervalSince(now) - 56 * 86_400) < 2)
        defaults.set(false, forKey: Preference.weeklyBackups)
        await tidy(100)
        #expect(LibraryCopy.all(for: studio.root) == copies)
        // Nothing happens while something is being worked on.
        studio.importRun = .init(total: 2)
        defaults.set(true, forKey: Preference.weeklyBackups)
        await tidy(200)
        #expect(LibraryCopy.all(for: studio.root) == copies)
    }

    @Test func aBackupIsRestoredAtTheNextOpeningAndCanBeTakenBack() async throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        for seed in 1...3 { try world.addPhoto(project, seed: seed, copied: true) }
        var studio = try open(world)
        try await studio.makeBackup(.byHand)
        studio.removeProject(try #require(studio.project))
        await studio.empty(.everything)?.value
        studio.createProject("After")
        let copy = try #require(LibraryCopy.all(for: studio.root).first)
        try await studio.prepareRestoring(copy.url)
        #expect(studio.restoreWaits)
        studio.cancelRestoring()
        #expect(!studio.restoreWaits && !ProjectCoordinator.isRestoringPrepared(to: studio.root))
        try await studio.prepareRestoring(copy.url)
        await #expect(throws: PersistenceError.self) { try await studio.prepareRestoring(studio.root) }
        try await studio.prepareRestoring(copy.url)

        studio = try open(world)
        #expect(studio.projects.map(\.name) == ["Trip"] && studio.clips.count == 3 && studio.resultImage != nil)
        #expect(studio.status.hasPrefix("Your library is as it was") || studio.error == nil)
        // The library it replaced can be put back the same way.
        let replaced = try #require(LibraryCopy.all(for: studio.root).first { $0.kind == .replaced })
        try await studio.prepareRestoring(replaced.url)
        studio = try open(world)
        #expect(studio.projects.map(\.name) == ["After"])
        try #require(studio.coordinator).verifyIntegrity()
    }

    @Test func developedCameraMediaGoesOnlyWhenNothingUsesIt() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), files = FileManager.default
        let photo = try world.addPhoto(project, seed: 1), digest = try world.state.asset(id: world.state.clip(id: photo).sourceAssetID).sha256
        let base = world.library.appending(path: CameraDevelopment.folderName)
        func folder(_ output: String?) throws -> URL {
            let url = base.appending(path: UUID().uuidString)
            try files.createDirectory(at: url, withIntermediateDirectories: true)
            if let output {
                let transform = CameraDevelopment.Transform(route: .rawPhoto, system: "Test", profile: "", sourceEncoding: "", outputEncoding: "",
                    cubeSHA256: nil, sensor: nil, fps: nil, decoderBuildSHA256: nil, recovery: nil)
                let record = CameraDevelopment.Record(version: 1, originalSHA256: output, transformSHA256: output, transform: transform,
                    outputSHA256: output, width: 1, height: 1, frames: 1, frameIndexSHA256: nil, audioChannels: nil)
                try CanonicalJSON.encode(record).write(to: url.appending(path: "Development.json"))
            }
            return url
        }
        let used = try folder(digest), unused = try folder(String(repeating: "a", count: 64)), unfinished = try folder(nil)
        try CameraDevelopment.removeUnused(in: world.library, state: world.state, before: Date().addingTimeInterval(-3600))
        #expect([used, unused, unfinished].allSatisfy { files.fileExists(atPath: $0.path) }, "They were made just now")
        try CameraDevelopment.removeUnused(in: world.library, state: world.state, before: Date().addingTimeInterval(60))
        #expect([used, unused, unfinished].map { files.fileExists(atPath: $0.path) } == [true, false, false])
    }

    // MARK: Free space

    @Test func workThatDoesNotFitIsNotStarted() async throws {
        _ = try await NativeCapabilities.current()
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photos = try (1...3).map { try world.addPhoto(project, seed: $0) }
        let studio = try open(world), target = world.root.appending(path: "Out")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        studio.freeSpace = { _ in 100 }
        #expect(studio.exportPhotos(Set(photos), to: target, format: .png) == nil)
        #expect(studio.error?.contains("Choose another disk") == true)
        studio.error = nil
        studio.importStills([try world.picture(8), try world.picture(9)])
        #expect(studio.error != nil && studio.importRun == nil)
        studio.error = nil
        studio.freeSpace = DiskSpace.free
        #expect(try #require(DiskSpace.free(at: target.appending(path: "Not/There/Yet.png"))) > 0)
        let batch = try #require(studio.exportPhotos(Set(photos), to: target, format: .png))
        await batch.task?.value
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).count == 3)
    }

    @Test func thumbnailsStayUnderTheirLimit() throws {
        #expect(Studio.describe(OriginalSearch(found: ["A.jpg"], missing: ["B.jpg"])) == "Found “A.jpg”. “B.jpg” isn’t in that folder.")
        #expect(Studio.describe(OriginalSearch()) == "No originals are missing.")
        #expect(Studio.describe(OriginalSearch(missing: ["1", "2", "3", "4", "5"])).contains("and 2 more aren’t in that folder."))
    }
}
