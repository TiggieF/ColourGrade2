import CoreGraphics
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct ApprovedStillReplayTests {
    enum Treatment: String, CaseIterable, Sendable {
        case globalExposure, protectedExposure
    }

    @Test(arguments: Treatment.allCases)
    func replaysAnApprovedStillWithoutReplacingTheCurrentReference(_ treatment: Treatment) throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let theme = try state.createTheme(name: "Coast")
        let owner = try state.createProject(name: "Approved still", themeID: theme.id)
        let original = try writeStill("Original", rgba: [0.28, 0.20, 0.12, 1], in: root)
        let ownedClip = try importStill(original, projectID: owner.id, state: state)
        let approvedID = try saveGrade(treatment, clip: ownedClip, state: state)

        studio.selectProject(owner.id)
        let approvedPixels = try pixels(of: studio.resultImage)
        #expect(approvedPixels != (try pixels(of: studio.originalImage)))
        let sample = try #require(studio.preview)
        let recipe = try state.recipe(gradeID: approvedID)
        let renderer = try #require(studio.renderer)
        let rendered = try StillGradeFramePlan.render(sample, recipe: recipe, lut: nil, renderer: renderer,
            plan: studio.stillPreviewPlan(for: recipe, gradeID: approvedID))
        let savedPreview = try StillMedia.encode(rendered.rgba, width: sample.width, height: sample.height, preset: .png)
        let remembered = try state.rememberGrade(projectID: owner.id, expectedRevision: state.project(id: owner.id).revision,
            clipID: ownedClip.id, gradeID: approvedID, sourcePreview: Data(contentsOf: original), resultPreview: savedPreview,
            descriptor: Data(#"{"extractor_version":"tg-source-descriptor-1"}"#.utf8))
        var laterRecipe = recipe
        laterRecipe.globalOps.exposureEV = -0.5
        let later = try state.commitManualGrade(projectID: owner.id, expectedRevision: remembered.projectRevision,
            clipID: ownedClip.id, baseGradeID: approvedID, recipe: laterRecipe, label: "Later working grade")
        let laterID = try #require(later.gradeID)
        try studio.refreshProject(choose: ownedClip.id)
        #expect(studio.clip?.workingGradeID == laterID)
        #expect(try pixels(of: studio.resultImage) != approvedPixels)

        let consumer = try state.createProject(name: "Current still", themeID: theme.id)
        #expect(consumer.themeVersionID == remembered.themeVersionID)
        let current = try writeStill("Current", rgba: [0.13, 0.24, 0.31, 1], in: root)
        let currentClip = try importStill(current, projectID: consumer.id, state: state)
        let reference = try writeStill("Reference", rgba: [0.15, 0.10, 0.45, 1], in: root)
        let referenceInput = StillAssetInput(url: reference, width: 16, height: 12, profile: .sRGB)
        _ = try state.importReference(projectID: consumer.id, expectedRevision: state.project(id: consumer.id).revision,
                                      asset: referenceInput)
        _ = try state.setReferenceSelection(projectID: consumer.id, expectedRevision: state.project(id: consumer.id).revision,
            references: [ReferenceInput(sourceAssetID: referenceInput.id, imagePNG: Data(contentsOf: reference), width: 16,
                                        height: 12, facets: [ReferenceFacet.exposure.rawValue], strength: 0.6)])

        studio.selectProject(consumer.id)
        let savedProject = try #require(studio.project)
        let offered = try #require(studio.approvedOutcomes.first?.example)
        #expect(offered.gradeID == approvedID)
        let targetReference = try #require(studio.primaryReference)
        let targetReferencePixels = try pixels(of: studio.referenceImage)
        let targetResultPixels = try pixels(of: studio.resultImage)
        studio.replayExample(offered)

        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        #expect(studio.viewerMode == .approvedExample)
        #expect(try pixels(of: studio.approvedExampleImage) == approvedPixels)
        #expect(try pixels(of: studio.referenceImage) == targetReferencePixels)
        #expect(try pixels(of: studio.resultImage) == targetResultPixels)
        #expect(studio.primaryReference?.id == targetReference.id)
        #expect(studio.primaryReference?.imageDigest == targetReference.imageDigest)
        #expect(studio.strength == 0.6 && studio.facets == [.exposure])
        #expect(studio.clip == currentClip)
        #expect(try state.project(id: consumer.id) == savedProject)
        #expect(try state.clip(id: ownedClip.id).acceptedGradeID == approvedID)

        _ = try state.pinTheme(projectID: consumer.id, expectedRevision: savedProject.revision,
                               themeID: theme.id, themeVersionID: theme.currentVersionID)
        try studio.refreshProject(choose: currentClip.id)
        #expect(studio.viewerMode == .result && studio.approvedExampleImage == nil)
        #expect(studio.approvedOutcomes.isEmpty)
        studio.replayExample(offered)
        #expect(studio.error != nil && studio.approvedExampleImage == nil)
        #expect(try pixels(of: studio.referenceImage) == targetReferencePixels)
        try state.verifyIntegrity()
    }

    private func importStill(_ url: URL, projectID: UUID, state: ProjectCoordinator) throws -> ClipRecord {
        let asset = StillAssetInput(url: url, width: 16, height: 12, profile: .sRGB)
        let recipe = RecipeV1(sourceAssetID: asset.id, clipInstanceID: asset.clipID, inputProfileID: .sRGB)
        _ = try state.importStill(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
                                  asset: asset, recipe: recipe)
        return try state.clip(id: asset.clipID)
    }

    private func saveGrade(_ treatment: Treatment, clip: ClipRecord, state: ProjectCoordinator) throws -> UUID {
        var base = clip.workingGradeID
        if treatment == .protectedExposure {
            let frame = try state.stillMaskFrame(clipID: clip.id)
            _ = try state.saveManualMask(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
                frame: frame, label: "Protected half",
                edits: [ManualMaskEdit(operation: .add,
                    shape: .box(from: MaskPoint(x: 0, y: 0), to: MaskPoint(x: 0.5, y: 1)))],
                viewport: MaskViewRect(x: 0, y: 0, width: 16, height: 12))
            let proposed = try #require(try state.manualMasks(projectID: clip.projectID, frame: frame).first)
            _ = try state.reviewMaskRevision(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
                frame: frame, regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
            let approved = try #require(try state.manualMasks(projectID: clip.projectID, frame: frame).first)
            let mask = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))
            let pin = try state.pinAppearance(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
                clipID: clip.id, baseGradeID: base, maskTrackID: mask.maskTrackID, maskRevisionDigest: approved.manifestDigest,
                sourceRange: approved.sourceRange)
            base = try #require(pin.gradeID)
        }
        var recipe = try state.recipe(gradeID: base)
        recipe.globalOps.exposureEV = 1
        let saved = try state.commitManualGrade(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
                                                clipID: clip.id, baseGradeID: base, recipe: recipe)
        return try #require(saved.gradeID)
    }

    private func writeStill(_ name: String, rgba: [Float], in root: URL) throws -> URL {
        let url = root.appending(path: name + ".png")
        let pixels = (0..<(16 * 12)).flatMap { _ in rgba }
        try StillMedia.encode(pixels, width: 16, height: 12, preset: .png).write(to: url)
        return url
    }

    private func pixels(of image: CGImage?) throws -> String {
        let data = try #require(image?.dataProvider?.data)
        return ContentDigest.sha256(data as Data)
    }
}
