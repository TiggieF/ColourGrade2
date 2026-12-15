import AppKit
import Foundation
import ImageIO
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

/// N6: grade and export many photos at once.
@MainActor
struct PhotoBatchTests {
    /// Landscape, portrait, square and odd sizes.
    private static let sizes = [(16, 16), (24, 12), (12, 30), (40, 25), (9, 7), (32, 48), (50, 20), (7, 13), (33, 33), (20, 44)]

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func photo(_ title: String, index: Int, in root: URL) throws -> URL {
        let (width, height) = Self.sizes[index % Self.sizes.count]
        let url = root.appending(path: title + ".png")
        var pixels = [Float]()
        let tint = Float(index % 11) / 11
        for y in 0..<height {
            for x in 0..<width {
                pixels += [0.2 + 0.6 * Float(x) / Float(width), 0.15 + 0.7 * Float(y) / Float(height), tint, 1]
            }
        }
        try StillMedia.encode(pixels, width: width, height: height, preset: .png).write(to: url)
        return url
    }

    private func studio(_ root: URL) -> Studio {
        Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
    }

    private func importPhotos(_ count: Int, into studio: Studio, root: URL, prefix: String = "Photo") throws -> [URL] {
        try (0..<count).map { index in
            let url = try photo("\(prefix) \(index)", index: index, in: root)
            studio.importStill(url)
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            return url
        }
    }

    /// Gives the open photo a look with global adjustments and a LUT.
    private func gradeOpenPhoto(_ studio: Studio) throws -> RecipeV1 {
        studio.edit {
            $0.exposureEV = 0.4
            $0.warmth = 0.2
            $0.contrast = 1.15
            $0.saturation = 1.1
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

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [UUID: JSONValue] = [:]
        func record(_ clip: UUID, _ payload: JSONValue) { lock.withLock { values[clip] = payload } }
        func payload(_ clip: UUID) -> JSONValue? { lock.withLock { values[clip] } }
        var count: Int { lock.withLock { values.count } }
    }

    // MARK: - N6-T01

    @Test func sameGradeGivesFiftyMixedSizePhotosANewVersionWithTheSourceGlobalGrade() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        _ = try importPhotos(50, into: studio, root: root)
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project)
        try #require(studio.clips.count == 50)
        studio.selectClip(studio.clips[0].id)
        let source = try gradeOpenPhoto(studio)
        let sourceClip = try #require(studio.clip)
        let before = try Dictionary(uniqueKeysWithValues: state.clips(projectID: project.id).map {
            ($0.id, (working: $0.workingGradeID, versions: try state.grades(clipID: $0.id).count))
        })

        let batch = try #require(studio.applyToPhotos(Set(studio.clips.map(\.id)), mode: .sameGrade),
                                 Comment(rawValue: studio.error ?? ""))
        #expect(studio.isBusy && !studio.canExportStill && !studio.canFitStillReference)
        await batch.finished()

        #expect(batch.items.count == 49 && batch.doneCount == 49 && batch.failedCount == 0 && !batch.isRunning)
        #expect(!batch.items.contains { $0.id == sourceClip.id })
        #expect(!studio.isBusy && studio.status == "Graded 49 of 49 photos")
        for clip in try state.clips(projectID: project.id) {
            let previous = try #require(before[clip.id])
            let working = try state.recipe(gradeID: clip.workingGradeID)
            if clip.id == sourceClip.id {
                #expect(clip.workingGradeID == previous.working && working == source)
                #expect(try state.grades(clipID: clip.id).count == previous.versions)
                continue
            }
            #expect(try state.grades(clipID: clip.id).count == previous.versions + 1)
            #expect(working.globalOps == source.globalOps && working.globalLUT == source.globalLUT)
            #expect(working.sourceAssetID == clip.sourceAssetID && working.clipInstanceID == clip.id)
            let grade = try state.grade(id: clip.workingGradeID)
            #expect(grade.parentID == previous.working && grade.label == "Same grade as Photo 0.png")
            #expect(batch.items.first { $0.id == clip.id }?.gradeID == clip.workingGradeID)
        }
        // Undo works photo by photo.
        let other = try #require(studio.clips.last)
        studio.selectClip(other.id)
        studio.history(redo: false)
        #expect(studio.clip?.workingGradeID == before[other.id]?.working)
        #expect(try state.recipe(gradeID: state.clip(id: studio.clips[1].id).workingGradeID).globalOps == source.globalOps)

        // A second run from the same photo changes nothing that already has the grade.
        studio.selectClip(sourceClip.id)
        let again = try #require(studio.applyToPhotos(Set(studio.clips.prefix(3).map(\.id)), mode: .sameGrade))
        await again.finished()
        #expect(again.items.map(\.status) == [.done("Already has this grade"), .done("Already has this grade")])
    }

    @Test func matchEachSendsEveryPhotoTheSameFitAsMatchToReference() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        _ = try importPhotos(8, into: studio, root: root)
        studio.importStill(try photo("Reference", index: 3, in: root), asReference: true)
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project)
        try #require(studio.primaryReference != nil && studio.clips.count == 8)
        let clips = studio.clips
        let contrast = Dictionary(uniqueKeysWithValues: clips.enumerated().map { ($1.id, 1.02 + 0.01 * Double($0)) })

        // The interactive match on one photo, at the strength the batch will use.
        let probe = clips[2]
        studio.selectClip(probe.id)
        studio.strength = 0.6
        let single = Recorder()
        studio.fitSelectedReference { scope, payload, _ in
            single.record(scope.clipInstanceID, payload)
            return try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: 1.3))])
        }
        await studio.analysis?.task.value
        #expect(studio.candidates.contains { $0.label == "Reference match 60%" })
        studio.keepCurrentTreatment()
        studio.strength = 1
        let feedback = try state.feedback(projectID: project.id)
        let before = try Dictionary(uniqueKeysWithValues: clips.map { ($0.id, try state.clip(id: $0.id).workingGradeID) })

        let batched = Recorder()
        let batch = try #require(studio.applyToPhotos(Set(clips.map(\.id)), mode: .matchReference, strength: 0.6) {
            scope, payload, _ in
            batched.record(scope.clipInstanceID, payload)
            return try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: contrast[scope.clipInstanceID] ?? 1))])
        }, Comment(rawValue: studio.error ?? ""))
        await batch.finished()

        #expect(batch.doneCount == 8 && batch.failedCount == 0 && batched.count == 8)
        #expect(batched.payload(probe.id) == single.payload(probe.id))
        // Both ask for the full-strength fit; the 60% is applied in the app (N11).
        #expect(batched.payload(probe.id)?["options"]?["strength"] == .number(1))
        for clip in clips {
            let current = try state.clip(id: clip.id)
            let grade = try state.grade(id: current.workingGradeID)
            #expect(grade.parentID == before[clip.id] && grade.label == "Batch match to reference")
            #expect(grade.provenance == ReferenceFitVersion.baseline.rawValue)
            let original = try state.recipe(gradeID: try #require(before[clip.id])).globalOps
            let expected = LiveMatch.blend(base: original, full: OpsV1(contrast: contrast[clip.id] ?? 0), strength: 0.6)
            #expect(try state.recipe(gradeID: current.workingGradeID).globalOps == expected)
        }
        // Selecting a batch result records no choice: the theme cannot learn from photos nobody reviewed.
        #expect(try state.feedback(projectID: project.id) == feedback)
        // The batch strength changes neither the slider nor the saved reference, which starts at Balanced.
        #expect(studio.strength == 1 && studio.primaryReference?.strength == MatchIntensity.balanced.strength)
    }

    @Test func regionsAndProtectedAreasStayWithTheirOwnPhoto() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        _ = try importPhotos(3, into: studio, root: root)
        let state = try #require(studio.coordinator)
        let (first, second, third) = (studio.clips[0], studio.clips[1], studio.clips[2])
        studio.selectClip(third.id)
        try studio.protectStillRegion(StillReferenceRectangle(100_000, 100_000, 500_000, 500_000))
        let thirdLocks = try #require(studio.recipe?.appearanceLocks)
        try #require(thirdLocks.count == 1)
        studio.selectClip(first.id)
        let source = try gradeOpenPhoto(studio)
        try studio.protectStillRegion(StillReferenceRectangle(200_000, 200_000, 600_000, 700_000))
        try #require(studio.recipe?.appearanceLocks.count == 1)
        #expect(studio.photosWithSpatialEdits(studio.clips) == ["Photo 0.png", "Photo 2.png"])

        let batch = try #require(studio.applyToPhotos([first.id, second.id, third.id], mode: .sameGrade))
        await batch.finished()
        #expect(batch.doneCount == 2)
        let plain = try state.recipe(gradeID: state.clip(id: second.id).workingGradeID)
        let protected = try state.recipe(gradeID: state.clip(id: third.id).workingGradeID)
        #expect(plain.globalOps == source.globalOps && plain.appearanceLocks.isEmpty && plain.localLayers.isEmpty)
        #expect(protected.globalOps == source.globalOps && protected.appearanceLocks == thirdLocks)
    }

    // MARK: - N6-T02

    @Test func aCorruptPhotoAndAVideoFailWithReasonsWhileTheRestSucceed() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let urls = try importPhotos(5, into: studio, root: root)
        studio.importStill(try photo("Reference", index: 1, in: root), asReference: true)
        let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                   subdirectory: "Fixtures"))
        let video = VideoStudio(studio: studio)
        video.open(movie)
        await video.operation?.value
        try #require(studio.clips.count == 6, Comment(rawValue: video.issue ?? studio.error ?? ""))
        let videoClip = try #require(studio.clips.first { studio.mediaLibrary[$0.sourceAssetID]?.mediaKind == .video })
        video.close()
        // Damage one original after import.
        let corrupt = try #require(studio.clips.first { studio.clipName($0) == "Photo 3.png" })
        try Data("not a photo".utf8).write(to: urls[3])
        studio.selectClip(studio.clips[0].id)
        let source = try gradeOpenPhoto(studio)
        let state = try #require(studio.coordinator)
        let all = Set(studio.clips.map(\.id))

        let graded = try #require(studio.applyToPhotos(all, mode: .sameGrade))
        await graded.finished()
        #expect(graded.doneCount == 3 && graded.failedCount == 1 && graded.skippedCount == 1)
        let failure = try #require(graded.items.first { $0.id == corrupt.id })
        guard case .failed(let reason) = failure.status else { Issue.record("The corrupt photo did not fail"); return }
        #expect(reason.contains("original of Photo 3.png"))
        #expect(graded.items.first { $0.id == videoClip.id }?.status
                == .skipped("Videos aren't included. Grade and export videos one at a time."))
        #expect(try state.clip(id: corrupt.id).workingGradeID == corrupt.workingGradeID)
        for item in graded.items where item.status == .done("New version saved") {
            #expect(try state.recipe(gradeID: state.clip(id: item.id).workingGradeID).globalOps == source.globalOps)
        }

        let folder = root.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let exported = try #require(studio.exportPhotos(all, to: folder, format: .jpeg), Comment(rawValue: studio.error ?? ""))
        await exported.finished()
        #expect(exported.doneCount == 4 && exported.failedCount == 1 && exported.skippedCount == 1)
        guard case .failed(let exportReason) = exported.items.first(where: { $0.id == corrupt.id })?.status else {
            Issue.record("The corrupt photo was exported")
            return
        }
        #expect(exportReason.contains("original of Photo 3.png"))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(files == ["Photo 0-graded.jpg", "Photo 1-graded.jpg", "Photo 2-graded.jpg", "Photo 4-graded.jpg"])

        let matched = try #require(studio.applyToPhotos(all, mode: .matchReference) { _, _, _ in
            try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: 1.1))])
        }, Comment(rawValue: studio.error ?? ""))
        await matched.finished()
        #expect(matched.doneCount == 4 && matched.failedCount == 1 && matched.skippedCount == 1)
    }

    // MARK: - N6-T03

    @Test func cancellingAnExportKeepsFinishedFilesWithReceiptsAndLeavesNoPartialFiles() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        _ = try importPhotos(6, into: studio, root: root)
        _ = try gradeOpenPhoto(studio)
        let state = try #require(studio.coordinator)
        let all = Set(studio.clips.map(\.id))
        let folder = root.appending(path: "Stopped", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // Cancel while the third photo is being published: it finishes, the rest never start.
        weak var running: PhotoBatch?
        let batch = try #require(studio.exportPhotos(all, to: folder, format: .png) { number, staged in
            #expect(FileManager.default.fileExists(atPath: staged.path))
            if number == 3 { running?.cancel() }
        })
        running = batch
        await batch.finished()
        #expect(batch.doneCount == 3 && batch.cancelledCount == 3 && batch.failedCount == 0)
        let finished = batch.items.filter { if case .done = $0.status { true } else { false } }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names == finished.compactMap { $0.output?.lastPathComponent }.sorted())
        for item in finished {
            let ticket = try #require(item.ticket)
            let output = try #require(item.output)
            let receipt = try CanonicalJSON.decode(JSONValue.self, from: #require(try state.jobOutput(ticket)))
            #expect(try state.jobState(ticket) == .succeeded)
            let bytes = try Data(contentsOf: output)
            #expect(receipt["output_sha256"] == .string(ContentDigest.sha256(bytes)))
            #expect(receipt["preset_id"] == .string(StillExportPreset.png.rawValue))
        }
        #expect(batch.items.filter { $0.status == .cancelled }.allSatisfy { $0.ticket == nil && $0.output == nil })

        // Stop a photo part-way: its staged file is removed and nothing partial is published.
        let second = root.appending(path: "Interrupted", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        weak var interrupted: PhotoBatch?
        var stagedFolder: URL?
        let stopped = try #require(studio.exportPhotos(all, to: second, format: .jpegOnBlack) { number, staged in
            guard number == 2 else { return }
            stagedFolder = staged.deletingLastPathComponent()
            interrupted?.cancel()
            throw CancellationError()
        })
        interrupted = stopped
        await stopped.finished()
        #expect(stopped.doneCount == 1 && stopped.failedCount == 1 && stopped.cancelledCount == 4)
        #expect(stopped.items.map(\.status).contains(.failed("Cancelled")))
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.path) == ["Photo 0-graded.jpg"])
        #expect(!FileManager.default.fileExists(atPath: try #require(stagedFolder).path))
    }

    // MARK: - N6-T04

    @Test func batchesNeverApproveOrTeachAndLeaveThemeEvidenceUnchanged() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let urls = try importPhotos(5, into: studio, root: root)
        studio.importStill(try photo("Reference", index: 4, in: root), asReference: true)
        let state = try #require(studio.coordinator)
        // Approve one photo and teach the theme from another, then keep contrast gentle by theme rule.
        studio.selectClip(studio.clips[1].id)
        studio.approveWorking()
        let taught = studio.clips[2]
        studio.selectClip(taught.id)
        let project = try #require(studio.project)
        let descriptor: JSONValue = .object(["extractor_version": .string("tg-source-descriptor-1"),
                                             "source_asset_id": .uuid(taught.sourceAssetID)])
        let png = try Data(contentsOf: urls[2])
        _ = try state.rememberGrade(projectID: project.id, expectedRevision: project.revision, clipID: taught.id,
                                    gradeID: taught.workingGradeID, sourcePreview: png, resultPreview: png,
                                    descriptor: CanonicalJSON.encode(descriptor))
        try studio.refreshProject()
        let theme = try #require(studio.currentTheme)
        _ = try state.confirmThemeRule(themeID: theme.id, expectedVersionID: theme.currentVersionID,
            rule: ThemeRuleInput(target: "contrast", preference: "Keep contrast gentle",
                                 parameterPath: PlannerGradeParameter.contrast.rawValue,
                                 constraintOperator: "maximum", constraintValue: 1.2))
        studio.refreshLibrary()
        studio.pinTheme(theme.id)
        studio.selectClip(studio.clips[0].id)
        _ = try gradeOpenPhoto(studio)

        func snapshot() throws -> String {
            let project = try state.project(id: project.id)
            let theme = try state.themes(includeArchived: true).first { $0.id == project.themeID }
            let clips = try state.clips(projectID: project.id).map { "\($0.id):\(String(describing: $0.acceptedGradeID))" }
            return try [String(describing: clips), String(describing: theme), String(describing: state.feedback(projectID: project.id)),
                        String(describing: state.approvedExamples(projectID: project.id)),
                        String(describing: state.themeVersions(themeID: project.themeID).map(\.id)),
                        String(describing: state.themeEvidence(themeID: project.themeID, versionID: project.themeVersionID)),
                        String(describing: state.themeRules(themeID: project.themeID, versionID: project.themeVersionID)),
                        String(describing: state.pendingRemember(projectID: project.id).map(\.macroID))].joined(separator: "\n")
        }
        let before = try snapshot()
        #expect(try !state.approvedExamples(projectID: project.id).isEmpty && !state.feedback(projectID: project.id).isEmpty)
        let all = Set(studio.clips.map(\.id))

        let same = try #require(studio.applyToPhotos(all, mode: .sameGrade))
        await same.finished()
        let strongClip = studio.clips[3].id
        let match = try #require(studio.applyToPhotos(all, mode: .matchReference) { scope, _, _ in
            // One fit breaks the theme rule and is refused, as it would be in the candidate tray.
            let strong = scope.clipInstanceID == strongClip
            return try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: strong ? 1.4 : 1.1))])
        })
        await match.finished()
        let folder = root.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let export = try #require(studio.exportPhotos(all, to: folder, format: .png))
        await export.finished()

        #expect(same.doneCount == 4 && export.doneCount == 5)
        #expect(match.doneCount == 4 && match.items.first { $0.id == strongClip }?.status
                == .failed("The match breaks a rule in the current theme, so it wasn't applied."))
        #expect(try snapshot() == before)
        #expect(try state.clip(id: studio.clips[1].id).acceptedGradeID != nil)
    }

    // MARK: - N6-T06

    @Test(arguments: [PhotoBatchFormat.png, .jpegOnWhite])
    func batchExportIsIdenticalToExportingThePhotoAlone(format: PhotoBatchFormat) async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        _ = try importPhotos(4, into: studio, root: root)
        studio.selectClip(studio.clips[0].id)
        _ = try gradeOpenPhoto(studio)
        let all = Set(studio.clips.map(\.id))
        let graded = try #require(studio.applyToPhotos(all, mode: .sameGrade))
        await graded.finished()
        // One photo also has a protected area, so the regional render path is compared too.
        studio.selectClip(studio.clips[2].id)
        try studio.protectStillRegion(StillReferenceRectangle(100_000, 150_000, 450_000, 600_000))
        let batchFolder = root.appending(path: "Batch", directoryHint: .isDirectory)
        let singleFolder = root.appending(path: "Single", directoryHint: .isDirectory)
        for folder in [batchFolder, singleFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let batch = try #require(studio.exportPhotos(all, to: batchFolder, format: format))
        await batch.finished()
        #expect(batch.doneCount == 4)

        for item in batch.items {
            let batchFile = try #require(item.output)
            let singleFile = singleFolder.appending(path: batchFile.lastPathComponent)
            studio.selectClip(item.id)
            studio.exportStill(format.preset, to: singleFile, background: format.background)
            await studio.nativeExport?.task.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let alone = try Data(contentsOf: singleFile)
            let together = try Data(contentsOf: batchFile)
            #expect(alone == together, "\(batchFile.lastPathComponent) differs from a single export")
            #expect(try StillMedia.open(alone).rgba == StillMedia.open(together).rgba)
            #expect(properties(alone) == properties(together))
        }
    }

    private func properties(_ data: Data) -> NSDictionary? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
    }

    // MARK: - Selection and names

    @Test func commandAndShiftClicksSelectSeveralPhotosWithoutOpeningThem() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        _ = try importPhotos(5, into: studio, root: root)
        let ids = studio.clips.map(\.id)
        let media = MediaSelection()
        media.click(ids[1], in: studio, order: ids, modifiers: [])
        #expect(studio.clip?.id == ids[1] && media.ids(in: studio) == [ids[1]] && !media.allowsBatch(in: studio))
        media.click(ids[4], in: studio, order: ids, modifiers: .shift)
        #expect(studio.clip?.id == ids[1] && media.ids(in: studio) == Set(ids[1...4]) && media.allowsBatch(in: studio))
        #expect(media.selected(in: studio).map(\.id) == Array(ids[1...4]))
        media.click(ids[3], in: studio, order: ids, modifiers: .command)
        #expect(studio.clip?.id == ids[1] && media.ids(in: studio) == [ids[1], ids[2], ids[4]])
        media.click(ids[1], in: studio, order: ids, modifiers: .command)
        #expect(media.ids(in: studio) == [ids[1], ids[2], ids[4]])
        media.click(ids[0], in: studio, order: ids, modifiers: .shift)
        #expect(media.ids(in: studio) == [ids[0], ids[1]])
        media.click(ids[0], in: studio, order: ids, modifiers: [])
        #expect(studio.clip?.id == ids[0] && media.ids(in: studio) == [ids[0]])
    }

    @Test func exportNamesFollowThePatternAndNeverReplaceAFile() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(PhotoBatchNaming.stem(pattern: "{name}-graded", photoName: "IMG_0001.HEIC", number: 3, count: 12) == "IMG_0001-graded")
        #expect(PhotoBatchNaming.stem(pattern: "Trip {number}", photoName: "a.jpg", number: 3, count: 120) == "Trip 003")
        #expect(PhotoBatchNaming.stem(pattern: "../{name}:x", photoName: ".hidden.png", number: 1, count: 1) == "-.hidden-x")
        #expect(PhotoBatchNaming.stem(pattern: "  ", photoName: "Beach.png", number: 1, count: 1) == "Beach")
        try Data().write(to: root.appending(path: "Beach-graded.png"))
        var taken = Set<String>()
        let first = PhotoBatchNaming.unusedURL(in: root, stem: "Beach-graded", extension: "png", taken: &taken)
        let second = PhotoBatchNaming.unusedURL(in: root, stem: "beach-graded", extension: "png", taken: &taken)
        #expect(first.lastPathComponent == "Beach-graded-2.png" && second.lastPathComponent == "beach-graded-3.png")
    }
}
