import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeMasks
@testable import ThemeGrade
@testable import ThemeGradePersistence

/// Anything that can be added can be removed, put back, and deleted for good without harming the rest (N23).
@Suite(.serialized) struct RemovalTests {
    // MARK: One of each (N23-T01)

    @Test func aPhotoCanBeRemovedPutBackAndDeletedForGood() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let stays = try world.addPhoto(project, seed: 1, copied: true), goes = try world.addPhoto(project, seed: 2, copied: true)
        let lut = try world.storeLUT(2)
        try world.edit(goes) { $0.globalLUT = lut }
        try world.addArea(goes)
        try world.tryPreviews(goes, keep: 1)
        try world.recordTask(goes)
        let before = try world.contents()

        _ = try world.state.removeClips(projectID: project, expectedRevision: world.revision(project), clipIDs: [goes])
        #expect(try world.state.clips(projectID: project).map(\.id) == [stays])
        #expect(throws: PersistenceError.self) { try world.state.clip(id: goes) }
        try world.reopen()
        let item = try #require(try world.state.removedItems().first)
        #expect(try world.state.removedItems().count == 1)
        #expect(item.id == .init(.clip, goes) && item.name == "Photo 2.png" && item.origin == "Trip" && item.mediaKind == .still)

        try world.state.restore([item.id])
        #expect(try world.contents() == before && world.state.removedItems().isEmpty)

        _ = try world.state.removeClips(projectID: project, expectedRevision: world.revision(project), clipIDs: [goes])
        let copy = try world.state.asset(id: try world.state.retainedClipBinding(goes).sourceAssetID).sha256
        let expected = try world.state.purgeEstimate(.everything)
        #expect(try world.state.removedItems().map(\.id) == [item.id])
        let result = try world.state.purge(.everything)
        #expect(result == expected && result.deleted == [item.id] && result.partlyKept.isEmpty && result.freedBytes > 17 * 17 * 17 * 12)
        #expect(throws: PersistenceError.self) { try world.state.artifact(digest: copy) }
        #expect(throws: PersistenceError.self) { try world.state.artifact(digest: lut.sha256) }
        #expect(try world.state.removedItems().isEmpty && world.filesMatchRecords())
        try world.reopen()
        try world.state.verifyIntegrity()
        #expect(try world.contents().photos.keys.elementsEqual([stays]))
    }

    @Test func aVersionCanBeRemovedPutBackAndDeletedForGood() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        let first = try world.edit(photo) { $0.globalOps.exposureEV = 0.1 }
        let lut = try world.storeLUT(3)
        let second = try world.edit(photo) { $0.globalLUT = lut }
        let third = try world.edit(photo) { $0.globalLUT = nil; $0.globalOps.exposureEV = 0.3 }
        let original = try #require(try world.state.grades(clipID: photo).last?.id)
        let before = try world.contents()
        #expect(throws: PersistenceError.self) { try world.state.removeVersions(clipID: photo, gradeIDs: [third]) }
        #expect(throws: PersistenceError.self) { try world.state.removeVersions(clipID: photo, gradeIDs: [original]) }

        try world.state.removeVersions(clipID: photo, gradeIDs: [second])
        try world.reopen()
        #expect(try world.state.grades(clipID: photo).map(\.id) == [third, first, original])
        #expect(try world.state.removedItems().map(\.origin) == ["Photo 1.png"])
        // Undo goes past it.
        _ = try world.state.undoGrade(projectID: project, expectedRevision: world.revision(project), clipID: photo)
        #expect(try world.state.clip(id: photo).workingGradeID == first)
        _ = try world.state.redoGrade(projectID: project, expectedRevision: world.revision(project), clipID: photo)
        #expect(try world.state.clip(id: photo).workingGradeID == third)
        try world.state.restore([.init(.version, second)])
        #expect(try world.contents() == before)

        // Keep Only the Current Version.
        try world.state.removeVersions(clipID: photo, gradeIDs: [first, second])
        #expect(try world.state.purge(.everything).deleted == [.init(.version, first), .init(.version, second)])
        #expect(throws: PersistenceError.self) { try world.state.artifact(digest: lut.sha256) }
        #expect(try world.state.grades(clipID: photo).map(\.id) == [third, original])
        #expect(try world.state.grade(id: third).parentID == original)
        #expect(try world.contents().versions[third] == before.versions[third])
        _ = try world.state.undoGrade(projectID: project, expectedRevision: world.revision(project), clipID: photo)
        #expect(try world.state.clip(id: photo).workingGradeID == original)
        try world.state.verifyIntegrity()
    }

    @Test func previewsThatWereNotKeptStayTogetherWhenTheirStartGoes() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        let start = try world.edit(photo) { $0.globalOps.exposureEV = 0.1 }
        let tried = try world.tryPreviews(photo, keep: 0)
        #expect(try world.state.neverCurrentCandidates(clipID: photo) == Set(tried.dropFirst()))
        try world.state.removeVersions(clipID: photo, gradeIDs: [start, tried[1]])
        _ = try world.state.purge(.everything)
        #expect(try world.state.neverCurrentCandidates(clipID: photo) == [tried[2]])
        try world.state.verifyIntegrity()
    }

    @Test func aVersionThatProtectedColoursAreMeasuredAgainstStaysBehindThem() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        let start = try world.edit(photo) { $0.globalOps.exposureEV = 0.2 }
        try world.protect(photo)
        let current = try world.edit(photo) { $0.globalOps.exposureEV = -0.4 }
        let before = try world.rendered(current)
        try world.state.removeVersions(clipID: photo, gradeIDs: [start])
        #expect(try world.state.purge(.everything).partlyKept == [.init(.version, start)])
        #expect(try world.state.removedItems().isEmpty && !world.state.grades(clipID: photo).map(\.id).contains(start))
        #expect(try world.rendered(current) == before)
        try world.state.verifyIntegrity()
        // Without the protected colours nothing needs it, so the next time it goes.
        try world.unprotect(photo)
        let free = try world.edit(photo) { $0.globalOps.exposureEV = 0.5 }
        let older = try world.state.grades(clipID: photo).filter { $0.id != free && $0.parentID != nil }.map(\.id)
        try world.state.removeVersions(clipID: photo, gradeIDs: older)
        #expect(try world.state.purge(.everything).deleted.contains(.init(.version, start)))
        try world.state.verifyIntegrity()
    }

    @Test func aProjectCanBeRemovedPutBackAndDeletedForGood() throws {
        let world = try LibraryWorld(), stays = try world.addProject("Stays"), goes = try world.addProject("Goes")
        let shared = try world.storeLUT(4)
        for project in [stays, goes] { try world.edit(try world.addPhoto(project, seed: 1, copied: true)) { $0.globalLUT = shared } }
        let early = try world.addPhoto(goes, seed: 2, copied: true)
        _ = try world.state.removeClips(projectID: goes, expectedRevision: world.revision(goes), clipIDs: [early])
        let before = try world.contents()
        _ = try world.state.removeProject(projectID: goes, expectedRevision: world.revision(goes))
        try world.reopen()
        // The photo that was removed earlier comes back to the list with its project.
        #expect(try world.state.removedItems().map(\.id) == [.init(.project, goes)])
        try world.state.restore([.init(.project, goes)])
        #expect(try world.contents() == before && world.state.removedItems().map(\.id) == [.init(.clip, early)])

        _ = try world.state.removeProject(projectID: goes, expectedRevision: world.revision(goes))
        #expect(try world.state.purge(.everything).deleted == [.init(.project, goes), .init(.clip, early)])
        _ = try world.state.artifact(digest: shared.sha256)
        #expect(try world.contents().photos.count == 1 && world.filesMatchRecords())
        #expect(try world.state.db.query("SELECT 1 FROM project_events WHERE project_id=?", [.uuid(goes)]).isEmpty)
        try world.state.verifyIntegrity()
    }

    @Test func aStyleCanBeRemovedPutBackAndDeletedForGood() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        let used = try world.saveStyle("Film", strength: 1), unused = try world.saveStyle("Haze", strength: 2)
        try world.edit(photo) { $0.globalLUT = LUTReference(sha256: used.lutSHA256, size: 17, strength: 1) }
        for style in [used, unused] { try world.state.removeStyle(id: style.id) }
        try world.saveStyle("film", strength: 3)
        try world.reopen()
        #expect(Set(try world.state.removedItems().map(\.name)) == ["Film", "Haze"])
        try world.state.restore([.init(.style, used.id)])
        #expect(Set(try world.state.styles().map(\.name)) == ["film", "Film 2"])
        try world.state.removeStyle(id: used.id)
        #expect(try world.state.purge(.everything).deleted == [.init(.style, used.id), .init(.style, unused.id)])
        // The photo that uses it keeps its colours.
        _ = try world.state.artifact(digest: used.lutSHA256)
        #expect(throws: PersistenceError.self) { try world.state.artifact(digest: unused.lutSHA256) }
        try world.state.verifyIntegrity()
    }

    @Test func aTaughtExampleCanBeWithdrawnPutBackAndDeletedForGood() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photos = try (1...2).map { try world.addPhoto(project, seed: $0) }
        for photo in photos { try world.edit(photo) { $0.globalOps.contrast = 1.1 } }
        let lessons = try photos.map(world.teach)
        func examples() throws -> [ApprovedExampleRecord] {
            try world.state.approvedExamples(themeID: world.theme.id, versionID: world.state.theme(id: world.theme.id).currentVersionID)
        }
        let goes = try #require(try examples().first { try world.state.grade(id: $0.gradeID).clipID == photos[1] })
        try world.withdraw(lessons[1])
        try world.reopen()
        let item = try #require(try world.state.removedItems().first)
        #expect(item.id == .init(.lesson, lessons[1]) && item.name == "Photo 2.png" && item.origin == "Dusk")
        try world.state.restore([item.id])
        #expect(try examples().count == 2)
        try world.withdraw(lessons[1])
        #expect(try world.state.purge(.everything).deleted == [item.id])
        #expect(try examples().count == 1)
        for digest in [goes.sourcePreviewDigest, goes.resultPreviewDigest] {
            #expect(throws: PersistenceError.self) { try world.state.artifact(digest: digest) }
        }
        // The photo was only taught from, so it stays as it was, approval included.
        #expect(try world.contents().photos.count == 2 && world.state.clip(id: photos[1]).acceptedGradeID == goes.gradeID)
        try world.state.verifyIntegrity()
        try world.teach(photos[1])
        #expect(try examples().count == 2)
    }

    @Test func aThemeCanBeRemovedPutBackAndDeletedForGood() throws {
        let world = try LibraryWorld(), other = try world.state.createTheme(name: "Dawn")
        let project = try world.addProject("Trip", theme: other.id), photo = try world.addPhoto(project, seed: 1)
        try world.edit(photo) { $0.globalOps.contrast = 1.2 }
        try world.teach(photo)
        let example = try #require(try world.state.approvedExamples(projectID: project).first)
        #expect(throws: PersistenceError.self) { try world.state.removeTheme(id: other.id) }
        _ = try world.state.pinTheme(projectID: project, expectedRevision: world.revision(project), themeID: world.theme.id,
                                     themeVersionID: world.theme.currentVersionID)
        try world.state.removeTheme(id: other.id)
        try world.reopen()
        #expect(try world.state.themes().map(\.name) == ["Dusk"] && world.state.removedItems().map(\.name) == ["Dawn"])
        try world.state.restore([.init(.theme, other.id)])
        #expect(try world.state.themes().count == 2)
        try world.state.removeTheme(id: other.id)
        // The photo's older versions still name the theme, so its name stays. What it was taught goes.
        let before = try world.contents()
        #expect(try world.state.purge(.everything).partlyKept == [.init(.theme, other.id)])
        #expect(throws: PersistenceError.self) { try world.state.artifact(digest: example.resultPreviewDigest) }
        #expect(try world.state.themes().count == 1 && world.contents() == before)
        _ = try world.state.removeProject(projectID: project, expectedRevision: world.revision(project))
        #expect(try world.state.purge(.everything).deleted == [.init(.theme, other.id), .init(.project, project)])
        try world.state.verifyIntegrity()
    }

    // MARK: What has to stay

    @Test func aThemeKeepsWhatItLearnedFromAPhotoThatIsGone() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1, copied: true)
        let lut = try world.storeLUT(5)
        for step in 1...4 { try world.edit(photo) { $0.globalOps.exposureEV = Double(step) / 10 } }
        try world.addArea(photo)
        let taught = try world.edit(photo) { $0.globalLUT = lut }
        let lesson = try world.teach(photo), before = try world.contents().examples
        for step in 1...4 { try world.edit(photo) { $0.globalOps.exposureEV = Double(step) / 5 } }
        let copy = try world.state.asset(id: try world.state.clip(id: photo).sourceAssetID).sha256
        _ = try world.state.removeProject(projectID: project, expectedRevision: world.revision(project))
        #expect(try world.state.purge(.everything).partlyKept == [.init(.project, project)])
        #expect(try world.contents().examples == before && world.state.removedItems().isEmpty)
        // Only the version it was taught from is left of the photo, without its original.
        #expect(try world.state.db.query("SELECT id FROM grade_versions").map { try $0.id("id") } == [taught])
        #expect(throws: PersistenceError.self) { try world.state.artifact(digest: copy) }
        _ = try world.state.previewLocalGrade(gradeID: taught)
        try world.state.verifyIntegrity()
        // The theme can still be shared, also with originals.
        let version = try world.state.theme(id: world.theme.id).currentVersionID
        for policy in BundleMediaPolicy.allCases {
            let bundle = world.root.appending(path: "\(policy).themegrade")
            _ = try world.state.exportThemeBundle(themeID: world.theme.id, versionID: version, to: bundle, mediaPolicy: policy)
            let other = try ProjectCoordinator(root: world.root.appending(path: "Other \(policy)"))
            #expect(try other.importThemeBundle(from: bundle).exampleCount == 1)
            try other.verifyIntegrity()
        }
        // Once the theme forgets it, the rest goes too.
        try world.withdraw(lesson)
        #expect(try world.state.purge(.everything).deleted == [.init(.lesson, lesson), .init(.project, project)])
        #expect(try world.state.db.query("SELECT id FROM grade_versions").isEmpty && world.filesMatchRecords())
        try world.state.verifyIntegrity()
    }

    @Test func goingBackToAnOlderThemeVersionTakesItsExamplesOutOfTheList() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        try world.edit(photo) { $0.globalOps.contrast = 1.1 }
        let lesson = try world.teach(photo), taught = try world.state.theme(id: world.theme.id).currentVersionID
        try world.withdraw(lesson)
        let current = try world.state.theme(id: world.theme.id).currentVersionID
        _ = try world.state.rollbackTheme(themeID: world.theme.id, expectedVersionID: current, targetVersionID: taught)
        #expect(try world.state.removedItems().isEmpty)
        _ = try world.state.purge(.everything)
        #expect(try world.state.approvedExamples(themeID: world.theme.id, versionID: taught).count == 1)
    }

    @Test func aSharedProjectLeavesOutWhatWasRemoved() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photos = try (1...3).map { try world.addPhoto(project, seed: $0, copied: true) }
        for photo in photos { try world.addArea(photo) }
        let middle = try world.edit(photos[0]) { $0.globalOps.exposureEV = 0.2 }
        try world.edit(photos[0]) { $0.globalOps.exposureEV = 0.3 }
        try world.teach(photos[2])
        try world.state.removeVersions(clipID: photos[0], gradeIDs: [middle])
        _ = try world.state.removeClips(projectID: project, expectedRevision: world.revision(project), clipIDs: [photos[1], photos[2]])
        let shown = try world.contents()
        for emptied in [false, true] {
            if emptied { _ = try world.state.purge(.everything) }
            for policy in BundleMediaPolicy.allCases {
                let bundle = world.root.appending(path: "\(policy) \(emptied).themegrade")
                _ = try world.state.exportProjectBundle(projectID: project, to: bundle, mediaPolicy: policy)
                let text = try String(contentsOf: bundle.appending(path: "entities.json"), encoding: .utf8)
                #expect(!text.contains(photos[1].uuidString.lowercased()) && !text.contains(middle.uuidString.lowercased()))
                let other = try ProjectCoordinator(root: world.root.appending(path: "Other \(policy) \(emptied)"))
                _ = try other.importBundle(from: bundle)
                try other.verifyIntegrity()
                #expect(try other.clips(projectID: project).map(\.id) == [photos[0]] && other.removedItems().isEmpty)
                #expect(try other.grades(clipID: photos[0]).map(\.id) == world.state.grades(clipID: photos[0]).map(\.id))
                if policy == .includeSources { #expect(try world.contents(of: other) == shown) }
                // The photo that only came along as the theme's example goes with the project, not into the list.
                _ = try other.purge(.everything)
                #expect(try other.clips(projectID: project).count == 1)
                try other.verifyIntegrity()
            }
        }
    }

    @Test func earlierReferencesAndUnusedAreasGoOnceTheyAreADayOld() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1, copied: true)
        for seed in [11, 12, 13] { try world.chooseReferences(project, seeds: [seed, 1]) }
        let current = try world.addArea(photo, from: 0.4)
        let saved = try world.state.recipe(gradeID: current).localLayers[0].maskRevisionDigest
        // A line that was dragged and let go three times, without a version that uses it.
        let clip = try world.state.clip(id: photo), size = try MaskRasterSize(width: LibraryWorld.width, height: LibraryWorld.height)
        let dragged = try [0.5, 0.6, 0.7].map { edge in
            let area = PhotoArea(kind: .line, start: MaskPoint(x: 0.5, y: 0), end: MaskPoint(x: 0.5, y: edge))
            return try world.state.savePhotoArea(projectID: project, expectedRevision: world.revision(project), clipID: clip.id, label: "Sky",
                                                 area: area, plane: area.plane(size: size)).maskRevisionDigest
        }
        let before = try world.contents()
        #expect(try world.state.purge(.everything).freedBytes == 0)
        #expect(try world.state.photoArea(clipID: photo, maskRevisionDigest: dragged[0]) != nil)
        let expected = try world.state.purgeEstimate(.everything, keeping: [dragged[2]], rest: 0)
        #expect(try world.filesMatchRecords())
        let result = try world.state.purge(.everything, keeping: [dragged[2]], rest: 0)
        #expect(result == expected && result.freedBytes > 0)
        #expect(try world.state.photoArea(clipID: photo, maskRevisionDigest: dragged[0]) == nil)
        for digest in [saved, dragged[2]] { #expect(try world.state.photoArea(clipID: photo, maskRevisionDigest: digest) != nil) }
        #expect(try world.state.db.query("SELECT id FROM reference_selection_versions").count == 1)
        #expect(try world.state.referenceAssets(projectID: project).count == 2 && world.contents() == before)
        #expect(throws: PersistenceError.self) { try world.state.artifact(digest: ContentDigest.sha256(Data(contentsOf: world.picture(11)))) }
        #expect(try world.state.purge(.everything, keeping: [dragged[2]], rest: 0).freedBytes == 0)
        try world.reopen()
        try world.state.verifyIntegrity()
        let bundle = world.root.appending(path: "Shared.themegrade"), other = try ProjectCoordinator(root: world.root.appending(path: "Other"))
        _ = try world.state.exportProjectBundle(projectID: project, to: bundle, mediaPolicy: .includeSources)
        _ = try other.importBundle(from: bundle)
        #expect(try world.contents(of: other).references == before.references)
    }

    @Test func nothingIsDeletedWhileSomethingIsRunning() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        _ = try world.state.removeClips(projectID: project, expectedRevision: world.revision(project), clipIDs: [photo])
        let task = try world.state.beginJob(projectID: project, expectedRevision: world.revision(project), method: "analysis.probe", input: Data("{}".utf8))
        #expect(throws: PersistenceError.self) { try world.state.purge(.everything) }
        _ = try world.state.finishJob(task, output: Data("done".utf8))
        #expect(try world.state.purge(.everything).deleted.count == 1)
    }

    @Test func anUnsavedLookKeepsItsTable() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip"), photo = try world.addPhoto(project, seed: 1)
        let lut = try world.storeLUT(6)
        let version = try world.edit(photo) { $0.globalLUT = lut }
        try world.edit(photo) { $0.globalLUT = nil }
        try world.state.removeVersions(clipID: photo, gradeIDs: [version])
        _ = try world.state.purge(.everything, keeping: [lut.sha256])
        try world.edit(photo) { $0.globalLUT = lut }
        try world.state.verifyIntegrity()
    }

    @Test func onlyWhatIsOldEnoughGoesByItself() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        let photos = try (1...2).map { try world.addPhoto(project, seed: $0) }
        _ = try world.state.removeClips(projectID: project, expectedRevision: world.revision(project), clipIDs: photos)
        let month = ProjectCoordinator.timestamp(Date().addingTimeInterval(-31 * 86_400))
        try world.state.db.execute("UPDATE removals SET removed_at=? WHERE item_id=?", [.text(month), .uuid(photos[0])])
        let due = Date().addingTimeInterval(-Double(RemovedItem.daysKept) * 86_400)
        #expect(try world.state.purge(.removed(before: due)).deleted == [.init(.clip, photos[0])])
        #expect(try world.state.removedItems().map(\.id) == [.init(.clip, photos[1])])
        #expect(try world.state.purge(.items([.init(.clip, photos[1])])).deleted == [.init(.clip, photos[1])])
    }

    @Test func anOlderLibraryListsWhatWasRemovedBefore() throws {
        let world = try LibraryWorld(), stays = try world.addProject("Stays"), goes = try world.addProject("Goes")
        let photo = try world.addPhoto(stays, seed: 1, copied: true)
        try world.addPhoto(goes, seed: 2, copied: true)
        try world.edit(photo) { $0.globalOps.contrast = 1.1 }
        let lesson = try world.teach(photo), style = try world.saveStyle("Film", strength: 1)
        try world.withdraw(lesson)
        try world.state.removeStyle(id: style.id)
        _ = try world.state.removeProject(projectID: goes, expectedRevision: world.revision(goes))
        let before = try world.contents()
        try world.state.db.script("""
            DROP TABLE removals; DROP TABLE purge_permit; DROP TABLE blob_sweeps; DROP TABLE converted_originals;
            DROP INDEX events_by_project; DROP INDEX edges_by_child;
            PRAGMA user_version=4;
            """)
        try world.reopen()
        #expect(try Set(world.state.removedItems().map(\.id)) == [.init(.project, goes), .init(.style, style.id), .init(.lesson, lesson)])
        // The thirty days start with the update.
        #expect(try world.state.removedItems().allSatisfy { abs($0.removedAt.timeIntervalSinceNow) < 60 })
        #expect(try world.contents() == before)
        #expect(try world.state.purge(.everything).deleted.count == 3 && world.contents() == before)
        try world.state.verifyIntegrity()
    }

    // MARK: The space comes back (N23-T02)

    @Test func emptyingGivesBackTheSpaceOfFortyPhotos() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        try world.reopen()
        let empty = try world.size(), facts = try { try (1...40).forEach { _ = try world.picture($0) }; return try world.originalFacts() }()
        let photos = try (1...40).map { try world.addPhoto(project, seed: $0, copied: true) }
        for (index, photo) in photos.enumerated() {
            let lut = try world.storeLUT(Double(index) / 4 + 0.5)
            try world.edit(photo) { $0.globalLUT = lut }
            try world.tryPreviews(photo, keep: 0)
            try world.addArea(photo)
            try world.recordTask(photo)
        }
        let full = try world.size()
        _ = try world.state.removeClips(projectID: project, expectedRevision: world.revision(project), clipIDs: photos)
        let result = try world.state.purge(.everything)
        let after = try world.size()
        print("N23-T02 empty \(empty) full \(full) after \(after) freed \(result.freedBytes)")
        #expect(full > empty + 2_000_000 && after < empty + 1_048_576)
        #expect(result.deleted.count == 40)
        // N23-T06: the person's own files are exactly as they were.
        #expect(try world.originalFacts() == facts)
        try world.reopen()
        try world.state.verifyIntegrity()
    }

    // MARK: Stopping half way (N23-T04)

    @Test func stoppingAtAnyStepOfEmptyingLosesNothing() throws {
        struct Stopped: Error {}
        for (step, checkpoint) in [(1, PersistenceCheckpoint.beforePurgeCommit), (1, .afterPurgeCommit), (1, .afterSweptFile), (7, .afterSweptFile)] {
            nonisolated(unsafe) var armed = false, seen = 0
            let world = try LibraryWorld { point in
                guard armed, point == checkpoint else { return }
                seen += 1
                if seen == step { throw Stopped() }
            }
            let project = try world.addProject("Trip")
            let photos = try (1...2).map { try world.addPhoto(project, seed: $0, copied: true) }
            for photo in photos {
                let lut = try world.storeLUT(photo == photos[0] ? 1 : 2)
                try world.edit(photo) { $0.globalLUT = lut }
                try world.addArea(photo)
            }
            _ = try world.state.removeClips(projectID: project, expectedRevision: world.revision(project), clipIDs: [photos[1]])
            let before = try world.contents()
            armed = true
            #expect(throws: Stopped.self) { try world.state.purge(.everything) }
            armed = false
            try world.reopen()
            try world.state.verifyIntegrity()
            #expect(try world.contents() == before && world.filesMatchRecords())
            let waiting = try world.state.removedItems().map(\.id)
            #expect(waiting == (checkpoint == .beforePurgeCommit ? [.init(.clip, photos[1])] : []))
            if !waiting.isEmpty {
                try world.state.restore(waiting)
                #expect(try world.contents().photos.count == 2)
            }
        }
    }

    @Test func leftoverFilesAreRemovedOnlyWhenOldAndUnknown() throws {
        let world = try LibraryWorld(), project = try world.addProject("Trip")
        try world.addPhoto(project, seed: 1, copied: true)
        let stray = Data("stray".utf8), digest = try world.state.store.put(stray)
        #expect(try world.state.removeStrayFiles() == 0)
        let url = try world.state.store.objectURL(digest)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * 86_400)], ofItemAtPath: url.path)
        #expect(try world.state.removeStrayFiles() == 5 && world.filesMatchRecords())
        try world.state.verifyIntegrity()
    }

    // MARK: Anything in any order (N23-T03)

    @Test func randomSequencesNeverChangeWhatIsLeft() throws {
        let wanted = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_REMOVAL_SEQUENCES"].flatMap(Int.init) ?? 25
        var counts: [String: Int] = [:]
        for seed in 0..<wanted {
            var dice = Dice(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 1)
            let world = try LibraryWorld()
            var projects = [try world.addProject("One"), try world.addProject("Two")], steps: [String] = []
            for project in projects { try world.addPhoto(project, seed: Int.random(in: 1...4, using: &dice), copied: true) }
            do {
                for _ in 0..<Int.random(in: 10...30, using: &dice) {
                    let action = try step(world, &projects, &dice)
                    steps.append(action)
                    counts[action, default: 0] += 1
                }
                let last = try world.contents()
                _ = try world.state.purge(.everything, rest: 0)
                #expect(try world.contents() == last, "seed \(seed): \(steps.joined(separator: ", "))")
                try world.reopen()
                try world.state.verifyIntegrity()
                #expect(try world.contents() == last && world.filesMatchRecords(), "seed \(seed): \(steps.joined(separator: ", "))")
            } catch {
                Issue.record("seed \(seed): \(error) after \(steps.joined(separator: ", "))")
            }
        }
        print("N23-T03 \(wanted) sequences: \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }

    /// One random action. Removing, restoring and emptying check that everything else is untouched.
    private func step(_ world: LibraryWorld, _ projects: inout [UUID], _ dice: inout Dice) throws -> String {
        let live = try world.state.projects().map(\.id)
        let photos = try live.flatMap { try world.state.clips(projectID: $0).map(\.id) }
        guard let photo = photos.randomElement(using: &dice) else {
            let project = try live.randomElement(using: &dice) ?? world.addProject("Again")
            try world.addPhoto(project, seed: Int.random(in: 1...4, using: &dice), copied: Bool.random(using: &dice))
            return "add"
        }
        let recipe = try world.state.recipe(gradeID: world.state.clip(id: photo).workingGradeID)
        // An action that isn't possible just now becomes a new version.
        func again() throws -> String {
            let value = Double.random(in: -0.5...0.5, using: &dice)
            try world.edit(photo) { $0.globalOps.contrast = 1 + value / 5 }
            return "grade"
        }
        switch Int.random(in: 0..<21, using: &dice) {
        case 0, 1:
            try world.addPhoto(live.randomElement(using: &dice)!, seed: Int.random(in: 1...4, using: &dice), copied: Bool.random(using: &dice))
            return "add"
        case 2, 3:
            let value = Double(Int.random(in: -5...5, using: &dice)) / 10
            try world.edit(photo) { $0.globalOps.exposureEV = value }
            return "grade"
        case 4:
            let lut = try world.storeLUT(Double(Int.random(in: 1...3, using: &dice)))
            try world.edit(photo) { $0.globalLUT = lut }
            return "LUT"
        case 5, 6:
            guard recipe.localLayers.count < 3 else { return try again() }
            let edge = Double(Int.random(in: 3...9, using: &dice)) / 10
            do { try world.addArea(photo, from: edge) } catch let error as AppearanceLockError {
                // The app refuses a change where colours are protected, and leaves the grade as it was.
                guard case .localChange = error, !recipe.appearanceLocks.isEmpty else { throw error }
                return "refused"
            }
            return "area"
        case 7:
            if recipe.appearanceLocks.isEmpty { try world.protect(photo) } else { try world.unprotect(photo) }
            return recipe.appearanceLocks.isEmpty ? "protect" : "unprotect"
        case 8:
            try world.tryPreviews(photo, keep: [nil, 0, 1].randomElement(using: &dice)!)
            return "previews"
        case 9:
            try world.teach(photo)
            return "teach"
        case 10:
            let theme = try world.state.theme(id: world.theme.id)
            guard let lesson = try world.state.themeEvidence(themeID: theme.id, versionID: theme.currentVersionID)
                .filter({ $0.kind == "grade_approved" }).randomElement(using: &dice) else { return try again() }
            try world.withdraw(lesson.id)
            return "withdraw"
        case 11:
            let clip = try world.state.clip(id: photo)
            let back = try world.state.grades(clipID: photo).filter { !$0.id.uuidString.isEmpty && $0.id != clip.workingGradeID }.randomElement(using: &dice)
            guard let back else { return try again() }
            _ = try world.state.selectGrade(projectID: clip.projectID, expectedRevision: world.revision(clip.projectID), clipID: photo, gradeID: back.id)
            return "go back"
        case 12, 13:
            var expected = try world.contents()
            let clip = try world.state.clip(id: photo)
            for grade in try world.state.grades(clipID: photo) { expected.versions[grade.id] = nil }
            expected.photos[photo] = nil
            _ = try world.state.removeClips(projectID: clip.projectID, expectedRevision: world.revision(clip.projectID), clipIDs: [photo])
            #expect(try world.contents() == expected)
            return "remove photo"
        case 14:
            let clip = try world.state.clip(id: photo)
            let older = try world.state.grades(clipID: photo).filter { $0.id != clip.workingGradeID && $0.parentID != nil }.map(\.id)
            let chosen = older.filter { _ in Bool.random(using: &dice) }
            guard !chosen.isEmpty else { return try again() }
            try world.state.removeVersions(clipID: photo, gradeIDs: chosen)
            return "remove versions"
        case 15:
            guard live.count > 1, let project = live.randomElement(using: &dice) else { return try again() }
            _ = try world.state.removeProject(projectID: project, expectedRevision: world.revision(project))
            return "remove project"
        case 16, 17:
            let before = try world.contents()
            guard let item = try world.state.removedItems().randomElement(using: &dice) else { return try again() }
            try world.state.restore([item.id])
            let after = try world.contents()
            #expect(before.versions.allSatisfy { after.versions[$0.key] == $0.value })
            return "restore"
        case 19:
            let seeds = (0..<Int.random(in: 0...3, using: &dice)).map { _ in Int.random(in: 1...6, using: &dice) }
            try world.chooseReferences(live.randomElement(using: &dice)!, seeds: Array(Set(seeds)).sorted())
            return "references"
        case 18:
            let project = live.randomElement(using: &dice)!, bundle = world.root.appending(path: UUID().uuidString + ".themegrade")
            _ = try world.state.exportProjectBundle(projectID: project, to: bundle, mediaPolicy: .includeSources)
            let other = try ProjectCoordinator(root: world.root.appending(path: UUID().uuidString))
            _ = try other.importBundle(from: bundle)
            let mine = try world.contents(), theirs = try world.contents(of: other)
            #expect(theirs.versions.allSatisfy { mine.versions[$0.key] == $0.value })
            #expect(try Set(theirs.photos.keys) == Set(world.state.clips(projectID: project).map(\.id)))
            try other.verifyIntegrity()
            return "share"
        default:
            let before = try world.contents()
            let rest: TimeInterval = Bool.random(using: &dice) ? 0 : 86_400
            let expected = try world.state.purgeEstimate(.everything, rest: rest)
            #expect(try world.state.purge(.everything, rest: rest) == expected)
            #expect(try world.contents() == before && world.filesMatchRecords())
            return "empty"
        }
    }
}

/// Repeats the same choices for the same seed.
struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
