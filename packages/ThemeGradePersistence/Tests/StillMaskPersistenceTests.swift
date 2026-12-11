import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence
import XCTest

final class StillMaskPersistenceTests: XCTestCase {
    func testReviewedStaticGradeAndLockBindExportAndSurvivePortableReopen() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Portrait")
        let project = try state.createProject(name: "Still", themeID: theme.id)
        let original = root.appending(path: "Source.png")
        let sourceBytes = Data("Managed still coordinator fixture".utf8)
        try sourceBytes.write(to: original)
        let input = StillAssetInput(url: original, width: 4, height: 6, profile: .sRGB, orientation: 6, managed: true)
        let base = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
        _ = try state.importStill(projectID: project.id, expectedRevision: 1, asset: input, recipe: base)
        let clip = try state.clip(id: input.clipID)
        let source = try state.asset(id: input.id)
        let range = try state.clipSourceRange(clipID: clip.id)
        let frame = try state.stillMaskFrame(clipID: clip.id)
        XCTAssertEqual(frame.sampleIndex, 0)
        XCTAssertEqual(frame.pts, range.start)
        XCTAssertEqual(frame.orientation, 6)
        XCTAssertEqual(try state.clipMappingDigest(clipID: clip.id, mappingID: clip.mappingID), frame.frameIndexDigest)
        XCTAssertNil(source.frameIndexDigest)
        XCTAssertNil(source.sourceRange)
        XCTAssertTrue(try state.trackedMasks(projectID: project.id, frame: frame).isEmpty)
        let nonSample = ManualMaskFrame(clipID: frame.clipID, mappingID: frame.mappingID, sourceAssetID: frame.sourceAssetID,
            sourceMediaDigest: frame.sourceMediaDigest, frameIndexDigest: frame.frameIndexDigest, orientation: frame.orientation,
            orientedWidth: frame.orientedWidth, orientedHeight: frame.orientedHeight, sampleIndex: 1, pts: frame.pts)
        XCTAssertThrowsError(try state.manualMasks(projectID: project.id, frame: nonSample))

        let viewport = MaskViewRect(x: 0, y: 0, width: 4, height: 6)
        func draft(_ label: String, top: Double, bottom: Double) throws -> SavedManualMask {
            let edit = ManualMaskEdit(operation: .add,
                shape: .box(from: MaskPoint(x: 0, y: top), to: MaskPoint(x: 1, y: bottom)))
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                frame: frame, label: label, edits: [edit], viewport: viewport)
            return try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first { $0.label == label })
        }
        func approve(_ pending: SavedManualMask) throws -> SavedManualMask {
            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                frame: frame, regionID: pending.id, priorManifestDigest: pending.manifestDigest, sourceRange: range)
            return try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first { $0.id == pending.id })
        }

        let pending = try draft("Background", top: 0, bottom: 0.25)
        XCTAssertThrowsError(try state.regionPlanningScope(projectID: project.id, expectedRevision: 3,
            clipID: clip.id, baseGradeID: clip.workingGradeID, maskRevisionDigest: pending.manifestDigest, sourceRange: range))
        let background = try approve(pending)
        let region = try state.regionPlanningScope(projectID: project.id, expectedRevision: 3,
            clipID: clip.id, baseGradeID: clip.workingGradeID, maskRevisionDigest: background.manifestDigest, sourceRange: range)
        let candidate = try XCTUnwrap(region.candidateIDs.first)
        let layerID = try XCTUnwrap(region.target.newLayerID)
        let edits: [RegionPlannerCandidate] = [.init(id: candidate, label: "Warmer background", edits: [
            .addLocalLayer(layerID: layerID, maskTrackID: region.target.maskTrackID,
                maskRevisionDigest: background.manifestDigest, sourceRange: range, opacity: 1, ops: OpsV1(warmth: 0.2))
        ])]
        let proposed = try state.materializeRegionCandidates(scope: region, candidates: edits, provenance: "fixture")
        let fittedID = try XCTUnwrap(proposed.candidateGrades[candidate])
        XCTAssertEqual(try state.clip(id: clip.id).workingGradeID, clip.workingGradeID)
        _ = try state.applyCandidate(projectID: project.id, expectedRevision: 3, clipID: clip.id,
            baseGradeID: clip.workingGradeID, gradeID: fittedID)
        try verifyStillExportReservation(state, projectID: project.id, clip: clip, source: source, range: range, gradeID: fittedID,
                                         excludedDigest: background.manifestDigest, target: root.appending(path: "Regional.png"))
        let protection = try approve(draft("Face", top: 0.75, bottom: 1))
        let reviewed = try MaskBundle.decode(state.artifact(digest: protection.manifestDigest))
        let pin = try state.pinAppearance(projectID: project.id, expectedRevision: 5, clipID: clip.id,
            baseGradeID: fittedID, maskTrackID: reviewed.maskTrackID, maskRevisionDigest: protection.manifestDigest,
            sourceRange: range)
        let lockedID = try XCTUnwrap(pin.gradeID)
        var edited = try state.recipe(gradeID: lockedID)
        edited.globalOps.exposureEV = 1
        let finished = try state.commitManualGrade(projectID: project.id, expectedRevision: 6, clipID: clip.id,
            baseGradeID: lockedID, recipe: edited)
        let gradeID = try XCTUnwrap(finished.gradeID)
        let preview = try state.previewLocalGrade(gradeID: gradeID)
        try preview.validatePreview(recipe: edited, sourceDigest: source.sha256, frameIndexDigest: frame.frameIndexDigest)
        XCTAssertThrowsError(try preview.frame(at: frame.pts, sampleIndex: 1))
        try verifyStillExportReservation(state, projectID: project.id, clip: clip, source: source, range: range, gradeID: gradeID,
                                         excludedDigest: protection.manifestDigest, target: root.appending(path: "Export.png"))

        let bundle = root.appending(path: "Portable.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)
        let portable = try ProjectCoordinator(root: root.appending(path: "Imported"))
        _ = try portable.importBundle(from: bundle)
        let baselineDigest = try state.grade(id: fittedID).recipeDigest
        for reopened in [try ProjectCoordinator(root: library), portable] {
            XCTAssertEqual(try reopened.stillMaskFrame(clipID: clip.id), frame)
            XCTAssertEqual(try reopened.sourceData(assetID: source.id), sourceBytes)
            let frozen = try reopened.freezeLocalGrade(gradeID: gradeID, sourceRange: range)
            try frozen.validateExport(recipe: edited, sourceDigest: source.sha256, frameIndexDigest: frame.frameIndexDigest,
                                      sourceRange: range)
            let replay = try frozen.frame(at: frame.pts, sampleIndex: 0)
            let active = try XCTUnwrap(replay.nodes[replay.rootRecipeDigest])
            XCTAssertEqual(active.localSamples.first?.coverage, background.plane.littleEndianBytes)
            XCTAssertEqual(active.appearanceLocks.first?.coverage, protection.plane.littleEndianBytes)
            XCTAssertEqual(replay.nodes[baselineDigest]?.recipe.globalOps.exposureEV, 0)
            XCTAssertEqual(replay.nodes[baselineDigest]?.localSamples.first?.operations.warmth, 0.2)
            try reopened.verifyIntegrity()
        }
        XCTAssertEqual(try Data(contentsOf: original), sourceBytes)
    }

    private func verifyStillExportReservation(_ state: ProjectCoordinator, projectID: UUID, clip: ClipRecord, source: AssetRecord,
                                              range: RationalRange, gradeID: UUID, excludedDigest: String, target: URL) throws {
        let token = ProjectCoordinator.newID()
        let recipeDigest = try state.grade(id: gradeID).recipeDigest
        let originalMapping = try state.clipMappingDigest(clipID: clip.id, mappingID: clip.mappingID)
        let mapping = try state.putArtifact(CanonicalJSON.encode([
            "source_range": CanonicalJSON.value(range), "clip_mapping_digest": .string(originalMapping)
        ] as [String: JSONValue]), mediaType: "application/json", role: "export_mapping", dependencies: [originalMapping])
        let plan = try state.freezeLocalGrade(gradeID: gradeID, sourceRange: range)
        let dependencies = plan.dependencyDigests + [recipeDigest, mapping, source.probeDigest]
        let revision = try state.project(id: projectID).revision
        func id(_ value: UUID) -> JSONValue { .string(value.uuidString.lowercased()) }
        func snapshot(_ included: [String]) throws -> Data {
            try CanonicalJSON.encode([
                "schema_version": .string("1.0.0"), "project_id": id(projectID),
                "project_revision": .string(String(revision)), "output_preset_id": .string("still_png16_srgb"),
                "destination_token": id(token),
                "grade_bindings": .array([.object(["clip_instance_id": id(clip.id), "grade_version_id": id(gradeID),
                                                   "recipe_digest": .string(recipeDigest)])]),
                "source_bindings": .array([.object(["source_asset_id": id(source.id), "source_digest": .string(source.sha256),
                                                    "interpretation_digest": .string(source.probeDigest)])]),
                "timeline_mapping": .array([.object(["clip_instance_id": id(clip.id), "clip_mapping_version_id": id(clip.mappingID),
                                                      "mapping_digest": .string(mapping)])]),
                "dependency_digests": .array(included.map(JSONValue.string))
            ] as [String: JSONValue])
        }
        XCTAssertTrue(dependencies.contains(excludedDigest))
        XCTAssertThrowsError(try state.beginStillExport(projectID: projectID, expectedRevision: revision,
            snapshot: snapshot(dependencies.filter { $0 != excludedDigest }), destination: target, destinationToken: token))
        let input = try snapshot(dependencies)
        let job = try state.beginStillExport(projectID: projectID, expectedRevision: revision, snapshot: input,
                                             destination: target, destinationToken: token)
        XCTAssertEqual(try state.jobInput(job), input)
        _ = try state.cancelJob(job)
        _ = try state.failStillExport(job, reason: "Cancelled after reservation")
    }
}
