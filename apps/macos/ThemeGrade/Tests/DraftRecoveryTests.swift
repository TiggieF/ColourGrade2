import Darwin
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N2: unsaved still, video and mask drafts survive the end of a session and return only as drafts.
@MainActor
struct DraftRecoveryTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Still imports need the local media capability check, which another test may not have finished yet.
    private func photo(in root: URL) async throws -> URL {
        _ = try await NativeCapabilities.current()
        let url = root.appending(path: "Source.png")
        var pixels = [Float]()
        for i in 0..<(32 * 32) { pixels += [0.6, Float(i % 32) / 32, 0.4, 1] }
        try StillMedia.encode(pixels, width: 32, height: 32, preset: .png).write(to: url)
        return url
    }

    private func launch(_ library: URL) -> (Studio, VideoStudio, DraftRecovery) {
        let studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        return (studio, video, DraftRecovery.start(studio: studio, video: video, interval: 0.05))
    }

    private func openedVideo(_ library: URL) async throws -> (Studio, VideoStudio, DraftRecovery) {
        let url = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                 subdirectory: "Fixtures"))
        let (studio, video, recovery) = launch(library)
        video.open(url)
        await video.operation?.value
        await video.frameTask?.value
        try #require(video.frameCount > 3 && video.canUseSource)
        return (studio, video, recovery)
    }

    /// Process death releases the journal lock. Releasing the journal does the same within one process.
    private func endSession(_ studio: Studio, _ video: VideoStudio? = nil) {
        studio.drafts?.flush()
        studio.drafts = nil
        video?.close()
    }

    private func journals(_ library: URL) -> [String] {
        let folder = library.appending(path: DraftJournal.folderName)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func stillDraftReturnsExactlyAndStaysUnsavedUntilSave() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let (studio, video, _) = launch(library)
        studio.importStill(try await photo(in: root))
        let clip = try #require(studio.clip, "Import failed: \(studio.error ?? "no error")")
        // A keyboard change or an unreleased drag leaves a draft until Save Grade.
        studio.edit { $0.exposureEV = 1; $0.saturation = 0.1 + 0.2 }
        endSession(studio, video)

        let (next, nextVideo, recovery) = launch(library)
        defer { withExtendedLifetime(nextVideo) {} }
        let state = try #require(next.coordinator)
        let project = try #require(next.project)
        let offer = try #require(recovery.offers.first)
        #expect(recovery.offers.count == 1 && recovery.presentingOffers && offer.outdated == nil)
        #expect(offer.changes.prefix(2) == ["Exposure 0.00 → 1.00 EV", "Saturation 1.00 → 0.30"])
        let evidence = try state.themeEvidence(themeID: project.themeID, versionID: project.themeVersionID).count

        recovery.restore(offer)
        #expect(next.clip?.id == clip.id && next.draft?.globalOps.exposureEV == 1)
        #expect(next.draft?.globalOps.saturation == 0.1 + 0.2)
        #expect(recovery.offers.isEmpty && !recovery.presentingOffers && recovery.showsRestoredStillActions)
        // A restored draft is not a version, an approval or theme evidence.
        #expect(try state.grades(clipID: clip.id).count == 1)
        #expect(try state.clip(id: clip.id).acceptedGradeID == nil && !next.canReviewStillGrade)
        #expect(try state.themeEvidence(themeID: project.themeID, versionID: project.themeVersionID).count == evidence)
        #expect(try state.approvedExamples(projectID: project.id).isEmpty)
        // This session now holds the draft in its own journal.
        recovery.flush()
        #expect(journals(library).count == 1 && recovery.snapshot().map(\.kind) == [.still])

        next.commitDraft(label: "Restored adjustment")
        #expect(try state.grades(clipID: clip.id).count == 2 && next.recipe?.globalOps.exposureEV == 1)
        recovery.flush()
        #expect(journals(library).isEmpty && !recovery.showsRestoredStillActions)
        try state.verifyIntegrity()
    }

    @Test func movedBaseOffersTheDraftForViewingOnly() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let (studio, video, _) = launch(library)
        studio.importStill(try await photo(in: root))
        try #require(studio.clip != nil, "Import failed: \(studio.error ?? "no error")")
        studio.edit { $0.exposureEV = 1 }
        endSession(studio, video)

        // Another process saves a new grade for the same photo before relaunch.
        let other = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        other.edit { $0.exposureEV = -1 }
        other.commitDraft()
        try #require(other.recipe?.globalOps.exposureEV == -1)

        let (next, nextVideo, recovery) = launch(library)
        defer { withExtendedLifetime(nextVideo) {} }
        let offer = try #require(recovery.offers.first)
        #expect(offer.outdated == "The saved grade changed after these edits.")
        // The summary compares the draft with the grade it was made against.
        #expect(offer.changes.first == "Exposure 0.00 → 1.00 EV")
        recovery.restore(offer)
        #expect(next.draft == nil && next.recipe?.globalOps.exposureEV == -1 && recovery.offers.count == 1)
        recovery.discard(offer)
        #expect(recovery.offers.isEmpty && journals(library).isEmpty)
    }

    @Test func videoOccurrenceDraftReturnsOnItsFramesAndStaysUnsaved() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let (studio, video, _) = try await openedVideo(library)
        let clip = try #require(video.clip)
        video.scope = .project
        video.seek(1)
        video.setRangeStart()
        video.seek(2)
        video.setRangeEnd()
        video.previewDraft(exposure: 1, saturation: 0.4)
        let draft = try #require(video.activeDraft)
        endSession(studio, video)

        let (next, nextVideo, recovery) = launch(library)
        let state = try #require(next.coordinator)
        let offer = try #require(recovery.offers.first)
        #expect(offer.outdated == nil && offer.changes.first == "Exposure +1.00 EV")
        recovery.restore(offer)
        nextVideo.synchronizeSelection()
        await nextVideo.operation?.value
        await nextVideo.frameTask?.value
        let restored = try #require(nextVideo.activeDraft)
        #expect(restored.clipID == clip.id && restored.frames == draft.frames && restored.anchor == draft.anchor)
        #expect(restored.exposureTrim == draft.exposureTrim && restored.saturationTrim == draft.saturationTrim)
        #expect(nextVideo.sample == 2 && nextVideo.exposure == 1 && nextVideo.saturation == 0.4)
        #expect(nextVideo.scope == .project && nextVideo.rangeStart == 1 && nextVideo.rangeEnd == 3)
        #expect(try state.grades(clipID: clip.id).count == 1 && !nextVideo.canExportVideo)

        #expect(nextVideo.applyGrade())
        #expect(try state.grades(clipID: clip.id).count == 2)
        next.drafts?.flush()
        #expect(journals(library).isEmpty)
        nextVideo.close()
    }

    @Test func unfinishedMaskDrawingReturnsToItsFrame() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let (studio, video, _) = try await openedVideo(library)
        video.seek(1)
        await video.frameTask?.value
        let editor = VideoMaskEditor()
        editor.load(video.manualMaskFrame, from: video)
        editor.add(.box(from: MaskPoint(x: 0.1, y: 0.1), to: MaskPoint(x: 0.5, y: 0.6)),
                   viewport: MaskViewRect(x: 0, y: 0, width: 160, height: 90))
        editor.name = "Face"
        let frame = try #require(editor.frame)
        try #require(editor.hasDrawing && editor.canSave)
        endSession(studio, video)

        let (next, nextVideo, recovery) = launch(library)
        let offer = try #require(recovery.offers.first)
        #expect(offer.outdated == nil && offer.changes == ["1 shape on frame 2", "Name: Face"])
        recovery.restore(offer)
        nextVideo.synchronizeSelection()
        await nextVideo.operation?.value
        await nextVideo.frameTask?.value
        #expect(nextVideo.sample == 1 && nextVideo.pendingMaskDrawing?.frame == frame)
        let resumed = VideoMaskEditor()
        resumed.load(nextVideo.manualMaskFrame, from: nextVideo)
        #expect(resumed.edits == editor.edits && resumed.name == "Face" && resumed.canSave)
        #expect(nextVideo.pendingMaskDrawing == nil && recovery.snapshot().map(\.kind) == [.mask])
        let project = try #require(next.project)
        #expect(try #require(next.coordinator).manualMasks(projectID: project.id, frame: frame).isEmpty)
        resumed.discardDraft()
        recovery.flush()
        #expect(journals(library).isEmpty)
        nextVideo.close()
    }

    @Test func failedJournalWriteShowsANoteAndEditingContinues() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let (studio, _, recovery) = launch(library)
        studio.importStill(try await photo(in: root))
        try #require(studio.clip != nil, "Import failed: \(studio.error ?? "no error")")
        let folder = library.appending(path: DraftJournal.folderName)
        try #require(chmod(folder.path, 0o500) == 0)
        defer { _ = chmod(folder.path, 0o700) }

        studio.edit { $0.exposureEV = 0.5 }
        recovery.flush()
        try await until { recovery.writeIssue != nil }
        #expect(recovery.writeIssue?.hasPrefix("Unsaved changes are not being backed up.") == true)
        #expect(studio.draft?.globalOps.exposureEV == 0.5)
        studio.commitDraft()
        let state = try #require(studio.coordinator)
        #expect(try state.grades(clipID: try #require(studio.clip).id).count == 2)
        try state.verifyIntegrity()

        _ = chmod(folder.path, 0o700)
        studio.edit { $0.exposureEV = 0.75 }
        recovery.flush()
        try await until { recovery.writeIssue == nil }
        #expect(journals(library).count == 1)
    }

    @Test func damagedJournalIsSetAsideWithANote() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let folder = library.appending(path: DraftJournal.folderName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not a journal".utf8).write(to: folder.appending(path: UUID().uuidString.lowercased() + ".json"))
        let (_, _, recovery) = launch(library)
        #expect(recovery.offers.isEmpty && !recovery.presentingOffers)
        #expect(recovery.notice == "A damaged draft file was set aside in Drafts/Unreadable.")
        #expect(journals(library).isEmpty)
        let aside = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Unreadable").path)
        #expect(aside.count == 1)
    }
}
