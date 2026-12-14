import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct VideoControlDraftTests {
    private func opened(_ folder: URL) async throws -> VideoStudio {
        let url = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                 subdirectory: "Fixtures"))
        let studio = Studio(root: folder, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(url)
        await video.operation?.value
        await video.frameTask?.value
        try #require(video.frameCount > 3 && video.canUseSource)
        return video
    }

    private func select(_ video: VideoStudio, _ clip: ClipRecord) async {
        if video.project?.id != clip.projectID { video.studio.selectProject(clip.projectID) }
        video.studio.selectClip(clip.id)
        video.synchronizeSelection()
        await video.operation?.value
        await video.frameTask?.value
    }

    @Test func sameSourceOccurrencesAndProjectsRestoreIndependentDrafts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await opened(folder)
        defer { video.close() }
        let studio = video.studio
        let state = try #require(studio.coordinator)
        let first = try #require(video.clip)
        video.scope = .project
        video.seek(1)
        video.setRangeStart()
        video.seek(2)
        video.setRangeEnd()
        video.previewDraft(exposure: 1, saturation: 0.4)
        await video.frameTask?.value
        #expect(video.activeDraft?.frames == 1..<3)
        video.seek(0)
        await video.frameTask?.value
        #expect(video.exposure == 0 && video.saturation == 1 && video.hasDraftControls)
        video.previewDraft(exposure: -1)
        #expect(video.exposure == 0 && !video.canExportVideo)
        video.duplicateOccurrence()
        await video.operation?.value
        await video.frameTask?.value
        let second = try #require(video.clip)
        #expect(first.sourceAssetID == second.sourceAssetID && first.mappingID != second.mappingID)
        #expect(!video.hasDraftControls && video.projectHasDraft && video.canExportVideo)
        video.previewDraft(exposure: -0.5)
        await video.frameTask?.value

        studio.createProject("Other")
        video.synchronizeSelection()
        #expect(!video.projectHasDraft && !video.hasDraftControls)
        #expect(video.hasDraft(in: first.projectID))
        await select(video, first)
        #expect(video.sample == 2 && video.exposure == 1 && video.saturation == 0.4)
        #expect(video.rangeStart == 1 && video.rangeEnd == 3 && video.scope == .project)
        #expect(try state.grades(clipID: first.id).count == 1)
        #expect(try state.grades(clipID: second.id).count == 1)
        video.seek(3)
        await video.frameTask?.value
        #expect(video.exposure == 0 && !video.canExportVideo)
        let saved = video.applyGrade()
        await video.frameTask?.value
        #expect(saved && !video.hasDraftControls && video.canExportVideo)
        let recipe = try #require(video.recipe)
        let source = try #require(video.source)
        for frame in source.frameIndex.samples {
            let ops = recipe.resolved(at: frame.pts).globalOps
            let changed = (1..<3).contains(frame.sampleIndex)
            #expect(ops.exposureEV == (changed ? 1 : 0))
            #expect(ops.saturation == (changed ? 0.4 : 1))
        }
        await select(video, second)
        #expect(video.activeDraft?.clipID == second.id && video.exposure == -0.5)
        video.discardControlDraft()
        await video.frameTask?.value
        #expect(video.exposure == 0 && !video.projectHasDraft)
        #expect(try state.grades(clipID: first.id).count == 2)
        #expect(try state.grades(clipID: second.id).count == 1)
    }

    @Test func navigationDoesNotChangeFrozenExportPixelsOrTiming() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await opened(folder)
        defer { video.close() }
        let studio = video.studio
        let state = try #require(studio.coordinator)
        let first = try #require(video.clip)
        video.duplicateOccurrence()
        await video.operation?.value
        await video.frameTask?.value
        let second = try #require(video.clip)
        video.previewDraft(exposure: -0.5)
        await select(video, first)
        video.previewDraft(exposure: 0.75)
        let committed = video.applyGrade()
        try #require(committed)
        await video.frameTask?.value

        let control = folder.appending(path: "Control.mov")
        let switched = folder.appending(path: "Switched.mov")
        video.exportVideo(.masterProRes422HQ, to: control)
        let baseline = try #require(video.operationJob)
        await video.operation?.value
        try #require(try state.jobState(baseline) == .succeeded)
        video.exportVideo(.masterProRes422HQ, to: switched)
        let frozen = try #require(video.operationJob)
        let render = try #require(video.operation)
        // The new occurrence opens beside the frozen export and shows its own draft.
        studio.selectClip(second.id)
        video.synchronizeSelection()
        #expect(video.operationJob == frozen && video.operation == render && video.selectionLoading != nil)
        await video.selectionLoading?.value
        await video.frameTask?.value
        #expect(video.clip?.id == second.id && video.canUseSource)
        #expect(video.activeDraft?.clipID == second.id && video.exposure == -0.5)
        studio.createProject("During export")
        video.synchronizeSelection()
        #expect(video.clip == nil && video.source == nil && !video.hasDraftControls)
        await render.value
        try #require(try state.jobState(frozen) == .succeeded)
        await select(video, second)
        #expect(video.activeDraft?.clipID == second.id && video.exposure == -0.5)

        let one = try await VideoMedia.inspect(control)
        let two = try await VideoMedia.inspect(switched)
        #expect(one.frameIndex.samples.map(\.pts) == two.frameIndex.samples.map(\.pts))
        #expect(one.frameIndex.samples.map(\.duration) == two.frameIndex.samples.map(\.duration))
        func decoded(_ source: VideoSource) async throws -> [[Float]] {
            let reader = try await VideoMedia.openFrameSource(source)
            var frames: [[Float]] = []
            while let frame = try reader.frame() { frames.append(frame.rgba) }
            return frames
        }
        let left = try await decoded(one)
        let right = try await decoded(two)
        #expect(left.count == one.frameIndex.samples.count)
        #expect(left == right)
        try state.verifyIntegrity()
    }

    @Test func explicitCancellationStopsAnExportAfterNavigation() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await opened(folder)
        defer { video.close() }
        let studio = video.studio
        let state = try #require(studio.coordinator)
        let first = try #require(video.clip)
        video.duplicateOccurrence()
        await video.operation?.value
        await video.frameTask?.value
        let second = try #require(video.clip)
        await select(video, first)
        let destination = folder.appending(path: "Cancelled.mov")
        video.exportVideo(.masterProRes422HQ, to: destination)
        let job = try #require(video.operationJob)
        let render = try #require(video.operation)
        studio.selectClip(second.id)
        video.synchronizeSelection()
        #expect(video.operationJob == job)
        video.cancel()
        await render.value
        await video.selectionLoading?.value
        #expect(try state.jobState(job) == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(video.clip?.id == second.id && video.operation == nil)
    }

    @Test func staleDraftCannotOverwriteNewBaseAndTrimKeepsAnimation() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await opened(folder)
        defer { video.close() }
        let studio = video.studio
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project)
        let clip = try #require(video.clip)
        let source = try #require(video.source)
        video.previewDraft(exposure: 1)
        var animated = try #require(video.recipe)
        var last = animated.globalOps
        last.exposureEV = 0.75
        last.warmth = -0.25
        animated.globalKeyframes = [
            GradeKeyframe(sourceTime: source.frameIndex.samples[0].pts, ops: animated.globalOps, interpolation: .linear),
            GradeKeyframe(sourceTime: source.frameIndex.samples[3].pts, ops: last, interpolation: .hold)
        ]
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                        baseGradeID: clip.workingGradeID, recipe: animated, label: "Lighting ramp")
        try studio.refreshProject(choose: clip.id)
        video.synchronizeGrade()
        #expect(video.activeDraft == nil && video.hasDraftControls && !video.canExportVideo)
        let refused = video.applyGrade()
        #expect(!refused && video.exposure == 0)
        video.discardControlDraft()
        video.seek(3)
        video.setCut()
        video.seek(0)
        video.previewDraft(exposure: 0.5, saturation: 1.25)
        #expect(video.activeDraft?.frames == 0..<3)
        video.seek(1)
        await video.frameTask?.value
        let preview = video.exposure
        video.seek(3)
        #expect(video.exposure == last.exposureEV && video.hasDraftControls)
        let saved = video.applyGrade()
        await video.frameTask?.value
        #expect(saved)
        let result = try #require(video.recipe)
        #expect(result.resolved(at: source.frameIndex.samples[1].pts).globalOps.exposureEV == preview)
        for frame in source.frameIndex.samples {
            let original = animated.resolved(at: frame.pts).globalOps
            let ops = result.resolved(at: frame.pts).globalOps
            #expect(ops.warmth == original.warmth)
            #expect(ops.exposureEV == original.exposureEV + (frame.sampleIndex < 3 ? 0.5 : 0))
            #expect(ops.saturation == (frame.sampleIndex < 3 ? 1.25 : 1))
        }
    }
}
