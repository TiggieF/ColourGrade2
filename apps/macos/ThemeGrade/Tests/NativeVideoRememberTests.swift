import CoreGraphics
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

@MainActor
struct NativeVideoRememberTests {
    enum SpatialTreatment: String, CaseIterable, Sendable {
        case localExposure, protectedExposure
    }

    @Test(arguments: SpatialTreatment.allCases)
    func rememberedResultAppliesTheSavedSpatialGrade(_ treatment: SpatialTreatment) async throws {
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
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let theme = try state.createTheme(name: "Spatial example")
        let project = try state.createProject(name: "Spatial example", themeID: theme.id)
        let asset = try VideoAssetInput(url: original, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(source.frameIndex.coverage.start),
            sourceEnd: RationalTime(source.frameIndex.coverage.end), frameIndex: CanonicalJSON.encode(source.frameIndex),
            codec: source.codec, bitDepth: source.bitDepth, orientation: source.orientation,
            expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        let identity = RecipeV1(sourceAssetID: asset.id, clipInstanceID: asset.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: project.revision, asset: asset, recipe: identity)
        let edited = try saveSpatialGrade(treatment, sample: source.frameIndex.samples[2], source: source,
                                         asset: asset, project: project.id, state: state)

        studio.selectProject(project.id)
        let video = VideoStudio(studio: studio)
        video.reopenSelected()
        await video.operation?.value
        video.seek(edited.sampleIndex)
        #expect(!video.canRememberWorkingFrame)
        await video.frameTask?.value
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(video.canRememberWorkingFrame)
        let displayedOriginal = try #require(video.sourceFrameImage)
        let displayedResult = try #require(video.image)
        video.previewMode = .original
        #expect(try displayBytes(#require(video.previewing)) == displayBytes(displayedOriginal))
        video.previewMode = .split
        video.comparisonPosition = 0.25
        let comparison = try #require(video.previewComparison)
        #expect(comparison.fraction == 0.25)
        #expect(try displayBytes(comparison.original) == displayBytes(displayedOriginal))
        #expect(try displayBytes(#require(video.previewing)) == displayBytes(displayedResult))
        // A queued seek retains both sides from the same previous frame.
        video.seek(edited.sampleIndex + 1)
        #expect(video.showingPreviousPreview)
        #expect(try displayBytes(#require(video.previewComparison).original) == displayBytes(displayedOriginal))
        #expect(try displayBytes(#require(video.previewing)) == displayBytes(displayedResult))
        await video.frameTask?.value
        #expect(!video.showingPreviousPreview)
        #expect(video.previewComparison != nil)
        video.previewMode = .result
        #expect(video.previewComparison == nil)
        video.seek(edited.sampleIndex)
        await video.frameTask?.value
        video.previewDraft(exposure: -0.25)
        await video.frameTask?.value
        #expect(video.hasDraftControls && !video.canRememberWorkingFrame)
        video.seek(edited.sampleIndex)
        await video.frameTask?.value
        #expect(video.hasDraftControls && !video.canRememberWorkingFrame)
        video.discardControlDraft()
        await video.frameTask?.value
        try #require(video.canRememberWorkingFrame)
        #expect(video.clip?.workingGradeID == edited.gradeID)
        let expectedTime = try CanonicalJSON.value(edited.pts)
        let gradeID = edited.gradeID
        try video.rememberWorkingFrame { scope, payload, inputs in
            #expect(scope.gradeID == gradeID)
            #expect(scope.sourceDigest == source.sha256)
            #expect(payload["image"]?["source_time"] == expectedTime)
            #expect(inputs.count == 1)
            return .object(["descriptor": .object([
                "source_asset_id": .uuid(asset.id), "representative_sample_times": .array([expectedTime])
            ])])
        }
        let recording = try #require(video.operation)
        let job = try #require(video.operationJob)
        await recording.value
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(try state.jobState(job) == .succeeded)
        let example = try #require(try state.approvedExamples(projectID: project.id).first)
        #expect(example.gradeID == gradeID)
        #expect(try state.clip(id: asset.clipID).acceptedGradeID == gradeID)
        let descriptor = try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: example.descriptorDigest))
        #expect(descriptor["representative_sample_times"] == .array([expectedTime]))
        let originalPNG = try state.artifact(digest: example.sourcePreviewDigest)
        let resultPNG = try state.artifact(digest: example.resultPreviewDigest)
        let before = try StillMedia.open(originalPNG)
        let after = try StillMedia.open(resultPNG)
        #expect(before.width == source.orientedWidth && before.height == source.orientedHeight)
        #expect(after.width == before.width && after.height == before.height)

        func differences(in columns: Range<Int>) -> Float {
            var difference: Float = 0
            for y in 0..<before.height {
                for x in columns {
                    let index = (y * before.width + x) * 4
                    for offset in 0..<3 {
                        difference = max(difference, abs(before.rgba[index + offset] - after.rgba[index + offset]))
                    }
                }
            }
            return difference
        }
        let left = differences(in: 0..<(before.width / 4))
        let right = differences(in: (before.width * 3 / 4)..<before.width)
        switch treatment {
        case .localExposure:
            #expect(left > 0.05 && right < 0.0002)
        case .protectedExposure:
            #expect(left < 0.0002 && right > 0.05)
        }

        try video.rememberWorkingFrame { _, _, _ in .object(["descriptor": descriptor]) }
        let staleRecording = try #require(video.operation)
        let staleJob = try #require(video.operationJob)
        var newRecipe = try state.recipe(gradeID: gradeID)
        newRecipe.globalOps.exposureEV += 0.5
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                                        clipID: asset.clipID, baseGradeID: gradeID, recipe: newRecipe)
        await staleRecording.value
        #expect(try state.jobState(staleJob) == .stale)
        #expect(try state.approvedExamples(projectID: project.id).map(\.id) == [example.id])

        let receivingProject = try state.createProject(name: "Replay in another project", themeID: theme.id)
        studio.selectProject(receivingProject.id)
        let replay = try await studio.replayApprovedVideoFrame(example)
        #expect(replay.assetName == "Original.mov")
        #expect(replay.gradeLabel == (try state.grade(id: gradeID)).label)
        #expect(replay.sample.sampleIndex == edited.sampleIndex && replay.sample.pts == edited.pts)
        #expect(studio.project?.id == receivingProject.id && studio.clip == nil)
        #expect(try state.project(id: receivingProject.id) == receivingProject)
        let originalDisplay = try StillMedia.displayImage(before.rgba, width: before.width, height: before.height)
        let approvedDisplay = try StillMedia.displayImage(after.rgba, width: after.width, height: after.height)
        #expect(try displayBytes(replay.original) == displayBytes(originalDisplay))
        #expect(try displayBytes(replay.approved) == displayBytes(approvedDisplay))

        var tampered = try Data(contentsOf: original)
        tampered[tampered.count - 1] ^= 1
        try tampered.write(to: original, options: .atomic)
        await #expect(throws: PersistenceError.self) {
            try await studio.replayApprovedVideoFrame(example)
        }
        _ = try state.pinTheme(projectID: receivingProject.id, expectedRevision: receivingProject.revision,
                               themeID: theme.id, themeVersionID: project.themeVersionID)
        try studio.refreshProject()
        await #expect(throws: ContractError.self) {
            try await studio.replayApprovedVideoFrame(example)
        }
        try state.verifyIntegrity()
    }

    private func displayBytes(_ image: CGImage) throws -> Data {
        let bytes = try #require(image.dataProvider?.data)
        return bytes as Data
    }

    private func saveSpatialGrade(_ treatment: SpatialTreatment, sample: VideoFrameSample, source: VideoSource,
                                  asset: VideoAssetInput, project: UUID, state: ProjectCoordinator) throws
        -> (sampleIndex: Int, pts: RationalTime, gradeID: UUID) {
        let clip = try state.clip(id: asset.clipID)
        let frameIndexDigest = try #require(try state.asset(id: asset.id).frameIndexDigest)
        let frame = ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: source.sha256, frameIndexDigest: frameIndexDigest, orientation: source.orientation,
            orientedWidth: source.orientedWidth, orientedHeight: source.orientedHeight,
            sampleIndex: sample.sampleIndex, pts: sample.pts)
        _ = try state.saveManualMask(projectID: project, expectedRevision: state.project(id: project).revision,
            frame: frame, label: "Left half",
            edits: [ManualMaskEdit(operation: .add,
                shape: .box(from: MaskPoint(x: 0, y: 0), to: MaskPoint(x: 0.5, y: 1)))],
            viewport: MaskViewRect(x: 0, y: 0, width: Double(source.orientedWidth), height: Double(source.orientedHeight)))
        let proposed = try #require(try state.manualMasks(projectID: project, frame: frame).first)
        _ = try state.reviewMaskRevision(projectID: project, expectedRevision: state.project(id: project).revision,
            frame: frame, regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
        let approved = try #require(try state.manualMasks(projectID: project, frame: frame).first)
        let bundle = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))

        let baseGradeID: UUID
        var recipe: RecipeV1
        if treatment == .protectedExposure {
            let pin = try state.pinAppearance(projectID: project, expectedRevision: state.project(id: project).revision,
                clipID: clip.id, baseGradeID: clip.workingGradeID, maskTrackID: bundle.maskTrackID,
                maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange)
            baseGradeID = try #require(pin.gradeID)
            recipe = try state.recipe(gradeID: baseGradeID)
            recipe.globalOps.exposureEV = 1
        } else {
            baseGradeID = clip.workingGradeID
            recipe = try state.recipe(gradeID: baseGradeID)
            var exposure = OpsV1.identity
            exposure.exposureEV = 1
            recipe.localLayers = [LocalLayerV1(id: UUIDv7.make(), maskTrackID: bundle.maskTrackID,
                maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange, opacity: 1, ops: exposure)]
        }
        let saved = try state.commitManualGrade(projectID: project, expectedRevision: state.project(id: project).revision,
            clipID: clip.id, baseGradeID: baseGradeID, recipe: recipe)
        return (sample.sampleIndex, sample.pts, try #require(saved.gradeID))
    }
}
