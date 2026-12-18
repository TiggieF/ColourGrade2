import AppKit
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N12: drag and drop, Open With, plain slider values, the curve and split tone, zoom and Paste Grade.
@MainActor
struct MacHabitsTests {
    // MARK: - N12-T01

    @Test func droppedFilesAreSortedByWhatCanBeImported() {
        let folder = URL(fileURLWithPath: "/tmp/Shoot", isDirectory: true)
        let urls = ["a.JPG", "b.png", "c.heic", "d.tif", "e.mov", "f.mp4", "g.txt", "h.mp3", "i"].map {
            URL(fileURLWithPath: "/tmp/" + $0)
        } + [folder]
        let media = DroppedMedia(urls)
        #expect(media.photos.map(\.lastPathComponent) == ["a.JPG", "b.png", "c.heic", "d.tif"])
        #expect(media.videos.map(\.lastPathComponent) == ["e.mov", "f.mp4"])
        #expect(media.unsupported.map(\.lastPathComponent) == ["g.txt", "h.mp3", "i", "Shoot"])
        #expect(DroppedMedia.names(Array(urls.prefix(4))) == "a.JPG, b.png and 2 more")
    }

    @Test func droppedPhotosAndAVideoImportThroughTheNormalPaths() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let video = VideoStudio(studio: studio)
        let notes = root.appending(path: "notes.txt")
        try Data("not media".utf8).write(to: notes)

        // Only unsupported files: nothing starts and the message names them.
        #expect(!studio.openFiles([notes], video: video))
        #expect(studio.error?.contains("can't open notes.txt") == true && studio.clips.isEmpty)

        // Two photos and a video: the photos import, then the video, into one project (N26).
        studio.error = nil
        let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                   subdirectory: "Fixtures"))
        let photos = try [photo("One", red: 0.3, in: root), photo("Two", red: 0.6, in: root)]
        #expect(studio.openFiles(photos + [movie], video: video))
        #expect(studio.isImporting)
        await studio.mixedImport?.value
        #expect(studio.clips.count == 3 && studio.status == "Imported 2 of 2 photos and 1 of 1 videos",
                Comment(rawValue: studio.error ?? studio.status))
        #expect(studio.error == nil && studio.asset?.mediaKind == .video)

        // A video on its own opens like Import Video.
        studio.error = nil
        #expect(studio.openFiles([movie], video: video))
        await video.operation?.value
        #expect(studio.clips.count == 4, Comment(rawValue: video.issue ?? studio.error ?? ""))
        #expect(studio.asset?.mediaKind == .video)
        video.close()

        // A photo dropped on the reference area becomes the reference; anything else is refused.
        studio.selectClip(studio.clips[0].id)
        #expect(!studio.dropReference(photos + [notes], video: video))
        #expect(studio.error == "Drop one photo to use as the reference.")
        studio.error = nil
        let target = try photo("Look", red: 0.8, in: root)
        #expect(studio.dropReference([target], video: video))
        await studio.importing?.value
        #expect(studio.primaryReference != nil && studio.error == nil)

        // While an import runs, a drop waits.
        let third = try photo("Three", red: 0.1, in: root)
        let running = studio.startStillImport(third)
        #expect(!studio.openFiles([third], video: video))
        #expect(studio.error == "Wait for the current task to finish, then drop the files again.")
        await running?.value

        // A right-click action on a photo that isn't open opens it and runs once its pixels are ready.
        studio.error = nil
        let other = try #require(studio.clips.prefix(2).first { $0.id != studio.clip?.id })
        var ran: [UUID?] = []
        studio.whenPhotoReady(other.id) { ran.append(studio.photo == nil ? nil : studio.clip?.id) }
        #expect(studio.clip?.id == other.id)
        try await waitUntil { !ran.isEmpty }
        #expect(ran == [other.id])
        studio.whenPhotoReady(other.id) { ran.append(studio.clip?.id) }
        #expect(ran == [other.id, other.id], "An open photo runs the action at once")
        studio.selectClip(studio.clips[0].id)
        try await waitUntil { studio.photo != nil }
        #expect(ran.count == 2, "The action runs once and is forgotten")
    }

    // MARK: - N12-T02

    @Test func finderCanOpenPhotosAndMoviesWithoutBecomingTheDefault() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Info.plist")
        let info = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
            as? [String: Any])
        let types = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        let declared = types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        #expect(Set(declared) == ["public.image", "public.movie"])
        #expect(types.allSatisfy { $0["LSHandlerRank"] as? String == "Alternate" && $0["CFBundleTypeRole"] as? String == "Viewer" })

        // Files opened before the window is ready wait, then arrive once; later ones go straight through.
        let delegate = ThemeGradeAppDelegate()
        let early = [URL(fileURLWithPath: "/tmp/a.jpg"), URL(fileURLWithPath: "/tmp/b.mov")]
        delegate.application(NSApplication.shared, open: early)
        var received: [[URL]] = []
        delegate.opened.attach { received.append($0) }
        let late = [URL(fileURLWithPath: "/tmp/c.png")]
        delegate.application(NSApplication.shared, open: late)
        #expect(received == [early, late])
    }

    // MARK: - N12-T04

    @Test func sliderValuesReadMinus100To100AroundNeutral() {
        for scale in [AdjustmentScale.warmth, .tint, .contrast, .saturation] {
            #expect(scale.reading(scale.neutral) == 0 && scale.text(scale.neutral) == "0")
            #expect(scale.reading(scale.bounds.lowerBound) == -100 && scale.reading(scale.bounds.upperBound) == 100)
            #expect(scale.text(scale.bounds.upperBound) == "+100" && scale.text(scale.bounds.lowerBound) == "−100")
            for typed in -100...100 {
                let value = try? #require(scale.value(typed: String(typed)))
                #expect(value.map { scale.reading($0).rounded() } == Double(typed))
                #expect(value.map { scale.value(typed: scale.text($0)) == $0 } == true)
            }
            #expect(scale.value(typed: "150") == scale.bounds.upperBound)
            #expect(scale.value(typed: "−40") == scale.value(typed: "-40"))
            #expect(scale.value(typed: "warm") == nil && scale.value(typed: "") == nil)
        }
        #expect(AdjustmentScale.contrast.value(typed: "+50") == 1.25)
        #expect(AdjustmentScale.saturation.value(typed: "-100") == 0)
        #expect(AdjustmentScale.exposure.text(0.5) == "+0.50 EV" && AdjustmentScale.exposure.text(-1.25) == "−1.25 EV")
        #expect(AdjustmentScale.exposure.value(typed: "0.5 EV") == 0.5 && AdjustmentScale.exposure.value(typed: "9") == 4)
        #expect(AdjustmentScale.lutStrength.text(0.6) == "60%" && AdjustmentScale.lutStrength.value(typed: "80%") == 0.8)
    }

    @Test func resettingAControlSavesItsNeutralValueOnly() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        studio.importStill(try photo("Source", red: 0.4, in: root))
        studio.edit { $0.warmth = 0.3; $0.contrast = 1.2 }
        studio.commitDraft(label: "Look")
        // What a double-click on Warmth does: set the neutral value and save.
        studio.edit { $0.warmth = AdjustmentScale.warmth.neutral }
        studio.commitDraft(label: "Warmth")
        #expect(studio.recipe?.globalOps.warmth == 0 && studio.recipe?.globalOps.contrast == 1.2)
        #expect(studio.workingVersion?.label == "Warmth")
    }

    // MARK: - N12-T05

    @Test func theCurveStaysInOrderAndSplitToneStaysInRange() throws {
        let curve = [0, 0.25, 0.5, 0.75, 1.0]
        #expect(ToneCurve.moving(curve, point: 2, to: 0.9) == [0, 0.25, 0.75, 0.75, 1])
        #expect(ToneCurve.moving(curve, point: 2, to: 0.1) == [0, 0.25, 0.25, 0.75, 1])
        #expect(ToneCurve.moving(curve, point: 0, to: -0.5) == curve)
        #expect(ToneCurve.moving(curve, point: 4, to: 0.6) == [0, 0.25, 0.5, 0.75, 0.75])
        #expect(ToneCurve.moving(curve, point: 1, to: 0.3) == [0, 0.3, 0.5, 0.75, 1])
        #expect((0...10).map { ToneCurve.point(nearInput: Double($0) / 10) } == [0, 0, 1, 1, 2, 2, 2, 3, 3, 4, 4])
        try OpsV1(curve: ToneCurve.moving(curve, point: 3, to: 0.2)).validated()

        for hue in stride(from: 0.0, to: 360, by: 15) {
            for amount in [0.1, 0.5, 1.0, 1.4] {
                let offsets = SplitTone.offsets(hue: hue, amount: amount)
                #expect(offsets.allSatisfy { abs($0) <= SplitTone.limit + 1e-15 })
                #expect(abs(offsets.reduce(0, +)) < 1e-15)
                let read = try #require(SplitTone.hueAndAmount(offsets))
                #expect(abs(read.amount - min(1, amount)) < 1e-12)
                #expect(abs(read.hue - hue) < 1e-9 || abs(read.hue - hue - 360) < 1e-9)
            }
        }
        let none = SplitTone.offsets(hue: 200, amount: 0)
        #expect(none == [0, 0, 0] && none.allSatisfy { $0.sign == .plus } && SplitTone.hueAndAmount(none) == nil)
        try OpsV1(shadowRGB: SplitTone.offsets(hue: 210, amount: 1), highlightRGB: SplitTone.offsets(hue: 40, amount: 1)).validated()

        // Moving a hue with no amount leaves the recipe as it was, so nothing is saved.
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        studio.importStill(try photo("Source", red: 0.4, in: root))
        let versions = studio.versions.count
        studio.edit { $0.shadowRGB = SplitTone.offsets(hue: 120, amount: 0) }
        studio.commitDraft(label: "Split Tone")
        #expect(studio.versions.count == versions)
        studio.edit { $0.highlightRGB = SplitTone.offsets(hue: 40, amount: 0.5) }
        studio.commitDraft(label: "Split Tone")
        #expect(studio.versions.count == versions + 1)
        #expect(studio.recipe?.globalOps.shadowRGB == [0, 0, 0] && studio.recipe?.globalOps.curve == curve)
    }

    // MARK: - N12-T06

    @Test func zoomStepsStayBetweenFitAnd800Percent() throws {
        var zoom: Double? = nil
        var seen: [Double?] = []
        for _ in 0..<7 {
            zoom = ViewerZoom.step(from: zoom, fit: 0.4, zoomIn: true)
            seen.append(zoom)
        }
        #expect(seen == [0.5, 1, 2, 4, 8, 8, 8])
        seen = []
        for _ in 0..<6 {
            zoom = ViewerZoom.step(from: zoom, fit: 0.4, zoomIn: false)
            seen.append(zoom)
        }
        #expect(seen == [4, 2, 1, 0.5, nil, nil])
        #expect(ViewerZoom.step(from: nil, fit: 9, zoomIn: true) == nil)
        #expect(ViewerZoom.step(from: 0.7, fit: 0.3, zoomIn: true) == 1)
        #expect(ViewerZoom.step(from: 0.7, fit: 0.3, zoomIn: false) == 0.5)
        #expect(ViewerZoom.pinch(0.3, fit: 0.4) == nil && ViewerZoom.pinch(3.3, fit: 0.4) == 3.3 && ViewerZoom.pinch(20, fit: 0.4) == 8)
        #expect(ViewerZoom.label(nil) == "Fit" && ViewerZoom.label(2) == "200%")
        #expect(ViewerZoom.fitScale(width: 4000, height: 3000, in: CGSize(width: 1000, height: 1000), displayScale: 2) == 0.5)

        #expect(HoldToCompare.handles(characters: "\\", modifiers: [], editingText: false))
        #expect(!HoldToCompare.handles(characters: "\\", modifiers: .command, editingText: false))
        #expect(!HoldToCompare.handles(characters: "\\", modifiers: [], editingText: true))
        #expect(!HoldToCompare.handles(characters: "a", modifiers: [], editingText: false))
        #expect(HoldToCompare.isZoomIn(characters: "=", modifiers: .command))
        #expect(!HoldToCompare.isZoomIn(characters: "=", modifiers: [.command, .option]))

        // Zooming in leaves Side by Side for the photo's pixels; zooming out past the fit returns to Fit.
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        studio.importStill(try photo("Source", red: 0.4, in: root))
        let ui = WorkspaceUI()
        ui.fitScale = 0.4
        ui.sideBySide = true
        ui.zoom(in: true, studio: studio)
        #expect(studio.fullResolution && ui.zoom == 0.5 && !ui.sideBySide)
        ui.zoom(in: true, studio: studio)
        #expect(ui.zoom == 1)
        ui.zoom(in: false, studio: studio)
        ui.zoom(in: false, studio: studio)
        #expect(!studio.fullResolution)
    }

    // MARK: - N12-T07

    @Test func pasteGradeSavesOneVersionAndKeepsTheTargetsProtection() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let state = try #require(studio.coordinator)
        for (index, red) in [0.3, 0.5, 0.7].enumerated() { studio.importStill(try photo("Photo \(index)", red: Float(red), in: root)) }
        let (first, second, third) = (studio.clips[0], studio.clips[1], studio.clips[2])
        studio.selectClip(third.id)
        try studio.protectStillRegion(StillReferenceRectangle(100_000, 100_000, 500_000, 500_000))
        let protected = try #require(studio.recipe)
        try #require(protected.appearanceLocks.count == 1)
        studio.selectClip(first.id)
        let source = try gradeOpenPhoto(studio)

        #expect(studio.pasteGradeBlocker(second.id) == "Copy a grade first (⇧⌘C).")
        studio.copyGrade()
        #expect(studio.copiedGrade?.ops == source.globalOps && studio.copiedGrade?.lut == source.globalLUT)

        // Paste onto a photo that isn't open: one new version, its protection kept, nothing approved.
        let before = try state.clip(id: third.id)
        let versions = try state.grades(clipID: third.id).count
        studio.pasteGrade(to: third.id)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let after = try state.clip(id: third.id)
        let pasted = try state.recipe(gradeID: after.workingGradeID)
        #expect(try state.grades(clipID: third.id).count == versions + 1)
        #expect(pasted.globalOps == source.globalOps && pasted.globalLUT == source.globalLUT)
        #expect(pasted.appearanceLocks == protected.appearanceLocks && pasted.localLayers == protected.localLayers)
        #expect(try state.grade(id: after.workingGradeID).parentID == before.workingGradeID)
        #expect(try state.grade(id: after.workingGradeID).label == Studio.pastedGradeLabel)
        #expect(after.acceptedGradeID == before.acceptedGradeID && studio.clip?.id == first.id)

        // Pasting again changes nothing; the open photo can't be pasted onto mid-change.
        studio.pasteGrade(to: third.id)
        #expect(try state.grades(clipID: third.id).count == versions + 1)
        studio.selectClip(second.id)
        studio.edit { $0.tint = 0.2 }
        #expect(studio.pasteGradeBlocker() != nil)
        studio.cancelDraft()
        studio.pasteGrade()
        #expect(studio.recipe?.globalOps == source.globalOps && studio.workingVersion?.label == Studio.pastedGradeLabel)
        // History keeps a pasted grade as its own row.
        studio.edit { $0.exposureEV = 0.1 }
        studio.commitDraft(label: "Exposure")
        #expect(VersionGroup.group(studio.keptVersions).map(\.versions.count) == [1, 1, 1])
        try state.verifyIntegrity()
    }

    // MARK: - Helpers

    private func studio(_ root: URL) -> Studio {
        Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func photo(_ title: String, red: Float, in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        let pixels: [Float] = (0..<(24 * 16)).flatMap { [red, Float($0 % 24) / 24, 0.4, 1] }
        try StillMedia.encode(pixels, width: 24, height: 16, preset: .png).write(to: url)
        return url
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        // The import takes under a second. The rest is the main actor, which the whole suite shares for minutes when it
        // runs in parallel, so this only catches an import that never ends.
        let deadline = Date().addingTimeInterval(300)
        while !condition() {
            try #require(Date() < deadline, "Timed out waiting for the import")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Gives the open photo global adjustments and a LUT.
    private func gradeOpenPhoto(_ studio: Studio) throws -> RecipeV1 {
        studio.edit {
            $0.exposureEV = 0.4
            $0.warmth = 0.2
            $0.contrast = 1.15
        }
        studio.commitDraft(label: "Look")
        var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 { text += "\(0.05 + 0.9 * Double(r) / 16) \(Double(g) / 16) \(0.95 * Double(b) / 16)\n" }
            }
        }
        let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
        let state = try #require(studio.coordinator)
        try studio.storeLUT(cube, in: state)
        var next = try #require(studio.recipe)
        next.globalLUT = try cube.reference(strength: 0.6)
        studio.commit(next, label: "Look and LUT")
        try #require(studio.recipe == next, Comment(rawValue: studio.error ?? "The look was not saved"))
        return next
    }
}
