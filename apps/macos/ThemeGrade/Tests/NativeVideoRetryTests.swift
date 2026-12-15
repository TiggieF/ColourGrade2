import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct NativeVideoRetryTests {
    @Test func retriesFrozenExportFromAnIncludedVideoOriginal() async throws {
        _ = try await NativeCapabilities.current()
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let fixture = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                      subdirectory: "Fixtures"))
        let original = root.appending(path: "Original.mov")
        try files.copyItem(at: fixture, to: original)
        let source = try await VideoMedia.inspect(original)
        let author = try ProjectCoordinator(root: root.appending(path: "author"))
        let theme = try author.createTheme(name: "Portable video")
        let project = try author.createProject(name: "Portable video", themeID: theme.id)
        let input = try VideoAssetInput(url: original, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(source.frameIndex.coverage.start),
            sourceEnd: RationalTime(source.frameIndex.coverage.end), frameIndex: CanonicalJSON.encode(source.frameIndex),
            codec: source.codec, bitDepth: source.bitDepth, orientation: source.orientation,
            expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
        _ = try author.importVideo(projectID: project.id, expectedRevision: project.revision, asset: input, recipe: recipe)
        let bundle = root.appending(path: "Portable.themegrade", directoryHint: .isDirectory)
        _ = try author.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)
        try files.removeItem(at: original)

        var published: JobTicket?
        weak var observedVideo: VideoStudio?
        let studio = Studio(root: root.appending(path: "receiver"), persistenceFault: { checkpoint in
            if checkpoint == .afterVideoPublication { published = observedVideo?.operationJob }
        }, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let imported = try state.importBundle(from: bundle)
        let importedProjectID = try #require(imported.projectID)
        let report = try #require(try state.clips(projectID: importedProjectID).first)
        let managed = try state.sourceURL(assetID: report.sourceAssetID)
        #expect(managed.pathExtension.isEmpty)
        #expect(managed.lastPathComponent == source.sha256)
        #expect(try VideoMedia.sourceIdentity(managed).digest == source.sha256)
        #expect(imported.linkedAssetIDs.isEmpty)

        studio.selectProject(importedProjectID)
        let video = VideoStudio(studio: studio)
        observedVideo = video
        video.reopenSelected()
        let opening = try #require(video.operation)
        await opening.value
        try #require(video.canExportVideo)
        video.seek(2)
        await video.frameTask?.value
        #expect(video.workspaceClipName == "Original.mov")
        let spoken = try #require(video.workspaceSpokenContext)
        let grade = try state.grade(id: report.workingGradeID)
        #expect(spoken.clipID == report.id && spoken.gradeID == grade.id)
        let message = "Original.mov. Frame 3 of 5. Source time 00:00:00:04. Saved grade \(grade.label). Scope This Shot."
        #expect(spoken.message == message)

        let destination = root.appending(path: "Master.mov")
        video.exportVideo(.masterProRes422HQ, to: destination)
        let originalAttempt = try #require(video.operation)
        let first = try #require(video.operationJob)
        video.cancel()
        await originalAttempt.value
        #expect(try state.jobState(first) == .cancelled)
        #expect(!files.fileExists(atPath: destination.path))
        #expect(try state.recoverableVideoExports(projectID: importedProjectID).map(\.ticket) == [first])

        video.retryVideoExport(first)
        let abandoned = try #require(video.operation)
        video.cancel()
        video.retryVideoExport(first)
        let verifying = try #require(video.operation)
        await abandoned.value
        #expect(video.operation != nil || published != nil)
        await verifying.value
        await video.operation?.value
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        let retry = try #require(published)
        #expect(retry.jobID == first.jobID && retry.attemptID != first.attemptID)
        #expect(try state.jobState(retry) == .succeeded)
        let receipt = try #require(try state.jobOutput(retry))
        let output = try await VideoMedia.inspect(destination)
        let evidence = try CanonicalJSON.decode(JSONValue.self, from: receipt)
        #expect(evidence["output_sha256"] == .string(output.sha256))
        #expect(output.frameIndex.samples.map(\.pts) == source.frameIndex.samples.map(\.pts))
        #expect(output.frameIndex.samples.map(\.duration) == source.frameIndex.samples.map(\.duration))
        #expect(try state.recoverableVideoExports(projectID: importedProjectID).isEmpty)
        try state.verifyIntegrity()
    }
}
