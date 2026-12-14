import Foundation
import ImageIO
import os
import ThemeGradeContracts
import ThemeGradePersistence
import UniformTypeIdentifiers
import XCTest

final class CoordinatorTests: XCTestCase {
    func testRemovedProjectReviewUsesAnExternalStillOriginalLinkedWhileLive() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root, managed: true)
            let assetID = fixture.clip.sourceAssetID
            let managed = try state.sourceURL(assetID: assetID)
            let project = try state.project(id: fixture.project.id)
            let different = root.appending(path: "different.png")
            try Data("different".utf8).write(to: different)

            XCTAssertTrue(try state.removedProjects().isEmpty)
            XCTAssertThrowsError(try state.managedCopiesForRetirement(projectID: project.id))
            XCTAssertThrowsError(try state.linkExternalStillOriginal(projectID: project.id,
                expectedRevision: project.revision, assetID: assetID, url: managed))
            XCTAssertThrowsError(try state.linkExternalStillOriginal(projectID: project.id,
                expectedRevision: project.revision, assetID: assetID, url: different))
            XCTAssertEqual(try state.project(id: project.id), project)
            XCTAssertEqual(try state.sourceURL(assetID: assetID), managed)

            let link = try state.linkExternalStillOriginal(projectID: project.id,
                expectedRevision: project.revision, assetID: assetID, url: fixture.sourceURL)
            XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
            let refreshed = try XCTUnwrap(state.projects().first(where: { $0.id == project.id }))
            XCTAssertEqual(try state.project(id: project.id), refreshed)
            XCTAssertEqual(refreshed.revision, project.revision)
            XCTAssertEqual(link.afterRevision, refreshed.revision)

            _ = try state.removeProject(projectID: refreshed.id, expectedRevision: refreshed.revision)
            XCTAssertTrue(try state.projects().isEmpty)
            let removed = try XCTUnwrap(state.removedProjects().first)
            XCTAssertEqual(removed.id, project.id)
            XCTAssertEqual(removed.name, project.name)
            XCTAssertEqual(removed.revision, refreshed.revision + 1)
            let copies = try state.managedCopiesForRetirement(projectID: project.id)
            XCTAssertEqual(copies.map(\.assetID), [assetID])
            XCTAssertEqual(copies.map(\.displayName), [fixture.sourceURL.lastPathComponent])
            XCTAssertEqual(copies.map(\.byteLength), [Int64(fixture.png.count)])
            XCTAssertNil(copies.first?.blockReason)
            XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
            XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)
        }
    }

    func testRetireManagedSourceAfterExactRelinkRetainsRecipeAndRestoresBackup() throws {
        for importFromBundle in [false, true] {
            try withTemporaryLibrary { root in
                let original = try ProjectCoordinator(root: root.appending(path: "OriginalLibrary"))
                let fixture = try importFixture(original, root: root, managed: !importFromBundle)
                let library = root.appending(path: importFromBundle ? "Imported" : "OriginalLibrary")
                let state: ProjectCoordinator
                if importFromBundle {
                    let bundle = root.appending(path: "FromLinked.themegrade")
                    _ = try original.exportProjectBundle(projectID: fixture.project.id, to: bundle, mediaPolicy: .includeSources)
                    state = try ProjectCoordinator(root: library)
                    _ = try state.importBundle(from: bundle)
                } else {
                    state = original
                }
                let assetID = fixture.clip.sourceAssetID
                let source = try state.asset(id: assetID)
                let managed = try state.sourceURL(assetID: assetID)
                XCTAssertNotEqual(managed.path, fixture.sourceURL.path)
                let current = try state.project(id: fixture.project.id)
                _ = try state.relinkAsset(projectID: current.id, expectedRevision: current.revision,
                                          assetID: assetID, url: fixture.sourceURL)
                let relinked = try state.project(id: current.id)
                _ = try state.removeProject(projectID: current.id, expectedRevision: relinked.revision)

                let copies = try state.managedCopiesForRetirement(projectID: current.id)
                let copy = try XCTUnwrap(copies.first)
                XCTAssertEqual(copies.count, 1)
                XCTAssertEqual(copy.sourceSHA256, source.sha256)
                XCTAssertEqual(copy.byteLength, Int64(fixture.png.count))
                XCTAssertEqual(copy.displayName, fixture.sourceURL.lastPathComponent)
                XCTAssertNil(copy.blockReason)
                XCTAssertTrue(FileManager.default.fileExists(atPath: managed.path))
                let commandID = ProjectCoordinator.newID()
                try state.retireManagedCopy(projectID: current.id, confirmed: copy, commandID: commandID)
                XCTAssertFalse(FileManager.default.fileExists(atPath: managed.path))
                XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)
                XCTAssertEqual(try state.sourceData(assetID: assetID), fixture.png)
                XCTAssertEqual(try state.recipe(gradeID: fixture.clip.workingGradeID), fixture.recipe)
                XCTAssertEqual(try state.artifact(digest: source.probeDigest).isEmpty, false)
                try state.verifyIntegrity()

                let reopened = try ProjectCoordinator(root: library)
                try reopened.retireManagedCopy(projectID: current.id, confirmed: copy, commandID: commandID)
                let backup = root.appending(path: "Backup")
                try reopened.makeBackup(to: backup)
                let restored = try ProjectCoordinator(root: backup)
                XCTAssertEqual(try restored.asset(id: assetID), source)
                XCTAssertEqual(try restored.recipe(gradeID: fixture.clip.workingGradeID), fixture.recipe)
                try restored.verifyIntegrity()
                XCTAssertEqual(try restored.sourceData(assetID: assetID), fixture.png)

                // Attach the same immutable source to a new project as a linked original.
                // Its historical managed edge still exists in the native-import case.
                let linked = try reopened.createProject(name: "Linked again", themeID: current.themeID)
                let input = StillAssetInput(id: assetID, url: fixture.sourceURL, width: 2, height: 2, profile: .sRGB)
                let recipe = RecipeV1(sourceAssetID: assetID, clipInstanceID: input.clipID, inputProfileID: .sRGB)
                _ = try reopened.importStill(projectID: linked.id, expectedRevision: linked.revision, asset: input, recipe: recipe)
                let portable = root.appending(path: "FromRetired.themegrade")
                _ = try reopened.exportProjectBundle(projectID: linked.id, to: portable, mediaPolicy: .includeSources)
                let receiver = try ProjectCoordinator(root: root.appending(path: "BundleReceiver"))
                _ = try receiver.importBundle(from: portable)
                XCTAssertEqual(try receiver.sourceData(assetID: assetID), fixture.png)
                XCTAssertFalse(FileManager.default.fileExists(atPath: managed.path))
            }
        }
    }

    func testManagedCopyRetirementRecoversBothCrashWindowsWithoutDeletingReimport() throws {
        for checkpoint in [PersistenceCheckpoint.afterManagedCopyRetirementIntent, .afterManagedCopyUnlink] {
            try withTemporaryLibrary { root in
                let library = root.appending(path: "Library")
                let state = try ProjectCoordinator(root: library) {
                    if $0 == checkpoint { throw PersistenceError.diskFull }
                }
                let fixture = try importFixture(state, root: root, managed: true)
                let assetID = fixture.clip.sourceAssetID
                let managed = try state.sourceURL(assetID: assetID)
                let candidate = try prepareManagedCopyRetirement(state, projectID: fixture.project.id,
                                                                 assetID: assetID, external: fixture.sourceURL)
                let command = ProjectCoordinator.newID()
                XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate,
                                                                  commandID: command)) {
                    XCTAssertEqual($0 as? PersistenceError, .diskFull)
                }
                XCTAssertEqual(FileManager.default.fileExists(atPath: managed.path), checkpoint == .afterManagedCopyRetirementIntent)
                XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)

                let reopened = try ProjectCoordinator(root: library)
                XCTAssertFalse(FileManager.default.fileExists(atPath: managed.path))
                try reopened.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate, commandID: command)
                try reopened.verifyIntegrity()

                let replacementID: UUID
                if checkpoint == .afterManagedCopyRetirementIntent {
                    let project = try reopened.createProject(name: "New live project", themeID: fixture.project.themeID)
                    let reimport = StillAssetInput(url: fixture.sourceURL, width: 2, height: 2, profile: .sRGB, managed: true)
                    let recipe = RecipeV1(sourceAssetID: reimport.id, clipInstanceID: reimport.clipID, inputProfileID: .sRGB)
                    _ = try reopened.importStill(projectID: project.id, expectedRevision: project.revision, asset: reimport,
                                                 recipe: recipe)
                    replacementID = reimport.id
                } else {
                    let publisher = try ProjectCoordinator(root: root.appending(path: "Publisher"))
                    let original = try importFixture(publisher, root: root)
                    let bundle = root.appending(path: "New.themegrade")
                    _ = try publisher.exportProjectBundle(projectID: original.project.id, to: bundle, mediaPolicy: .includeSources)
                    _ = try reopened.importBundle(from: bundle)
                    replacementID = original.clip.sourceAssetID
                }
                try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate, commandID: command)
                XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate))
                XCTAssertEqual(try reopened.sourceURL(assetID: replacementID), managed)
                XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
                try reopened.verifyIntegrity()
            }
        }
    }

    func testManagedCopyRetirementCannotReviewAReplacementLibraryAtTheSamePath() throws {
        try withTemporaryLibrary { root in
            let library = root.appending(path: "Library")
            let moved = root.appending(path: "Moved")
            let state = try ProjectCoordinator(root: library)
            let fixture = try importFixture(state, root: root, managed: true)
            let candidate = try prepareManagedCopyRetirement(state, projectID: fixture.project.id,
                                                             assetID: fixture.clip.sourceAssetID, external: fixture.sourceURL)
            XCTAssertNil(candidate.blockReason)
            try FileManager.default.moveItem(at: library, to: moved)
            let replacement = try ProjectCoordinator(root: library)
            let replacementFixture = try importFixture(replacement, root: root, managed: true)
            let replacementSource = try replacement.sourceURL(assetID: replacementFixture.clip.sourceAssetID)
            XCTAssertThrowsError(try state.managedCopiesForRetirement(projectID: fixture.project.id))
            XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate))
            XCTAssertEqual(try Data(contentsOf: replacementSource), fixture.png)
            try replacement.verifyIntegrity()
        }
    }

    func testBackupWaitsForManagedCopyRetirementAtTheSameLibraryRoot() throws {
        try withTemporaryLibrary { root in
            let library = root.appending(path: "Library")
            let backup = root.appending(path: "Backup")
            let state = try ProjectCoordinator(root: library)
            let fixture = try importFixture(state, root: root, managed: true)
            let assetID = fixture.clip.sourceAssetID
            let projectID = fixture.project.id
            let candidate = try prepareManagedCopyRetirement(state, projectID: projectID, assetID: assetID,
                                                             external: fixture.sourceURL)
            let pause = DispatchSemaphore(value: 0)
            let intentCommitted = DispatchSemaphore(value: 0)
            let backupReady = DispatchSemaphore(value: 0)
            let startBackup = DispatchSemaphore(value: 0)
            let backupStarted = DispatchSemaphore(value: 0)
            let backupCompleted = DispatchSemaphore(value: 0)
            let writerDone = expectation(description: "Retirement writer finished")
            let readerDone = expectation(description: "Consistent backup finished")
            DispatchQueue.global().async {
                defer { readerDone.fulfill() }
                do {
                    let reader = try ProjectCoordinator(root: library)
                    backupReady.signal()
                    guard startBackup.wait(timeout: .now() + 10) == .success else { throw PersistenceError.diskFull }
                    backupStarted.signal()
                    try reader.makeBackup(to: backup)
                    backupCompleted.signal()
                } catch {
                    XCTFail("Backup failed: \(error)")
                }
            }
            XCTAssertEqual(backupReady.wait(timeout: .now() + 10), .success)
            DispatchQueue.global().async {
                defer { writerDone.fulfill() }
                do {
                    let writer = try ProjectCoordinator(root: library) {
                        guard $0 == .afterManagedCopyRetirementIntent else { return }
                        intentCommitted.signal()
                        guard pause.wait(timeout: .now() + 10) == .success else { throw PersistenceError.diskFull }
                    }
                    try writer.retireManagedCopy(projectID: projectID, confirmed: candidate)
                } catch {
                    XCTFail("Retirement failed: \(error)")
                }
            }
            XCTAssertEqual(intentCommitted.wait(timeout: .now() + 10), .success)
            startBackup.signal()
            XCTAssertEqual(backupStarted.wait(timeout: .now() + 10), .success)
            XCTAssertEqual(backupCompleted.wait(timeout: .now() + 0.15), .timedOut)
            pause.signal()
            wait(for: [writerDone, readerDone], timeout: 10)
            XCTAssertEqual(backupCompleted.wait(timeout: .now()), .success)
            let reopened = try ProjectCoordinator(root: backup)
            try reopened.verifyIntegrity()
            XCTAssertThrowsError(try reopened.artifact(digest: candidate.sourceSHA256))
            XCTAssertEqual(try reopened.sourceData(assetID: assetID), fixture.png)
        }
    }

    func testManagedCopyRecoveryPreservesTheCopyWhenTheConfirmedReplacementHasChanged() throws {
        try withTemporaryLibrary { root in
            let library = root.appending(path: "Library")
            let state = try ProjectCoordinator(root: library) {
                if $0 == .afterManagedCopyRetirementIntent { throw PersistenceError.diskFull }
            }
            let fixture = try importFixture(state, root: root, managed: true)
            let projectID = fixture.project.id
            let assetID = fixture.clip.sourceAssetID
            let managed = try state.sourceURL(assetID: assetID)
            let review = try prepareManagedCopyRetirement(state, projectID: projectID, assetID: assetID,
                                                          external: fixture.sourceURL)
            let command = ProjectCoordinator.newID()
            XCTAssertThrowsError(try state.retireManagedCopy(projectID: projectID, confirmed: review, commandID: command))
            try Data(repeating: 0, count: fixture.png.count).write(to: fixture.sourceURL)
            let reopened = try ProjectCoordinator(root: library)
            XCTAssertThrowsError(try reopened.retireManagedCopy(projectID: projectID, confirmed: review, commandID: command)) {
                XCTAssertTrue($0.localizedDescription.contains("byte-identical external file"))
            }
            XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
            try reopened.verifyIntegrity()
            try fixture.png.write(to: fixture.sourceURL)
            let newReview = try XCTUnwrap(reopened.managedCopiesForRetirement(projectID: projectID).first)
            try reopened.retireManagedCopy(projectID: projectID, confirmed: newReview)
            XCTAssertFalse(FileManager.default.fileExists(atPath: managed.path))
            XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)
        }
    }

    func testManagedCopyRetirementBlocksAReplacementInsideTheLibraryAndShowsManagedReferences() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root, managed: true)
            let assetID = fixture.clip.sourceAssetID
            let managed = try state.sourceURL(assetID: assetID)
            let alternateSpelling = URL(fileURLWithPath: managed.path.replacingOccurrences(of: "/Library/", with: "/LIBRARY/"))
            let alias = FileManager.default.fileExists(atPath: alternateSpelling.path) ? alternateSpelling : managed
            let candidate = try prepareManagedCopyRetirement(state, projectID: fixture.project.id, assetID: assetID,
                                                             external: alias)
            XCTAssertTrue(try XCTUnwrap(candidate.blockReason).contains("external file"))
            XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate))

            let owner = try state.createProject(name: "Reference owner", themeID: fixture.project.themeID)
            let reference = StillAssetInput(url: fixture.sourceURL, width: 2, height: 2, profile: .sRGB, managed: true)
            _ = try state.importReference(projectID: owner.id, expectedRevision: owner.revision, asset: reference)
            let retained = try prepareManagedCopyRetirement(state, projectID: owner.id, assetID: reference.id,
                                                            external: fixture.sourceURL)
            XCTAssertTrue(try XCTUnwrap(retained.blockReason).contains("reference membership"))
            XCTAssertThrowsError(try state.retireManagedCopy(projectID: owner.id, confirmed: retained))
            XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
        }
    }

    func testManagedCopyRetirementBlocksAReplacedManagedEntryAndChangedExternalSource() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root, managed: true)
            let managed = try state.sourceURL(assetID: fixture.clip.sourceAssetID)
            XCTAssertThrowsError(try state.managedCopiesForRetirement(projectID: fixture.project.id))
            let candidate = try prepareManagedCopyRetirement(state, projectID: fixture.project.id,
                                                             assetID: fixture.clip.sourceAssetID, external: fixture.sourceURL)
            try Data(repeating: 0, count: fixture.png.count).write(to: fixture.sourceURL)
            XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate)) {
                XCTAssertTrue($0.localizedDescription.contains("byte-identical external file"))
            }
            XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
            try fixture.png.write(to: fixture.sourceURL)
            try FileManager.default.removeItem(at: managed)
            try FileManager.default.createSymbolicLink(at: managed, withDestinationURL: fixture.sourceURL)
            XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate))
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: managed.path), fixture.sourceURL.path)
            XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)
        }
    }

    func testManagedCopyRetirementBlocksAnExistingSourceDigestAlsoRetainedAsAnArtifact() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root, managed: true)
            let managed = try state.sourceURL(assetID: fixture.clip.sourceAssetID)
            let source = try state.asset(id: fixture.clip.sourceAssetID)
            let independentlyRetained = try state.putArtifact(fixture.png, mediaType: "application/octet-stream", role: "source")
            XCTAssertEqual(independentlyRetained, source.sha256)
            let candidate = try prepareManagedCopyRetirement(state, projectID: fixture.project.id, assetID: source.id,
                                                             external: fixture.sourceURL)
            XCTAssertTrue(try XCTUnwrap(candidate.blockReason).contains("other retained artifact"))
            XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate))
            XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
        }
    }

    func testManagedCopyRetirementBlocksApprovedHistoryAndSharedDigest() throws {
        for approved in [false, true] {
            try withTemporaryLibrary { root in
                let state = try ProjectCoordinator(root: root.appending(path: "Library"))
                let fixture = try importFixture(state, root: root, managed: true)
                let managed = try state.sourceURL(assetID: fixture.clip.sourceAssetID)
                if approved {
                    let result = try state.rememberGrade(projectID: fixture.project.id, expectedRevision: 2,
                                                        clipID: fixture.clip.id, gradeID: fixture.clip.workingGradeID,
                                                        sourcePreview: fixture.png, resultPreview: fixture.png,
                                                        descriptor: Data("{}".utf8))
                    XCTAssertEqual(result.state, .succeeded)
                } else {
                    let other = try state.createProject(name: "Other source", themeID: fixture.project.themeID)
                    let asset = StillAssetInput(url: fixture.sourceURL, width: 2, height: 2, profile: .sRGB, managed: true)
                    let recipe = RecipeV1(sourceAssetID: asset.id, clipInstanceID: asset.clipID, inputProfileID: .sRGB)
                    _ = try state.importStill(projectID: other.id, expectedRevision: other.revision, asset: asset, recipe: recipe)
                }
                let candidate = try prepareManagedCopyRetirement(state, projectID: fixture.project.id,
                                                                 assetID: fixture.clip.sourceAssetID, external: fixture.sourceURL)
                let reason = try XCTUnwrap(candidate.blockReason)
                XCTAssertTrue(reason.contains(approved ? "historical grade evidence" : "shared or inconsistent"))
                XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate))
                XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
                XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)
                try state.verifyIntegrity()
            }
        }
    }

    func testManagedCopyRetirementBlocksOpaqueArtifactsAndRetryableJobs() throws {
        for opaqueRole in [nil, "third_party_input", "source"] {
            try withTemporaryLibrary { root in
                let state = try ProjectCoordinator(root: root.appending(path: "Library"))
                let fixture = try importFixture(state, root: root, managed: true)
                let managed = try state.sourceURL(assetID: fixture.clip.sourceAssetID)
                if let opaqueRole {
                    try state.putArtifact(Data("untyped payload".utf8), mediaType: "text/plain", role: opaqueRole)
                } else {
                    let job = try state.enqueueJob(projectID: nil, expectedRevision: nil, method: "analysis.probe", input: Data())
                    _ = try state.cancelJob(job)
                    XCTAssertEqual(try state.jobState(job), .cancelled)
                }
                let candidate = try prepareManagedCopyRetirement(state, projectID: fixture.project.id,
                                                                 assetID: fixture.clip.sourceAssetID, external: fixture.sourceURL)
                let reason = try XCTUnwrap(candidate.blockReason)
                XCTAssertTrue(reason.contains(opaqueRole == nil ? "retryable" : "opaque artifact"))
                XCTAssertThrowsError(try state.retireManagedCopy(projectID: fixture.project.id, confirmed: candidate))
                XCTAssertEqual(try Data(contentsOf: managed), fixture.png)
            }
        }
    }

    func testRemoveProjectPreservesLinkedSourceAndHistoricalThemeEvidence() throws {
        try withTemporaryLibrary { root in
            let originals = root.appending(path: "Originals")
            try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: false)
            let library = root.appending(path: "Library")
            let state = try ProjectCoordinator(root: library)
            let fixture = try importFixture(state, root: originals)
            let grade = fixture.clip.workingGradeID
            let remembered = try state.rememberGrade(projectID: fixture.project.id, expectedRevision: 2,
                                                     clipID: fixture.clip.id, gradeID: grade,
                                                     sourcePreview: fixture.png, resultPreview: fixture.png,
                                                     descriptor: Data("{}".utf8))
            XCTAssertEqual(remembered.state, .succeeded)
            let theme = try state.theme(id: fixture.project.themeID)
            let other = try state.createProject(name: "Keep this project", themeID: theme.id)
            let project = try state.project(id: fixture.project.id)
            let commandID = ProjectCoordinator.newID()
            let removed = try state.removeProject(projectID: project.id, expectedRevision: project.revision,
                                                  commandID: commandID)
            XCTAssertEqual(removed.beforeRevision, project.revision)
            XCTAssertEqual(removed.afterRevision, project.revision + 1)

            let reopened = try ProjectCoordinator(root: library)
            XCTAssertEqual(try reopened.removeProject(projectID: project.id, expectedRevision: project.revision,
                                                      commandID: commandID), removed)
            XCTAssertEqual(try reopened.projects(), [other])
            XCTAssertThrowsError(try reopened.project(id: project.id))
            XCTAssertTrue(try reopened.clips(projectID: project.id).isEmpty)
            XCTAssertThrowsError(try reopened.clip(id: fixture.clip.id))
            XCTAssertThrowsError(try reopened.clipSourceRange(clipID: fixture.clip.id))
            XCTAssertThrowsError(try reopened.pinTheme(projectID: project.id, expectedRevision: project.revision + 1,
                                                       themeID: theme.id, themeVersionID: theme.currentVersionID))
            XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)
            XCTAssertEqual(try reopened.sourceData(assetID: fixture.clip.sourceAssetID), fixture.png)
            XCTAssertEqual(try reopened.recipe(gradeID: grade), fixture.recipe)
            XCTAssertEqual(try reopened.approvedExamples(themeID: theme.id,
                                                         versionID: theme.currentVersionID).map(\.gradeID), [grade])
            try reopened.verifyIntegrity()
        }
    }

    func testRemoveProjectRejectsActiveJobsAndRetiredExportsCannotRetry() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Summer")
            let project = try state.createProject(name: "Export owner", themeID: theme.id)
            let export = try state.enqueueJob(projectID: project.id, expectedRevision: project.revision,
                                              method: "export", input: Data())
            let commandID = ProjectCoordinator.newID()
            func remove() throws -> CommandReceipt {
                try state.removeProject(projectID: project.id, expectedRevision: project.revision,
                                        commandID: commandID)
            }

            XCTAssertThrowsError(try remove())
            XCTAssertEqual(try state.project(id: project.id), project)
            XCTAssertEqual(try state.jobState(export), .queued)
            XCTAssertEqual(try state.startJob(export), .running)
            XCTAssertThrowsError(try remove())
            XCTAssertEqual(try state.cancelJob(export), .cancelRequested)
            XCTAssertThrowsError(try remove())
            XCTAssertEqual(try state.finishJob(export), .cancelled)
            _ = try remove()

            XCTAssertEqual(try state.jobState(export), .cancelled)
            XCTAssertThrowsError(try state.retryJob(export))
            XCTAssertThrowsError(try state.enqueueJob(projectID: project.id, expectedRevision: project.revision + 1,
                                                       method: "analysis.probe", input: Data()))
        }
    }

    func testRemoveProjectRollsBackAndRetainsManagedCopySharedByAnotherProject() throws {
        try withTemporaryLibrary { root in
            var shouldFail = false
            let state = try ProjectCoordinator(root: root) { checkpoint in
                if shouldFail, checkpoint == .beforeCommandCommit { throw PersistenceError.diskFull }
            }
            let fixture = try importFixture(state, root: root, managed: true)
            let other = try state.createProject(name: "Uses the same bytes", themeID: fixture.project.themeID)
            let input = StillAssetInput(url: fixture.sourceURL, width: 2, height: 2, profile: .sRGB, managed: true)
            let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
            _ = try state.importStill(projectID: other.id, expectedRevision: other.revision, asset: input, recipe: recipe)
            let sharedURL = try state.sourceURL(assetID: input.id)
            XCTAssertEqual(sharedURL, try state.sourceURL(assetID: fixture.clip.sourceAssetID))
            XCTAssertNotEqual(sharedURL.path, fixture.sourceURL.path)

            let current = try state.project(id: fixture.project.id)
            let commandID = ProjectCoordinator.newID()
            XCTAssertThrowsError(try state.removeProject(projectID: current.id, expectedRevision: current.revision - 1,
                                                         commandID: commandID)) {
                XCTAssertEqual($0 as? PersistenceError, .stale(expected: 1, actual: 2))
            }
            shouldFail = true
            XCTAssertThrowsError(try state.removeProject(projectID: current.id, expectedRevision: current.revision,
                                                         commandID: commandID)) {
                XCTAssertEqual($0 as? PersistenceError, .diskFull)
            }
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.project(id: current.id), current)
            XCTAssertEqual(try reopened.clips(projectID: current.id), [fixture.clip])
            XCTAssertEqual(try Data(contentsOf: sharedURL), fixture.png)
            _ = try reopened.removeProject(projectID: current.id, expectedRevision: current.revision, commandID: commandID)
            XCTAssertThrowsError(try reopened.removeProject(projectID: current.id, expectedRevision: current.revision + 1,
                                                            commandID: commandID)) {
                XCTAssertEqual($0 as? PersistenceError, .conflict("IDEMPOTENCY_MISMATCH"))
            }
            XCTAssertEqual(try reopened.projects().map(\.id), [other.id])
            XCTAssertEqual(try reopened.sourceData(assetID: input.id), fixture.png)
            XCTAssertEqual(try Data(contentsOf: fixture.sourceURL), fixture.png)
            XCTAssertEqual(try Data(contentsOf: sharedURL), fixture.png)
            try reopened.verifyIntegrity()
        }
    }

    func testGradeAndExactRelinkPreserveReadOnlyAndWritableSourceBytes() throws {
        for permissions in [0o444, 0o644] {
            try withTemporaryLibrary { root in
                let state = try ProjectCoordinator(root: root.appending(path: "Library"))
                let fixture = try importFixture(state, root: root, permissions: permissions)
                let assetID = fixture.clip.sourceAssetID
                let expectedHash = ContentDigest.sha256(fixture.png)
                XCTAssertEqual(try state.asset(id: assetID).sha256, expectedHash)

                var adjusted = fixture.recipe
                adjusted.globalOps.exposureEV = 0.5
                let saved = try state.commitManualGrade(projectID: fixture.project.id, expectedRevision: 2,
                    clipID: fixture.clip.id, baseGradeID: fixture.clip.workingGradeID, recipe: adjusted)
                let revision = try XCTUnwrap(saved.afterRevision)
                let replacement = root.appending(path: "Exact copy.png")
                try fixture.png.write(to: replacement)
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: replacement.path)
                let different = root.appending(path: "Different original.png")
                try (fixture.png + Data([0])).write(to: different)
                XCTAssertThrowsError(try state.relinkAsset(projectID: fixture.project.id, expectedRevision: revision,
                    assetID: assetID, url: different)) {
                    XCTAssertEqual($0 as? PersistenceError, .conflict("That file isn’t the same as the original. Choose the original, unedited file."))
                }
                _ = try state.relinkAsset(projectID: fixture.project.id, expectedRevision: revision,
                                          assetID: assetID, url: replacement)

                let reopened = try ProjectCoordinator(root: root.appending(path: "Library"))
                XCTAssertEqual(try reopened.recipe(gradeID: XCTUnwrap(saved.gradeID)), adjusted)
                XCTAssertEqual(ContentDigest.sha256(try reopened.sourceData(assetID: assetID)), expectedHash)
                for url in [fixture.sourceURL, replacement] {
                    XCTAssertEqual(ContentDigest.sha256(try Data(contentsOf: url)), expectedHash)
                    let info = try FileManager.default.attributesOfItem(atPath: url.path)
                    XCTAssertEqual((info[.posixPermissions] as? NSNumber)?.intValue, permissions)
                }
                try reopened.verifyIntegrity()
            }
        }
    }

    func testProjectReopensWithSameSemanticRevision() throws {
        try withTemporaryLibrary { root in
            let coordinator = try ProjectCoordinator(root: root)
            XCTAssertEqual(ProjectCoordinator.sqliteVersion, "3.51.3")
            let theme = try coordinator.createTheme(name: "Summer")
            let project = try coordinator.createProject(name: "First still", themeID: theme.id)
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.project(id: project.id), project)
            XCTAssertEqual(project.revision, 1)
            XCTAssertEqual(project.themeVersionID, theme.currentVersionID)
        }
    }

    func testExactRetryAndWriteFaultLeaveOneGradeAndOriginalUntouched() throws {
        try withTemporaryLibrary { root in
            let (sourceURL, originalPNG, before) = try approvedBaseline(in: root)
            let baseline = before.clip.workingGradeID
            let baselineRecipe = try XCTUnwrap(before.recipes.first)
            var adjusted = baselineRecipe
            adjusted.globalOps.exposureEV = 1
            let adjustedBytes = try CanonicalJSON.encode(adjusted)
            let adjustedDigest = ContentDigest.sha256(adjustedBytes)
            let command = UUIDv7.make()
            func commit(_ state: ProjectCoordinator, recipe: RecipeV1) throws -> CommandReceipt {
                try state.commitManualGrade(projectID: before.project.id, expectedRevision: before.project.revision,
                    clipID: before.clip.id, baseGradeID: baseline, recipe: recipe, commandID: command)
            }

            // Recipe, provenance and receipt are installed before the command transaction commits.
            let writes: [PersistenceCheckpoint] = [.installedBlob, .installedBlob, .installedBlob, .beforeCommandCommit]
            for boundary in writes.indices {
                try interruptWrite(at: boundary, expecting: writes, root: root) { state in
                    _ = try commit(state, recipe: adjusted)
                }
                let reopened = try ProjectCoordinator(root: root)
                XCTAssertEqual(try gradingState(reopened, projectID: before.project.id, clipID: before.clip.id), before)
                assertArtifactMissing(reopened, digest: adjustedDigest)
                try reopened.verifyIntegrity()
            }

            let saved = try commit(ProjectCoordinator(root: root), recipe: adjusted)
            XCTAssertEqual(saved.commandID, command)
            XCTAssertEqual(saved.beforeRevision, before.project.revision)
            XCTAssertEqual(saved.afterRevision, before.project.revision + 1)
            let wire = try CanonicalJSON.encode(saved)
            let receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
            XCTAssertEqual(receipt["before_revision"] as? String, String(before.project.revision))
            XCTAssertEqual(receipt["command_id"] as? String, command.uuidString.lowercased())
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try commit(reopened, recipe: adjusted), saved)
            XCTAssertThrowsError(try commit(reopened, recipe: baselineRecipe)) {
                XCTAssertEqual($0 as? PersistenceError, .conflict("IDEMPOTENCY_MISMATCH"))
            }
            let gradeID = try XCTUnwrap(saved.gradeID)
            XCTAssertEqual(Set(saved.affectedIDs), [before.clip.id, baseline, gradeID])
            let after = try gradingState(reopened, projectID: before.project.id, clipID: before.clip.id)
            XCTAssertEqual(after.project.revision, before.project.revision + 1)
            XCTAssertEqual(after.clip.workingGradeID, gradeID)
            XCTAssertEqual(after.clip.acceptedGradeID, before.clip.acceptedGradeID)
            XCTAssertEqual(after.clip.acceptedFeedbackID, before.clip.acceptedFeedbackID)
            XCTAssertEqual(after.feedback, before.feedback)
            XCTAssertEqual(after.examples, before.examples)
            XCTAssertEqual(Set(after.grades.map(\.id)), [baseline, gradeID])
            XCTAssertEqual(try reopened.grade(id: baseline), before.grades.first)
            XCTAssertEqual(try reopened.grade(id: gradeID).parentID, baseline)
            XCTAssertEqual(try reopened.grade(id: gradeID).recipeDigest, adjustedDigest)
            XCTAssertEqual(try reopened.artifact(digest: adjustedDigest), adjustedBytes)
            XCTAssertEqual(try reopened.recipe(gradeID: gradeID), adjusted)
            XCTAssertEqual(try reopened.sourceData(assetID: before.clip.sourceAssetID), originalPNG)
            XCTAssertEqual(try Data(contentsOf: sourceURL), originalPNG)
            try reopened.verifyIntegrity()
        }
    }

    func testConcurrentGradeCommandsAtOneRevisionCommitExactlyOneReceipt() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let fixture = try importFixture(state, root: root)
            let projectID = fixture.project.id
            let clipID = fixture.clip.id
            let baseline = fixture.clip.workingGradeID
            let contenders = [0.5, -0.5].map { exposure in
                var recipe = fixture.recipe
                recipe.globalOps.exposureEV = exposure
                return (id: UUIDv7.make(), recipe: recipe)
            }
            let ready = DispatchGroup()
            let outcomes = OSAllocatedUnfairLock(initialState: [Result<CommandReceipt, Error>]())
            for _ in contenders { ready.enter() }
            DispatchQueue.concurrentPerform(iterations: contenders.count) { index in
                let contender = contenders[index]
                let connection = Result { try ProjectCoordinator(root: root) }
                ready.leave()
                let outcome = Result {
                    guard ready.wait(timeout: .now() + 5) == .success else {
                        throw PersistenceError.invalid("Concurrent command fixture timed out")
                    }
                    return try connection.get().commitManualGrade(projectID: projectID, expectedRevision: 2,
                        clipID: clipID, baseGradeID: baseline, recipe: contender.recipe, commandID: contender.id)
                }
                outcomes.withLock { $0.append(outcome) }
            }
            let results = outcomes.withLock { $0 }
            let rejected = results.compactMap { result -> PersistenceError? in
                guard case .failure(let error) = result else { return nil }
                return error as? PersistenceError
            }
            XCTAssertEqual(results.count, 2)
            XCTAssertEqual(rejected, [.stale(expected: 2, actual: 3)])
            let receipt = try XCTUnwrap(results.compactMap { try? $0.get() }.first)
            let winner = try XCTUnwrap(contenders.first { $0.id == receipt.commandID })
            let gradeID = try XCTUnwrap(receipt.gradeID)
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(receipt.beforeRevision, 2)
            XCTAssertEqual(receipt.afterRevision, 3)
            XCTAssertEqual(try reopened.project(id: projectID).revision, 3)
            XCTAssertEqual(try reopened.clip(id: clipID).workingGradeID, gradeID)
            XCTAssertEqual(try reopened.grades(clipID: clipID).count, 2)
            XCTAssertEqual(try reopened.recipe(gradeID: gradeID), winner.recipe)
            XCTAssertEqual(try reopened.commitManualGrade(projectID: projectID, expectedRevision: 2,
                clipID: clipID, baseGradeID: baseline, recipe: winner.recipe, commandID: winner.id), receipt)
            try reopened.verifyIntegrity()
        }
    }

    func testShotApprovalAndReceiptAreAtomicAcrossWriteFailures() throws {
        try withTemporaryLibrary { root in
            let before = try approvalFixture(in: root)
            let projectID = before.project.id
            let clipID = before.clip.id
            let gradeID = before.clip.workingGradeID
            let commandID = UUIDv7.make()
            func approve(_ state: ProjectCoordinator, label: String) throws -> CommandReceipt {
                try state.approveGrade(projectID: projectID, expectedRevision: before.project.revision,
                    clipID: clipID, gradeID: gradeID, label: label, commandID: commandID)
            }

            // The feedback payload and receipt are installed before the approval transaction commits.
            let writes: [PersistenceCheckpoint] = [.installedBlob, .installedBlob, .beforeCommandCommit]
            for boundary in writes.indices {
                try interruptWrite(at: boundary, expecting: writes, root: root) { state in
                    _ = try approve(state, label: "Approved after review")
                }
                let reopened = try ProjectCoordinator(root: root)
                XCTAssertEqual(try gradingState(reopened, projectID: projectID, clipID: clipID), before)
                try reopened.verifyIntegrity()
            }

            let saved = try approve(ProjectCoordinator(root: root), label: "Approved after review")
            let feedbackID = try XCTUnwrap(saved.feedbackID)
            XCTAssertEqual(saved.commandID, commandID)
            XCTAssertEqual(saved.beforeRevision, before.project.revision)
            XCTAssertEqual(saved.afterRevision, before.project.revision + 1)
            XCTAssertEqual(Set(saved.affectedIDs), [clipID, gradeID, feedbackID])

            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try approve(reopened, label: "Approved after review"), saved)
            XCTAssertThrowsError(try approve(reopened, label: "Changed review")) {
                XCTAssertEqual($0 as? PersistenceError, .conflict("IDEMPOTENCY_MISMATCH"))
            }
            let after = try gradingState(reopened, projectID: projectID, clipID: clipID)
            XCTAssertEqual(after.project.revision, before.project.revision + 1)
            XCTAssertEqual(after.project.themeVersionID, before.project.themeVersionID)
            XCTAssertEqual(after.clip.workingGradeID, gradeID)
            XCTAssertEqual(after.clip.acceptedGradeID, gradeID)
            XCTAssertEqual(after.clip.acceptedFeedbackID, feedbackID)
            XCTAssertEqual(after.grades, before.grades)
            XCTAssertEqual(after.recipes, before.recipes)
            XCTAssertEqual(after.examples, before.examples)
            XCTAssertEqual(after.feedback.filter { $0.id != feedbackID }, before.feedback)
            let feedback = try XCTUnwrap(after.feedback.first { $0.id == feedbackID })
            XCTAssertEqual(feedback.scope, .shot)
            XCTAssertEqual(feedback.gradeID, gradeID)
            let payload = try JSONDecoder().decode([String: String].self, from: reopened.artifact(digest: feedback.payloadDigest))
            XCTAssertEqual(payload, ["schema_version": "1.0.0", "kind": "grade_approved",
                "grade_version_id": gradeID.uuidString.lowercased(), "label": "Approved after review"])
            try reopened.verifyIntegrity()
        }
    }

    func testCandidateSiblingsAndReceiptAreAtomicAcrossPublicationFailures() throws {
        try withTemporaryLibrary { root in
            var failOnInstallation: Int?
            var installations = 0
            var failBeforeCommit = false
            let state = try ProjectCoordinator(root: root) { checkpoint in
                if checkpoint == .installedBlob {
                    installations += 1
                    if installations == failOnInstallation { throw PersistenceError.diskFull }
                }
                if checkpoint == .beforeCommandCommit, failBeforeCommit { throw PersistenceError.diskFull }
            }
            let fixture = try importFixture(state, root: root)
            let project = try state.project(id: fixture.project.id)
            let clip = fixture.clip
            let baseline = clip.workingGradeID
            var lighter = fixture.recipe
            var darker = fixture.recipe
            lighter.globalOps.exposureEV = 1
            darker.globalOps.exposureEV = -1
            let left = ProposedGrade(recipe: lighter, label: "Lighter")
            let right = ProposedGrade(recipe: darker, label: "Darker")
            let commandID = UUIDv7.make()

            func publish() throws -> CommandReceipt {
                try state.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                                                clipID: clip.id, baseGradeID: baseline,
                                                candidates: [left, right], commandID: commandID)
            }

            func assertRolledBack() throws {
                let reopened = try ProjectCoordinator(root: root)
                XCTAssertEqual(try reopened.project(id: project.id), project)
                XCTAssertEqual(try reopened.clip(id: clip.id).workingGradeID, baseline)
                XCTAssertEqual(try reopened.clip(id: clip.id).acceptedGradeID, clip.acceptedGradeID)
                XCTAssertEqual(try reopened.grades(clipID: clip.id).map(\.id), [baseline])
                XCTAssertEqual(try reopened.recipe(gradeID: baseline), fixture.recipe)
                XCTAssertTrue(try reopened.approvedExamples(projectID: project.id).isEmpty)
                try reopened.verifyIntegrity()
            }

            // First count the installation boundaries in a publication rolled back before commit.
            installations = 0
            failBeforeCommit = true
            XCTAssertThrowsError(try publish()) { XCTAssertEqual($0 as? PersistenceError, .diskFull) }
            try assertRolledBack()
            let totalInstallations = installations
            guard totalInstallations >= 2 else { return XCTFail("Candidate publication checkpoints missing") }
            failBeforeCommit = false

            for boundary in 1...totalInstallations {
                installations = 0
                failOnInstallation = boundary
                XCTAssertThrowsError(try publish(), "Content installation \(boundary)") {
                    XCTAssertEqual($0 as? PersistenceError, .diskFull)
                }
                try assertRolledBack()
            }

            failOnInstallation = nil
            let receipt = try publish()
            let leftID = try XCTUnwrap(receipt.candidateGrades[left.id])
            let rightID = try XCTUnwrap(receipt.candidateGrades[right.id])
            XCTAssertEqual(receipt.beforeRevision, project.revision)
            XCTAssertEqual(receipt.afterRevision, project.revision)
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.project(id: project.id), project)
            XCTAssertEqual(try reopened.clip(id: clip.id).workingGradeID, baseline)
            XCTAssertEqual(try reopened.clip(id: clip.id).acceptedGradeID, clip.acceptedGradeID)
            XCTAssertEqual(Set(try reopened.grades(clipID: clip.id).map(\.id)), [baseline, leftID, rightID])
            XCTAssertEqual(try reopened.recipe(gradeID: leftID), lighter)
            XCTAssertEqual(try reopened.recipe(gradeID: rightID), darker)
            XCTAssertTrue(try reopened.approvedExamples(projectID: project.id).isEmpty)
            XCTAssertEqual(try reopened.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                clipID: clip.id, baseGradeID: baseline, candidates: [left, right], commandID: commandID), receipt)
            XCTAssertEqual(ContentDigest.sha256(try Data(contentsOf: fixture.sourceURL)), ContentDigest.sha256(fixture.png))
            try reopened.verifyIntegrity()
        }
    }

    func testCandidatesComparisonApprovalAndRememberHaveSeparateEffects() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let fixture = try importFixture(state, root: root)
            let baseline = fixture.clip.workingGradeID
            var left = fixture.recipe
            var right = fixture.recipe
            left.globalOps.contrast = 1.1
            right.globalOps.contrast = 0.9
            let candidateA = ProposedGrade(recipe: left, label: "One")
            let candidateB = ProposedGrade(recipe: right, label: "Two")
            let proposal = try state.materializeCandidates(projectID: fixture.project.id, expectedRevision: 2,
                                                           clipID: fixture.clip.id, baseGradeID: baseline,
                                                           candidates: [candidateA, candidateB])
            let leftID = try XCTUnwrap(proposal.candidateGrades[candidateA.id])
            let rightID = try XCTUnwrap(proposal.candidateGrades[candidateB.id])
            XCTAssertEqual(proposal.afterRevision, 2)
            XCTAssertEqual(try state.recipe(gradeID: leftID), left)
            XCTAssertEqual(try state.recipe(gradeID: rightID), right)
            XCTAssertEqual(try state.clip(id: fixture.clip.id).workingGradeID, baseline)
            XCTAssertNil(try state.clip(id: fixture.clip.id).acceptedGradeID)

            let choice = try state.recordComparison(projectID: fixture.project.id, expectedRevision: 2, clipID: fixture.clip.id,
                                                    leftGradeID: leftID, rightGradeID: rightID, choice: .neither, scope: .theme)
            XCTAssertEqual(choice.afterRevision, 2)
            XCTAssertEqual(try state.feedback(projectID: fixture.project.id).map(\.kind), ["pairwise_judgment"])
            XCTAssertTrue(try state.approvedExamples(projectID: fixture.project.id).isEmpty)

            let applied = try state.applyCandidate(projectID: fixture.project.id, expectedRevision: 2, clipID: fixture.clip.id,
                                                   baseGradeID: baseline, gradeID: leftID)
            XCTAssertEqual(applied.afterRevision, 3)
            XCTAssertEqual(try state.clip(id: fixture.clip.id).workingGradeID, leftID)
            XCTAssertNil(try state.clip(id: fixture.clip.id).acceptedGradeID)
            XCTAssertThrowsError(try state.applyCandidate(projectID: fixture.project.id, expectedRevision: 3,
                                                          clipID: fixture.clip.id, baseGradeID: leftID, gradeID: rightID))

            let approved = try state.approveGrade(projectID: fixture.project.id, expectedRevision: 3, clipID: fixture.clip.id,
                                                  gradeID: leftID)
            XCTAssertEqual(approved.afterRevision, 4)
            XCTAssertTrue(try state.approvedExamples(projectID: fixture.project.id).isEmpty)
            let macro = UUIDv7.make()
            let remembered = try state.rememberGrade(projectID: fixture.project.id, expectedRevision: 4, clipID: fixture.clip.id,
                                                      gradeID: leftID, sourcePreview: fixture.png, resultPreview: fixture.png,
                                                      descriptor: Data("{\"schema_version\":\"1.0.0\"}".utf8), macroID: macro)
            XCTAssertEqual(remembered.state, .succeeded)
            XCTAssertEqual(remembered.projectRevision, 5)
            XCTAssertEqual(try state.approvedExamples(projectID: fixture.project.id).map(\.gradeID), [leftID])
            XCTAssertEqual(try state.clip(id: fixture.clip.id).acceptedGradeID, leftID)
            XCTAssertEqual(try state.grade(id: leftID).themeVersionID, fixture.project.themeVersionID)
            XCTAssertEqual(try state.recipe(gradeID: rightID), right)
            let foreignTheme = try state.createTheme(name: "Winter")
            let foreign = try state.createProject(name: "Unrelated", themeID: foreignTheme.id)
            XCTAssertTrue(try state.approvedExamples(projectID: foreign.id).isEmpty)
            try state.verifyIntegrity()
        }
    }

    func testRememberPreservesCompletedStepsAcrossWriteFailures() throws {
        // The paired previews, descriptor and workflow manifest install before any step runs.
        let setupWrites = Array(repeating: PersistenceCheckpoint.installedBlob, count: 4)
        var writes = setupWrites
        // Approval and draft each install two blobs. Validation, activation and pin each install a receipt.
        for (offset, count) in [2, 2, 1, 1, 1].enumerated() {
            writes += Array(repeating: .installedBlob, count: count)
            writes += [.beforeCommandCommit, .afterThemeStep(offset + 1)]
        }
        let source = try fixturePNG(red: 0.2)
        let result = try fixturePNG(red: 0.6)
        let descriptor = Data(#"{"schema_version":"1.0.0","fixture":"durability"}"#.utf8)
        let canonicalDescriptor = Data(#"{"fixture":"durability","schema_version":"1.0.0"}"#.utf8)
        let sourceDigest = ContentDigest.sha256(source)
        let resultDigest = ContentDigest.sha256(result)
        let descriptorDigest = ContentDigest.sha256(canonicalDescriptor)

        for boundary in writes.indices {
            try withTemporaryLibrary { root in
                let before = try approvalFixture(in: root)
                let projectID = before.project.id
                let themeID = before.project.themeID
                let originalVersionID = before.project.themeVersionID
                let clipID = before.clip.id
                let gradeID = before.clip.workingGradeID
                let macroID = UUIDv7.make()
                func remember(_ state: ProjectCoordinator, input: Data) throws -> RememberResult {
                    try state.rememberGrade(projectID: projectID, expectedRevision: before.project.revision, clipID: clipID,
                        gradeID: gradeID, sourcePreview: source, resultPreview: result, descriptor: input, macroID: macroID)
                }

                func assertDurableState(_ state: ProjectCoordinator, setupCommitted: Bool, steps: Int) throws {
                    let snapshot = try gradingState(state, projectID: projectID, clipID: clipID)
                    let themeFeedback = snapshot.feedback.filter { $0.scope == .theme }
                    let approved = steps >= 1
                    let activated = steps >= 4
                    let adopted = steps == 5
                    XCTAssertEqual(snapshot.project.revision, before.project.revision + (approved ? 1 : 0) + (adopted ? 1 : 0))
                    XCTAssertEqual(snapshot.clip.workingGradeID, gradeID)
                    XCTAssertEqual(snapshot.clip.acceptedGradeID, approved ? gradeID : before.clip.acceptedGradeID)
                    XCTAssertEqual(snapshot.clip.acceptedFeedbackID, approved ? themeFeedback.first?.id : before.clip.acceptedFeedbackID)
                    XCTAssertEqual(snapshot.grades, before.grades)
                    XCTAssertEqual(snapshot.recipes, before.recipes)
                    XCTAssertEqual(snapshot.feedback.filter { $0.scope != .theme }, before.feedback)
                    XCTAssertEqual(themeFeedback.map(\.gradeID), approved ? [gradeID] : [])
                    XCTAssertEqual(themeFeedback.map(\.kind), approved ? ["grade_approved"] : [])

                    let versions = try state.themeVersions(themeID: themeID)
                    XCTAssertEqual(versions.count, steps >= 2 ? 2 : 1)
                    XCTAssertEqual(versions.last?.id, originalVersionID)
                    XCTAssertEqual(try state.approvedExamples(themeID: themeID, versionID: originalVersionID), before.examples)
                    XCTAssertTrue(try state.themeEvidence(themeID: themeID, versionID: originalVersionID).isEmpty)
                    let draft = steps >= 2 ? versions.first : nil
                    XCTAssertEqual(try state.theme(id: themeID).currentVersionID, activated ? draft?.id : originalVersionID)
                    XCTAssertEqual(snapshot.project.themeVersionID, adopted ? draft?.id : originalVersionID)
                    if let draft {
                        XCTAssertEqual(draft.parentID, originalVersionID)
                        XCTAssertEqual(try state.themeEvidence(themeID: themeID, versionID: draft.id), themeFeedback)
                        let examples = try state.approvedExamples(themeID: themeID, versionID: draft.id)
                        XCTAssertEqual(examples.count, 1)
                        let example = try XCTUnwrap(examples.first)
                        XCTAssertEqual(example.themeID, themeID)
                        XCTAssertEqual(example.gradeID, gradeID)
                        XCTAssertEqual(example.sourceAssetID, before.clip.sourceAssetID)
                        XCTAssertEqual(example.sourcePreviewDigest, sourceDigest)
                        XCTAssertEqual(example.resultPreviewDigest, resultDigest)
                        XCTAssertEqual(example.descriptorDigest, descriptorDigest)
                        XCTAssertEqual(snapshot.examples, adopted ? examples : before.examples)
                    } else {
                        XCTAssertEqual(snapshot.examples, before.examples)
                    }

                    if setupCommitted {
                        let status = try state.rememberStatus(macroID: macroID)
                        XCTAssertEqual(status.state, adopted ? .succeeded : .running)
                        XCTAssertEqual(status.nextStep, steps + 1)
                        XCTAssertEqual(status.themeVersionID, draft?.id)
                        XCTAssertEqual(status.projectRevision, snapshot.project.revision)
                        XCTAssertEqual(try state.pendingRemember(projectID: projectID), adopted ? [] : [status])
                        XCTAssertEqual(try state.artifact(digest: sourceDigest), source)
                        XCTAssertEqual(try state.artifact(digest: resultDigest), result)
                        XCTAssertEqual(try state.artifact(digest: descriptorDigest), canonicalDescriptor)
                    } else {
                        XCTAssertThrowsError(try state.rememberStatus(macroID: macroID)) { error in
                            guard case .missing = error as? PersistenceError else {
                                return XCTFail("Expected no Remember workflow, got \(error)")
                            }
                        }
                        XCTAssertTrue(try state.pendingRemember(projectID: projectID).isEmpty)
                        for digest in [sourceDigest, resultDigest, descriptorDigest] { assertArtifactMissing(state, digest: digest) }
                    }
                    try state.verifyIntegrity()
                }

                try interruptWrite(at: boundary, expecting: writes, root: root) { state in
                    _ = try remember(state, input: descriptor)
                }
                let committedSteps = writes.prefix(boundary + 1).count { checkpoint in
                    if case .afterThemeStep = checkpoint { return true }
                    return false
                }
                let reopened = try ProjectCoordinator(root: root)
                try assertDurableState(reopened, setupCommitted: boundary >= setupWrites.count, steps: committedSteps)
                let saved = try remember(reopened, input: descriptor)
                XCTAssertEqual(saved.state, .succeeded)
                XCTAssertEqual(saved.macroID, macroID)
                let replayed = try ProjectCoordinator(root: root)
                XCTAssertEqual(try remember(replayed, input: descriptor), saved)
                XCTAssertEqual(try replayed.resumeRemember(macroID: macroID), saved)
                XCTAssertThrowsError(try remember(replayed, input: Data("{}".utf8))) {
                    XCTAssertEqual($0 as? PersistenceError, .conflict("IDEMPOTENCY_MISMATCH"))
                }
                try assertDurableState(replayed, setupCommitted: true, steps: 5)
            }
        }
    }

    func testRememberCanResumeAfterTheThemeActivatedAndProjectChanged() throws {
        try withTemporaryLibrary { root in
            enum Interrupted: Error { case afterActivation }
            var interrupt = false
            let state = try ProjectCoordinator(root: root) { checkpoint in
                if interrupt, checkpoint == .afterThemeStep(4) { throw Interrupted.afterActivation }
            }
            let fixture = try importFixture(state, root: root)
            let macro = UUIDv7.make()
            interrupt = true
            XCTAssertThrowsError(try state.rememberGrade(projectID: fixture.project.id, expectedRevision: 2,
                                                         clipID: fixture.clip.id, gradeID: fixture.clip.workingGradeID,
                                                         sourcePreview: fixture.png, resultPreview: fixture.png,
                                                         descriptor: Data("{}".utf8), macroID: macro))
            XCTAssertEqual(try state.rememberStatus(macroID: macro).nextStep, 5)
            XCTAssertEqual(try state.feedback(projectID: fixture.project.id).filter { $0.scope == .theme }.count, 1)
            XCTAssertTrue(try state.approvedExamples(projectID: fixture.project.id).isEmpty)

            let reopened = try ProjectCoordinator(root: root)
            var adjusted = fixture.recipe
            adjusted.globalOps.exposureEV = 1
            _ = try reopened.commitManualGrade(projectID: fixture.project.id, expectedRevision: 3, clipID: fixture.clip.id,
                                                baseGradeID: fixture.clip.workingGradeID, recipe: adjusted)
            XCTAssertEqual(try reopened.resumeRemember(macroID: macro).state, .pendingAdoption)
            XCTAssertEqual(try reopened.resumeRemember(macroID: macro, expectedProjectRevision: 4).state, .succeeded)
            XCTAssertEqual(try reopened.feedback(projectID: fixture.project.id).filter { $0.scope == .theme }.count, 1)
        }
    }

    func testReviewedPredecessorChangeKeepsExistingRuleAndSingleExampleEvidence() throws {
        try withTemporaryLibrary { root in
            enum Interrupted: Error { case afterDraft }
            var interrupt = false
            let state = try ProjectCoordinator(root: root) { checkpoint in
                if interrupt, checkpoint == .afterThemeStep(2) { throw Interrupted.afterDraft }
            }
            let fixture = try importFixture(state, root: root)
            let macro = UUIDv7.make()
            interrupt = true
            XCTAssertThrowsError(try state.rememberGrade(projectID: fixture.project.id, expectedRevision: 2,
                                                         clipID: fixture.clip.id, gradeID: fixture.clip.workingGradeID,
                                                         sourcePreview: fixture.png, resultPreview: fixture.png,
                                                         descriptor: Data("{}".utf8), macroID: macro))
            let reopened = try ProjectCoordinator(root: root)
            let rule = ThemeRuleInput(target: "saturation", preference: "Prefer quieter colours")
            let changed = try reopened.confirmThemeRule(themeID: fixture.project.themeID,
                                                        expectedVersionID: fixture.project.themeVersionID, rule: rule)
            let newHeader = try XCTUnwrap(changed.themeVersionID)
            XCTAssertEqual(try reopened.resumeRemember(macroID: macro).state, .pendingPredecessor)
            XCTAssertEqual(try reopened.resumeRemember(macroID: macro).state, .pendingPredecessor)
            let adopted = try reopened.resumeRemember(macroID: macro, expectedThemeVersionID: newHeader)
            XCTAssertEqual(adopted.state, .succeeded)
            let rebased = try XCTUnwrap(adopted.themeVersionID)
            XCTAssertEqual(try reopened.themeRules(themeID: fixture.project.themeID, versionID: rebased).map(\.input), [rule])
            XCTAssertEqual(try reopened.feedback(projectID: fixture.project.id).filter { $0.scope == .theme }.count, 1)
            XCTAssertEqual(try reopened.approvedExamples(projectID: fixture.project.id).count, 1)
        }
    }

    func testVideoOccurrenceBindsExactPresentationIndexAndSourceIdentity() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Video")
            let project = try state.createProject(name: "VFR", themeID: theme.id)
            let source = root.appending(path: "Fixture.mov")
            let storedBytes = Data("Canonical coordinator test source bytes".utf8)
            try storedBytes.write(to: source)
            let start = try RationalTime(ticks: 3, timescale: 1000)
            let end = try RationalTime(ticks: 63, timescale: 1000)
            let index = Data("""
                {"schema_version":"1.0.0","samples":[
                    {"sample_index":0,"pts":{"ticks":"3","timescale":1000},"duration":{"ticks":"1","timescale":50},
                     "decode_sample_reference":1,"is_sync_sample":true},
                    {"sample_index":1,"pts":{"ticks":"23","timescale":1000},"duration":{"ticks":"1","timescale":25},
                     "decode_sample_reference":0,"is_sync_sample":false}
                ]}
                """.utf8)
            let input = VideoAssetInput(url: source, width: 320, height: 240, sourceStart: start, sourceEnd: end,
                                        frameIndex: index, codec: "h264", bitDepth: 8,
                                        expectedSourceDigest: ContentDigest.sha256(storedBytes))
            let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
            let receipt = try state.importVideo(projectID: project.id, expectedRevision: 1, asset: input, recipe: recipe)
            XCTAssertEqual(receipt.afterRevision, 2)
            let asset = try state.asset(id: input.id)
            XCTAssertEqual(asset.mediaKind, .video)
            XCTAssertEqual(asset.sourceRange?.start, start)
            XCTAssertEqual(asset.sourceRange?.end, end)
            XCTAssertEqual(try state.clipSourceRange(clipID: input.clipID), asset.sourceRange)
            XCTAssertEqual(try state.shots(assetID: input.id).map(\.range), [asset.sourceRange])
            let persisted = try state.artifact(digest: XCTUnwrap(asset.frameIndexDigest))
            XCTAssertEqual(persisted, try CanonicalJSON.canonicalize(index))
            XCTAssertEqual(try state.sourceURL(assetID: input.id).lastPathComponent, source.lastPathComponent)
            let instruction = try state.recordInstruction(projectID: project.id, expectedRevision: 2, clipID: input.clipID,
                                                          text: "Keep the original.", scope: .shot)
            XCTAssertEqual(instruction.afterRevision, 3)
            XCTAssertEqual(try state.feedback(projectID: project.id).last?.kind, "user_utterance")
            let split = try state.setShotMap(projectID: project.id, expectedRevision: 3, clipID: input.clipID, cutSamples: [1])
            XCTAssertEqual(split.afterRevision, 4)
            let reopened = try ProjectCoordinator(root: root)
            let map = try XCTUnwrap(reopened.currentShotMap(projectID: project.id, clipID: input.clipID))
            XCTAssertEqual(map.cutSamples, [1])
            XCTAssertEqual(map.shots.map(\.range.start), [start, try RationalTime(ticks: 23, timescale: 1000)])
            XCTAssertEqual(map.shots.last?.range.end, end)
            XCTAssertThrowsError(try reopened.setShotMap(projectID: project.id, expectedRevision: 4, clipID: input.clipID, cutSamples: [2]))
            let reference = try reopened.importReferenceVideo(projectID: project.id, expectedRevision: 4, asset: input)
            XCTAssertEqual(reference.afterRevision, 4)
            let frame = ReferenceInput(sourceAssetID: input.id, imagePNG: try fixturePNG(), width: 2, height: 2, sampleIndex: 1)
            let selection = try reopened.setReferenceSelection(projectID: project.id, expectedRevision: 4, references: [frame])
            XCTAssertEqual(selection.afterRevision, 5)
            let savedFrame = try XCTUnwrap(reopened.referenceSelection(projectID: project.id).first)
            XCTAssertEqual(savedFrame.mediaKind, .video)
            XCTAssertEqual(savedFrame.sampleIndex, 1)
            XCTAssertEqual(savedFrame.sourceTime, try RationalTime(ticks: 23, timescale: 1000))
            XCTAssertEqual(savedFrame.frameIndexDigest, asset.frameIndexDigest)
            XCTAssertEqual(try Data(contentsOf: source), storedBytes)
            try reopened.verifyIntegrity()
        }
    }

    func testReferenceImportAndSelectionAreScopedAndVersioned() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let fixture = try importFixture(state, root: root)
            let other = try state.createProject(name: "Other", themeID: fixture.project.themeID)
            let reference = StillAssetInput(url: fixture.sourceURL, width: 2, height: 2, profile: .sRGB)
            let membership = try state.importReference(projectID: fixture.project.id, expectedRevision: 2, asset: reference)
            XCTAssertEqual(membership.afterRevision, 2)
            let selection = ReferenceInput(sourceAssetID: reference.id, imagePNG: fixture.png, width: 2, height: 2,
                                           facets: ["palette", "contrast"], strength: 0.5)
            XCTAssertThrowsError(try state.setReferenceSelection(projectID: other.id, expectedRevision: 1, references: [selection]))
            let first = try state.setReferenceSelection(projectID: fixture.project.id, expectedRevision: 2, references: [selection])
            XCTAssertEqual(first.afterRevision, 3)
            let saved = try state.referenceSelection(projectID: fixture.project.id)
            XCTAssertEqual(saved.first?.facets, ["palette", "contrast"])
            XCTAssertEqual(saved.first?.strength, 0.5)
            _ = try state.setReferenceSelection(projectID: fixture.project.id, expectedRevision: 3, references: [])
            XCTAssertTrue(try state.referenceSelection(projectID: fixture.project.id).isEmpty)
            XCTAssertEqual(try state.referenceSelection(projectID: fixture.project.id, versionID: XCTUnwrap(first.referenceSelectionID)), saved)
            XCTAssertTrue(try state.approvedExamples(projectID: fixture.project.id).isEmpty)
        }
    }

    func testUndoAndRedoFollowPersistedBranchesAcrossReopen() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let fixture = try importFixture(state, root: root)
            var warm = fixture.recipe
            warm.globalOps.warmth = 0.5
            let saved = try state.commitManualGrade(projectID: fixture.project.id, expectedRevision: 2, clipID: fixture.clip.id,
                                                    baseGradeID: fixture.clip.workingGradeID, recipe: warm)
            _ = try state.undoGrade(projectID: fixture.project.id, expectedRevision: 3, clipID: fixture.clip.id)
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertTrue(try reopened.canRedoGrade(clipID: fixture.clip.id))
            let restored = try reopened.redoGrade(projectID: fixture.project.id, expectedRevision: 4, clipID: fixture.clip.id)
            XCTAssertEqual(restored.gradeID, saved.gradeID)
            XCTAssertEqual(try reopened.recipe(gradeID: XCTUnwrap(restored.gradeID)), warm)
            XCTAssertFalse(try reopened.canRedoGrade(clipID: fixture.clip.id))
        }
    }

    func testThemeDuplicationCopiesRulesWithFreshEvidenceAndRevocationPreservesPriorVersion() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Summer")
            let project = try state.createProject(name: "Keep pin", themeID: theme.id)
            let rule = ThemeRuleInput(target: "specific_parameter", preference: "A restrained saturation",
                                      parameterPath: "/global_ops/5/params/amount", constraintOperator: "maximum", constraintValue: 0.8)
            let confirmed = try state.confirmThemeRule(themeID: theme.id, expectedVersionID: theme.currentVersionID, rule: rule)
            let updated = try XCTUnwrap(confirmed.themeVersionID)
            let conflicting = ThemeRuleInput(target: "specific_parameter", preference: "High saturation",
                                             parameterPath: "/global_ops/5/params/amount", constraintOperator: "minimum", constraintValue: 1)
            XCTAssertThrowsError(try state.confirmThemeRule(themeID: theme.id, expectedVersionID: updated, rule: conflicting))
            let duplicate = try state.duplicateTheme(sourceThemeID: theme.id, sourceVersionID: updated, name: "Copy rules")
            let originalRules = try state.themeRules(themeID: theme.id, versionID: updated)
            let copy = try state.themeRules(themeID: duplicate.id, versionID: duplicate.currentVersionID)
            XCTAssertEqual(copy.map(\.input), [rule])
            XCTAssertNotEqual(copy.first?.confirmationID, originalRules.first?.confirmationID)
            XCTAssertEqual(copy.first?.copiedFromRuleID, originalRules.first?.id)
            XCTAssertEqual(copy.first?.copiedFromThemeID, theme.id)
            XCTAssertTrue(try state.approvedExamples(themeID: duplicate.id, versionID: duplicate.currentVersionID).isEmpty)
            XCTAssertEqual(try state.project(id: project.id).themeVersionID, theme.currentVersionID)

            let revoked = try state.revokeFeedback(themeID: theme.id, expectedVersionID: updated,
                                                    feedbackID: XCTUnwrap(confirmed.feedbackID), reason: "Changed my mind")
            let newVersion = try XCTUnwrap(revoked.themeVersionID)
            XCTAssertTrue(try state.themeRules(themeID: theme.id, versionID: newVersion).isEmpty)
            XCTAssertEqual(try state.themeRules(themeID: theme.id, versionID: updated), originalRules)
            XCTAssertEqual(try state.themeEvidence(themeID: theme.id, versionID: newVersion).map(\.kind), ["feedback_revoked"])
            XCTAssertEqual(try state.themeVersions(themeID: theme.id).map(\.ordinal), [3, 2, 1])

            let archive = try state.archiveTheme(themeID: theme.id, expectedMetadataRevision: 1)
            XCTAssertTrue(archive.archived)
            XCTAssertThrowsError(try state.renameTheme(themeID: theme.id, expectedMetadataRevision: 1, name: "stale"))
            XCTAssertEqual(try state.project(id: project.id).themeVersionID, theme.currentVersionID)
        }
    }

    func testCancellationWinsLateCompletionAndReopenInterruptsRunningAttempt() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let fixture = try importFixture(state, root: root)
            let cancelled = try state.beginJob(projectID: fixture.project.id, expectedRevision: 2,
                                               method: "planner.propose", input: Data("{}".utf8))
            XCTAssertEqual(try state.cancelJob(cancelled), .cancelRequested)
            let late = Data("late".utf8)
            XCTAssertEqual(try state.finishJob(cancelled, output: late), .cancelled)
            XCTAssertThrowsError(try state.artifact(digest: ContentDigest.sha256(late)))
            XCTAssertEqual(try state.cancelJob(cancelled), .cancelled)
            let restarting = try state.beginJob(projectID: fixture.project.id, expectedRevision: 2,
                                                method: "planner.propose", input: Data("{}".utf8))
            _ = consume state
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.jobState(restarting), .interrupted)
            XCTAssertEqual(try reopened.finishJob(restarting, output: Data("late".utf8)), .interrupted)
            let retry = try reopened.retryJob(restarting)
            XCTAssertEqual(retry.jobID, restarting.jobID)
            XCTAssertNotEqual(retry.attemptID, restarting.attemptID)
            XCTAssertEqual(try reopened.jobInput(retry), Data("{}".utf8))
            let fresh = Data("fresh".utf8)
            XCTAssertEqual(try reopened.finishJob(retry, output: fresh), .succeeded)
            XCTAssertEqual(try reopened.cancelJob(retry), .succeeded)
            XCTAssertEqual(try reopened.artifact(digest: ContentDigest.sha256(fresh)), fresh)
            XCTAssertEqual(try reopened.jobState(restarting), .interrupted)
            XCTAssertEqual(try reopened.project(id: fixture.project.id).revision, 2)
            let queued = try reopened.enqueueJob(projectID: fixture.project.id, expectedRevision: 2, method: "planner.propose", input: Data("{}".utf8))
            XCTAssertEqual(try reopened.jobState(queued), .queued)
            XCTAssertEqual(try reopened.cancelJob(queued), .cancelled)
            XCTAssertEqual(try reopened.startJob(queued), .cancelled)
            XCTAssertEqual(try reopened.clip(id: fixture.clip.id), fixture.clip)
            let saved = try ProjectCoordinator(root: root)
            XCTAssertEqual(try saved.jobState(retry), .succeeded)
            XCTAssertEqual(try saved.artifact(digest: ContentDigest.sha256(fresh)), fresh)
            XCTAssertEqual(try saved.clip(id: fixture.clip.id), fixture.clip)
        }
    }

    func testUnknownWorkerMethodLeavesNoJobInputOrGradeChange() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let fixture = try importFixture(state, root: root)
            let input = Data("unknown-method fixture".utf8)
            XCTAssertThrowsError(try state.beginJob(projectID: fixture.project.id, expectedRevision: 2,
                                                   method: "CommitManualGrade", input: input)) {
                XCTAssertEqual($0 as? PersistenceError, .invalid("Unsupported job method or oversized job input"))
            }
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.project(id: fixture.project.id).revision, 2)
            XCTAssertEqual(try reopened.clip(id: fixture.clip.id), fixture.clip)
            XCTAssertEqual(try reopened.grades(clipID: fixture.clip.id).count, 1)
            XCTAssertEqual(try reopened.recipe(gradeID: fixture.clip.workingGradeID), fixture.recipe)
            XCTAssertThrowsError(try reopened.artifact(digest: ContentDigest.sha256(input)))
            try reopened.verifyIntegrity()
        }
    }

    func testLinkedProjectBundleReopensGradeAfterExactRelink() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root)
            var adapted = fixture.recipe
            adapted.globalOps.exposureEV = -1
            let saved = try state.commitManualGrade(projectID: fixture.project.id, expectedRevision: 2, clipID: fixture.clip.id,
                                                    baseGradeID: fixture.clip.workingGradeID, recipe: adapted)
            let gradeID = try XCTUnwrap(saved.gradeID)
            let bundle = root.appending(path: "Grade.themegrade")
            let exported = try state.exportProjectBundle(projectID: fixture.project.id, to: bundle, mediaPolicy: .linked)
            XCTAssertEqual(exported.linkedAssetIDs, [fixture.clip.sourceAssetID])
            XCTAssertFalse(FileManager.default.fileExists(atPath: bundle.appending(path: "themegrade.sqlite3").path))
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            let received = try imported.importBundle(from: bundle)
            XCTAssertEqual(received, exported)
            XCTAssertEqual(try imported.recipe(gradeID: gradeID), adapted)
            XCTAssertThrowsError(try imported.sourceURL(assetID: fixture.clip.sourceAssetID))
            let wrong = root.appending(path: "different.png")
            try Data(repeating: 3, count: fixture.png.count).write(to: wrong)
            XCTAssertThrowsError(try imported.relinkAsset(projectID: fixture.project.id, expectedRevision: 3,
                                                          assetID: fixture.clip.sourceAssetID, url: wrong))
            _ = try imported.relinkAsset(projectID: fixture.project.id, expectedRevision: 3,
                                         assetID: fixture.clip.sourceAssetID, url: fixture.sourceURL)
            XCTAssertEqual(try imported.sourceData(assetID: fixture.clip.sourceAssetID), fixture.png)
            try imported.verifyIntegrity()
        }
    }

    func testBundleIncludesThemeEvidenceAndManagedOriginalClosure() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root)
            let changed = try state.rememberGrade(projectID: fixture.project.id, expectedRevision: 2, clipID: fixture.clip.id,
                                                  gradeID: fixture.clip.workingGradeID, sourcePreview: fixture.png,
                                                  resultPreview: fixture.png, descriptor: Data("{}".utf8))
            XCTAssertEqual(changed.state, .succeeded)
            let project = try state.createProject(name: "Pinned evidence", themeID: fixture.project.themeID)
            let unrelated = try state.createTheme(name: "Private unrelated look")
            _ = try state.pinTheme(projectID: fixture.project.id, expectedRevision: changed.projectRevision,
                                   themeID: unrelated.id, themeVersionID: unrelated.currentVersionID)
            let bundle = root.appending(path: "Pair.themegrade")
            _ = try state.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            let bundleResult = try imported.importBundle(from: bundle)
            XCTAssertTrue(bundleResult.linkedAssetIDs.isEmpty)
            XCTAssertEqual(try imported.projects().map(\.id), [project.id])
            XCTAssertEqual(try imported.themes().map(\.id), [fixture.project.themeID])
            let example = try XCTUnwrap(imported.approvedExamples(projectID: project.id).first)
            XCTAssertEqual(example.gradeID, fixture.clip.workingGradeID)
            XCTAssertEqual(try imported.recipe(gradeID: example.gradeID), fixture.recipe)
            XCTAssertEqual(try imported.sourceData(assetID: example.sourceAssetID), fixture.png)
            XCTAssertEqual(try imported.importBundle(from: bundle), bundleResult)
            try imported.verifyIntegrity()
        }
    }

    func testBundleRejectsTamperedObjectBeforeProjectPublication() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root)
            let bundle = root.appending(path: "Broken.themegrade")
            _ = try state.exportProjectBundle(projectID: fixture.project.id, to: bundle)
            let probe = try state.asset(id: fixture.clip.sourceAssetID).probeDigest
            let object = bundle.appending(path: "objects/sha256/\(probe.prefix(2))/\(probe.dropFirst(2).prefix(2))/\(probe)")
            let length = try Data(contentsOf: object).count
            try Data(repeating: 0, count: length).write(to: object)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            XCTAssertThrowsError(try imported.importBundle(from: bundle))
            XCTAssertTrue(try imported.projects().isEmpty)
        }
    }

    func testBundleRejectsUnavailableAndMalformedEnginesBeforeImport() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root)
            let bundle = root.appending(path: "Grade.themegrade")
            _ = try state.exportProjectBundle(projectID: fixture.project.id, to: bundle)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            let unsupported: JSONValue = .array([.string("future-colour-engine")])
            try rewriteBundleManifest(bundle, key: "required_engine_versions", value: unsupported)
            XCTAssertThrowsError(try imported.importBundle(from: bundle)) {
                XCTAssertEqual($0 as? PersistenceError, .invalid("This bundle requires a colour engine unavailable in this build"))
            }
            XCTAssertTrue(try imported.projects().isEmpty)

            let malformed: JSONValue = .array([.string(RecipeV1.engineVersion), .null])
            try rewriteBundleManifest(bundle, key: "required_engine_versions", value: malformed)
            XCTAssertThrowsError(try imported.importBundle(from: bundle)) {
                XCTAssertEqual($0 as? PersistenceError, .invalid("Bundle engine requirements must be a nonempty list of unique names"))
            }
            XCTAssertTrue(try imported.projects().isEmpty)
        }
    }

    func testBundleBudgetCountsCatalogueAndMediaAndRequiresAllObjects() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root)
            let bundle = root.appending(path: "Grade.themegrade")
            _ = try state.exportProjectBundle(projectID: fixture.project.id, to: bundle, mediaPolicy: .includeSources)
            let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
            let files = try XCTUnwrap(FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: keys))
            var totalBytes: Int64 = 0
            for case let file as URL in files {
                let facts = try file.resourceValues(forKeys: Set(keys))
                if facts.isRegularFile == true { totalBytes += try Int64(XCTUnwrap(facts.fileSize)) }
            }
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            XCTAssertThrowsError(try imported.importBundle(from: bundle, maxBytes: totalBytes - 1))
            XCTAssertTrue(try imported.projects().isEmpty)

            let probe = try state.asset(id: fixture.clip.sourceAssetID).probeDigest
            let object = bundle.appending(path: "objects/sha256/\(probe.prefix(2))/\(probe.dropFirst(2).prefix(2))/\(probe)")
            let savedBytes = try Data(contentsOf: object)
            try FileManager.default.removeItem(at: object)
            XCTAssertThrowsError(try imported.importBundle(from: bundle, maxBytes: totalBytes)) {
                XCTAssertEqual($0 as? PersistenceError, .missing("Required bundle file"))
            }
            XCTAssertTrue(try imported.projects().isEmpty)

            try savedBytes.write(to: object)
            XCTAssertEqual(try imported.importBundle(from: bundle, maxBytes: totalBytes).projectID, fixture.project.id)
            XCTAssertEqual(try imported.sourceData(assetID: fixture.clip.sourceAssetID), fixture.png)
            try imported.verifyIntegrity()
        }
    }

    func testBundleRejectsAnOversizedObjectCatalogueBeforePublication() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root)
            let bundle = root.appending(path: "Large.themegrade")
            _ = try state.exportProjectBundle(projectID: fixture.project.id, to: bundle)
            let prefix = String(repeating: "0", count: 58)
            let oversized: JSONValue = .array((0...100_000).map { .string(prefix + String(format: "%06x", $0)) })
            try rewriteBundleManifest(bundle, key: "object_digests", value: oversized)

            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            XCTAssertThrowsError(try imported.importBundle(from: bundle)) { error in
                XCTAssertTrue(error.localizedDescription.contains("100,000 objects"), error.localizedDescription)
            }
            XCTAssertTrue(try imported.projects().isEmpty)
        }
    }

    func testOnlineBackupReopensPinnedRecipeAndItsArtifacts() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let fixture = try importFixture(state, root: root)
            var recipe = fixture.recipe
            recipe.globalOps.contrast = 1.2
            let saved = try state.commitManualGrade(projectID: fixture.project.id, expectedRevision: 2,
                                                    clipID: fixture.clip.id, baseGradeID: fixture.clip.workingGradeID, recipe: recipe)
            let backup = root.appending(path: "Backup")
            try state.makeBackup(to: backup)
            let unlocked = try ProjectCoordinator(root: backup)
            XCTAssertEqual(try unlocked.recipe(gradeID: XCTUnwrap(saved.gradeID)), recipe)
            XCTAssertEqual(try unlocked.sourceData(assetID: fixture.clip.sourceAssetID), fixture.png)
            try unlocked.verifyIntegrity()
        }
    }

    func testArtifactAuthorizationRejectsTraversalSymlinkAndDigestMismatch() throws {
        try withTemporaryLibrary { root in
            let state = try ProjectCoordinator(root: root.appending(path: "library"))
            let allowed = root.appending(path: "job")
            try FileManager.default.createDirectory(at: allowed, withIntermediateDirectories: false)
            let bytes = Data("fixture".utf8)
            let outside = root.appending(path: "outside")
            try bytes.write(to: outside)
            try bytes.write(to: allowed.appending(path: "input"))
            try FileManager.default.createSymbolicLink(at: allowed.appending(path: "symlink"), withDestinationURL: outside)
            let digest = ContentDigest.sha256(bytes)
            func verify(_ path: String, digest hash: String? = nil) throws -> Data {
                try state.verifyJobArtifact(root: allowed, relativePath: path, sha256: hash ?? digest, byteLength: Int64(bytes.count))
            }
            XCTAssertEqual(try verify("input"), bytes)
            XCTAssertThrowsError(try verify("../outside"))
            XCTAssertThrowsError(try verify("symlink"))
            XCTAssertThrowsError(try verify("input", digest: String(repeating: "0", count: 64)))
        }
    }

    private func rewriteBundleManifest(_ bundle: URL, key: String, value: JSONValue) throws {
        let manifestURL = bundle.appending(path: "manifest.json")
        let checksumsURL = bundle.appending(path: "checksums.json")
        let decoder = JSONDecoder()
        var manifest = try decoder.decode([String: JSONValue].self, from: Data(contentsOf: manifestURL))
        manifest[key] = value
        let bytes = try CanonicalJSON.encode(manifest)
        try bytes.write(to: manifestURL)
        var sums = try decoder.decode([String: JSONValue].self, from: Data(contentsOf: checksumsURL))
        guard case var .object(files)? = sums["files"] else {
            throw PersistenceError.corrupt("Missing fixture checksum catalogue")
        }
        files["manifest.json"] = .string(ContentDigest.sha256(bytes))
        sums["files"] = .object(files)
        try CanonicalJSON.encode(sums).write(to: checksumsURL)
    }

    private func prepareManagedCopyRetirement(_ state: ProjectCoordinator, projectID: UUID, assetID: UUID,
                                               external: URL) throws -> ManagedCopyRetirementCandidate {
        let project = try state.project(id: projectID)
        _ = try state.relinkAsset(projectID: projectID, expectedRevision: project.revision, assetID: assetID, url: external)
        let relinked = try state.project(id: projectID)
        _ = try state.removeProject(projectID: projectID, expectedRevision: relinked.revision)
        return try XCTUnwrap(state.managedCopiesForRetirement(projectID: projectID).first)
    }

    private struct GradingState: Equatable {
        let project: ProjectRecord
        let clip: ClipRecord
        let grades: [GradeRecord]
        let recipes: [RecipeV1]
        let feedback: [FeedbackRecord]
        let examples: [ApprovedExampleRecord]
    }

    private func gradingState(_ state: ProjectCoordinator, projectID: UUID, clipID: UUID) throws -> GradingState {
        let grades = try state.grades(clipID: clipID)
        return try GradingState(project: state.project(id: projectID), clip: state.clip(id: clipID), grades: grades,
            recipes: grades.map { try state.recipe(gradeID: $0.id) },
            feedback: state.feedback(projectID: projectID), examples: state.approvedExamples(projectID: projectID))
    }

    private func approvedBaseline(in root: URL) throws -> (sourceURL: URL, png: Data, state: GradingState) {
        let state = try ProjectCoordinator(root: root)
        let fixture = try importFixture(state, root: root)
        let project = try state.project(id: fixture.project.id)
        _ = try state.approveGrade(projectID: project.id, expectedRevision: project.revision,
            clipID: fixture.clip.id, gradeID: fixture.clip.workingGradeID)
        return (fixture.sourceURL, fixture.png, try gradingState(state, projectID: project.id, clipID: fixture.clip.id))
    }

    private func approvalFixture(in root: URL) throws -> GradingState {
        let (_, _, baseline) = try approvedBaseline(in: root)
        let state = try ProjectCoordinator(root: root)
        var recipe = try XCTUnwrap(baseline.recipes.first)
        recipe.globalOps.exposureEV = 0.5
        _ = try state.commitManualGrade(projectID: baseline.project.id, expectedRevision: baseline.project.revision,
            clipID: baseline.clip.id, baseGradeID: baseline.clip.workingGradeID, recipe: recipe)
        return try gradingState(state, projectID: baseline.project.id, clipID: baseline.clip.id)
    }

    private func interruptWrite(at boundary: Int, expecting writes: [PersistenceCheckpoint], root: URL,
                                perform: (ProjectCoordinator) throws -> Void) throws {
        var seen: [PersistenceCheckpoint] = []
        let state = try ProjectCoordinator(root: root) { checkpoint in
            seen.append(checkpoint)
            if seen.count == boundary + 1 { throw PersistenceError.diskFull }
        }
        let label = "Checkpoint \(boundary + 1): \(writes[boundary])"
        XCTAssertThrowsError(try perform(state), label) {
            XCTAssertEqual($0 as? PersistenceError, .diskFull, label)
        }
        XCTAssertEqual(seen, Array(writes.prefix(boundary + 1)), label)
    }

    private func assertArtifactMissing(_ state: ProjectCoordinator, digest: String) {
        XCTAssertThrowsError(try state.artifact(digest: digest)) { error in
            guard case .missing = error as? PersistenceError else {
                return XCTFail("Expected unavailable artifact \(digest), got \(error)")
            }
        }
    }

    private func withTemporaryLibrary(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root)
    }

    private func importFixture(_ state: ProjectCoordinator, root: URL, managed: Bool = false, permissions: Int? = nil) throws
    -> (project: ProjectRecord, clip: ClipRecord, recipe: RecipeV1, png: Data, sourceURL: URL) {
        let theme = try state.createTheme(name: "Summer")
        let project = try state.createProject(name: "First still", themeID: theme.id)
        let url = root.appending(path: "Original.png")
        let png = try fixturePNG()
        try png.write(to: url)
        if let permissions {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
        let input = StillAssetInput(url: url, width: 2, height: 2, profile: .sRGB, managed: managed)
        let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
        let imported = try state.importStill(projectID: project.id, expectedRevision: 1, asset: input, recipe: recipe)
        XCTAssertEqual(imported.afterRevision, 2)
        return (project, try state.clip(id: input.clipID), recipe, png, url)
    }

    private func fixturePNG(red: CGFloat = 0.3) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0.45, blue: 0.7, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let png = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(png, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(png))
        return data as Data
    }
}
