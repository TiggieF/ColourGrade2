import CoreGraphics
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct NativeSourceRelinkTests {
    @Test func relinkingPortableVideoRecoversItsPreviewWithoutChangingTheCurrentInspector() async throws {
        _ = try await NativeCapabilities.current()
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let sourceURL = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                      subdirectory: "Fixtures"))
        let original = root.appending(path: "Original.mov")
        let located = root.appending(path: "Located.mov")
        let moved = root.appending(path: "Moved.mov")
        let wrong = root.appending(path: "Wrong.mov")
        try files.copyItem(at: sourceURL, to: original)
        let source = try await VideoMedia.inspect(original)
        let bundle = try makeLinkedBundle(from: source, in: root)
        try files.moveItem(at: original, to: located)
        var different = try Data(contentsOf: located)
        different[different.startIndex] ^= 1
        try different.write(to: wrong)

        let observation = CommitObservation()
        let studio = Studio(root: root.appending(path: "receiver"), persistenceFault: observation.checkpoint,
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let imported = try state.importBundle(from: bundle)
        let importedID = try #require(imported.projectID)
        let originalProject = try state.project(id: importedID)
        let otherProject = try state.createProject(name: "Other project", themeID: originalProject.themeID)
        studio.selectProject(importedID)
        let clip = try #require(studio.clip)
        let gradeIDs = try state.grades(clipID: clip.id).map(\.id)
        let video = VideoStudio(studio: studio)
        video.reopenSelected()
        await video.operation?.value
        #expect(imported.linkedAssetIDs == [clip.sourceAssetID])
        #expect(video.sourceNeedsRelink && !video.canUseSource)
        let beforeRelink = observation.snapshot().count
        var reopened = 0

        let locating = try #require(studio.relink(to: located) {
            reopened += 1
            video.reopenSelected()
        })
        #expect(studio.isRelinkingCurrentSource)
        #expect(studio.relink(to: located) == nil)
        await locating.value
        await video.operation?.value
        await video.frameTask?.value
        #expect(!studio.isRelinkingCurrentSource && !studio.linkingExternalOriginal)
        #expect(video.canUseSource && video.source?.sha256 == source.sha256 && reopened == 1)
        #expect(video.recipe?.globalOps.exposureEV == 0.5)
        let lastPreview = try pixels(of: video.image)

        try files.moveItem(at: located, to: moved)
        video.seek(2)
        await video.frameTask?.value
        #expect(video.sourceNeedsRelink && video.showingPreviousPreview && !video.canUseSource)
        let rejected = try #require(studio.relink(to: wrong) { reopened += 1 })
        await rejected.value
        #expect(studio.error == PersistenceError.conflict("That file isn’t the same as the original. Choose the original, unedited file.").localizedDescription)
        #expect(!studio.isRelinkingCurrentSource && reopened == 1)
        #expect(video.sourceNeedsRelink && video.showingPreviousPreview)
        #expect(try pixels(of: video.image) == lastPreview)
        #expect(try state.grades(clipID: clip.id).map(\.id) == gradeIDs)
        #expect(throws: PersistenceError.self) { try state.sourceURL(assetID: clip.sourceAssetID) }

        let resuming = try #require(studio.relink(to: moved) {
            reopened += 1
            video.reopenSelected()
        })
        await resuming.value
        await video.operation?.value
        await video.frameTask?.value
        #expect(reopened == 2 && video.sample == 2 && video.canUseSource)
        #expect(video.source?.sha256 == source.sha256 && video.recipe?.globalOps.exposureEV == 0.5)
        #expect(!video.showingPreviousPreview && studio.error == nil)

        let anotherOriginal = root.appending(path: "Another location.mov")
        try files.copyItem(at: moved, to: anotherOriginal)
        let stale = try #require(studio.relink(to: anotherOriginal) { reopened += 1 })
        studio.selectProject(otherProject.id)
        studio.status = "Viewing another project"
        #expect(!studio.isRelinkingCurrentSource)
        await stale.value
        #expect(studio.project == otherProject && studio.clip == nil && studio.asset == nil)
        #expect(studio.status == "Viewing another project" && studio.error == nil && reopened == 2)
        #expect(!studio.linkingExternalOriginal)
        #expect(try state.sourceURL(assetID: clip.sourceAssetID).lastPathComponent == anotherOriginal.lastPathComponent)
        #expect(Array(observation.snapshot().dropFirst(beforeRelink)) == [false, false, false])
        #expect(try state.clip(id: clip.id).workingGradeID == clip.workingGradeID)
        #expect(try state.project(id: importedID) == originalProject)
        try state.verifyIntegrity()
    }

    private func makeLinkedBundle(from source: VideoSource, in root: URL) throws -> URL {
        let author = try ProjectCoordinator(root: root.appending(path: "author"))
        let theme = try author.createTheme(name: "Relink")
        let project = try author.createProject(name: "Linked video", themeID: theme.id)
        let input = try VideoAssetInput(url: source.url, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(source.frameIndex.coverage.start),
            sourceEnd: RationalTime(source.frameIndex.coverage.end), frameIndex: CanonicalJSON.encode(source.frameIndex),
            codec: source.codec, bitDepth: source.bitDepth, orientation: source.orientation,
            expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        var recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
        let imported = try author.importVideo(projectID: project.id, expectedRevision: project.revision, asset: input, recipe: recipe)
        let initialGrade = try #require(imported.gradeID)
        recipe.globalOps.exposureEV = 0.5
        _ = try author.commitManualGrade(projectID: project.id, expectedRevision: author.project(id: project.id).revision,
            clipID: input.clipID, baseGradeID: initialGrade, recipe: recipe)
        let bundle = root.appending(path: "Portable.themegrade", directoryHint: .isDirectory)
        _ = try author.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .linked)
        return bundle
    }

    private func pixels(of image: CGImage?) throws -> String {
        let data = try #require(image?.dataProvider?.data)
        return ContentDigest.sha256(data as Data)
    }

    private final class CommitObservation: @unchecked Sendable {
        private let lock = NSLock()
        private var mainThread: [Bool] = []

        func checkpoint(_ point: PersistenceCheckpoint) {
            if point == .beforeCommandCommit { lock.withLock { mainThread.append(Thread.isMainThread) } }
        }

        func snapshot() -> [Bool] { lock.withLock { mainThread } }
    }
}
