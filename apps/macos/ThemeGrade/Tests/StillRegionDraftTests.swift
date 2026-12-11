import CoreGraphics
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

@MainActor
struct StillRegionDraftTests {
    @Test func aRegionalMatchCannotEraseAnAdjustmentMadeWhileFitting() async throws {
        _ = try await NativeCapabilities.current()
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        studio.createProject("Regional match while editing")
        studio.importStill(try fixture("Source", rgba: [0.15, 0.19, 0.29, 1], in: root))
        studio.facets = [.exposure]
        studio.importStill(try fixture("Reference", rgba: [0.29, 0.35, 0.45, 1], in: root), asReference: true)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let project = try #require(studio.project)
        let clip = try #require(studio.clip)
        let frame = try state.stillMaskFrame(clipID: clip.id)
        studio.setStillReferenceRegion(StillReferenceRectangle(0, 0, 500_000, 1_000_000), for: .source)
        studio.setStillReferenceRegion(StillReferenceRectangle(250_000, 0, 750_000, 1_000_000), for: .reference)

        studio.fitSelectedStillRegions(run: Self.fittedExposure(for: clip.workingGradeID))
        let fitting = try #require(studio.currentOperation)
        let ticket = try #require(studio.activeJob)
        // This runs on the main actor before the queued worker completion can publish a candidate.
        studio.edit { $0.exposureEV = 0.25 }
        try #require(studio.draft?.globalOps.exposureEV == 0.25)
        let draftPixels = try pixels(of: studio.resultImage)
        await fitting.value

        #expect(try pixels(of: studio.resultImage) == draftPixels)
        #expect(studio.pendingStillRegionFit == nil)
        #expect(try state.project(id: project.id).revision == project.revision)
        #expect(try state.clip(id: clip.id).workingGradeID == clip.workingGradeID)
        #expect(try state.manualMasks(projectID: project.id, frame: frame).isEmpty)
        #expect(try state.grades(clipID: clip.id).map(\.id) == [clip.workingGradeID])
        #expect(try state.jobState(ticket) == .cancelled)
        try #require(studio.draft?.globalOps.exposureEV == 0.25)
        #expect(!studio.canFitStillReference)
        studio.fitSelectedReference(version: .enhanced)
        #expect(studio.currentOperation == nil)

        studio.commitDraft(label: "Save the manual adjustment")
        let adjusted = try #require(studio.clip)
        #expect(adjusted.workingGradeID != clip.workingGradeID)
        #expect(studio.recipe?.globalOps.exposureEV == 0.25)
        studio.fitSelectedStillRegions(run: Self.fittedExposure(for: adjusted.workingGradeID))
        await studio.currentOperation?.value
        let fit = try #require(studio.pendingStillRegionFit, Comment(rawValue: studio.error ?? ""))
        #expect(fit.baseGradeID == adjusted.workingGradeID)
        try studio.applyStillRegionFit()
        #expect(studio.clip?.workingGradeID == fit.gradeID)
        #expect(studio.recipe?.globalOps.exposureEV == 0.25)
        #expect(studio.recipe?.localLayers.first?.ops.exposureEV == 0.6)
        try state.verifyIntegrity()
    }

    private nonisolated static func fittedExposure(for gradeID: UUID) -> AnalysisRunner {
        { scope, payload, inputs in
            guard let paired = payload["paired_regions"], let reference = payload["reference_id"],
                  let base = payload["base_recipe_digest"], inputs.count == 2 else { throw WorkerError.protocolFailure }
            #expect(scope.gradeID == gradeID)
            var operations = OpsV1.identity
            operations.exposureEV = 0.6
            return try .object([
                "paired_regions_sha256": .string(ContentDigest.sha256(CanonicalJSON.encode(paired))),
                "reference_id": reference, "base_recipe_digest": base,
                "fit_version": .string(ReferenceFitVersion.enhanced.rawValue), "fit_status": .string("fitted"),
                "candidate_ops": CanonicalJSON.value(operations)
            ])
        }
    }

    private func fixture(_ title: String, rgba: [Float], in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        let pixels = (0..<(16 * 16)).flatMap { _ in rgba }
        try StillMedia.encode(pixels, width: 16, height: 16, preset: .png).write(to: url)
        return url
    }

    private func pixels(of image: CGImage?) throws -> String {
        let data = try #require(image?.dataProvider?.data)
        return ContentDigest.sha256(data as Data)
    }
}
