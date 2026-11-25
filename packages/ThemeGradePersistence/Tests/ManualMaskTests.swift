import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence
import XCTest

final class ManualMaskTests: XCTestCase {
    func testRegionPlannerPublishesOnlyAnAuthorizedReviewedMaskRevision() throws {
        try withVideo { _, state, project, frame, _ in
            let clip = try state.clip(id: frame.clipID)
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                label: "Jacket", edits: [topLeftBox], viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let pending = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            XCTAssertThrowsError(try state.regionPlanningScope(projectID: project.id, expectedRevision: 3,
                clipID: clip.id, baseGradeID: clip.workingGradeID, maskRevisionDigest: pending.manifestDigest,
                sourceRange: pending.sourceRange))
            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: pending.id, priorManifestDigest: pending.manifestDigest, sourceRange: pending.sourceRange)
            let reviewed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let scope = try state.regionPlanningScope(projectID: project.id, expectedRevision: 3,
                clipID: clip.id, baseGradeID: clip.workingGradeID, maskRevisionDigest: reviewed.manifestDigest,
                sourceRange: reviewed.sourceRange)
            let added = try XCTUnwrap(scope.target.newLayerID)
            let id = try XCTUnwrap(scope.candidateIDs.first)
            let brighter = OpsV1(exposureEV: 0.75)
            func candidate(digest: String) -> RegionPlannerCandidate {
                .init(id: id, label: "Brighter jacket", edits: [
                    .addLocalLayer(layerID: added, maskTrackID: scope.target.maskTrackID, maskRevisionDigest: digest,
                                   sourceRange: reviewed.sourceRange, opacity: 0.8, ops: brighter)
                ])
            }
            XCTAssertThrowsError(try state.materializeRegionCandidates(scope: scope,
                candidates: [candidate(digest: pending.manifestDigest)], provenance: "fixture"))
            XCTAssertTrue(try state.proposals(projectID: project.id, clipID: clip.id).isEmpty)
            let receipt = try state.materializeRegionCandidates(scope: scope,
                candidates: [candidate(digest: reviewed.manifestDigest)], provenance: "fixture")
            let gradeID = try XCTUnwrap(receipt.candidateGrades[id])
            let recipe = try state.recipe(gradeID: gradeID)
            XCTAssertEqual(recipe.localLayers.only?.maskRevisionDigest, reviewed.manifestDigest)
            XCTAssertEqual(recipe.localLayers.only?.ops.exposureEV, 0.75)
            XCTAssertEqual(recipe.globalOps, .identity)
            XCTAssertEqual(try state.clip(id: clip.id).workingGradeID, clip.workingGradeID)
            XCTAssertEqual(try state.project(id: project.id).revision, 3)
            XCTAssertNoThrow(try state.freezeLocalGrade(gradeID: gradeID, sourceRange: reviewed.sourceRange))

            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 3, frame: frame,
                label: "Sky", edits: [topLeftBox], viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let skyPending = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first { $0.label == "Sky" })
            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 4, frame: frame,
                regionID: skyPending.id, priorManifestDigest: skyPending.manifestDigest, sourceRange: skyPending.sourceRange)
            let sky = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first { $0.label == "Sky" })
            let skyTrack = try MaskBundle.decode(state.artifact(digest: sky.manifestDigest)).maskTrackID
            let skyLayer = LocalLayerV1(id: UUIDv7.make(), maskTrackID: skyTrack, maskRevisionDigest: sky.manifestDigest,
                sourceRange: sky.sourceRange, opacity: 0.3, ops: OpsV1(saturation: 0.95))
            var comparisonBase = recipe
            comparisonBase.localLayers[0].keyframes = [
                GradeKeyframe(sourceTime: frame.pts, ops: OpsV1(exposureEV: 0.25), interpolation: .hold)
            ]
            comparisonBase.localLayers.append(skyLayer)
            let committed = try state.commitManualGrade(projectID: project.id, expectedRevision: 4, clipID: clip.id,
                baseGradeID: clip.workingGradeID, recipe: comparisonBase)
            let working = try XCTUnwrap(committed.gradeID)
            let localScope = try state.regionPlanningScope(projectID: project.id, expectedRevision: 5, clipID: clip.id,
                baseGradeID: working, maskRevisionDigest: reviewed.manifestDigest, sourceRange: reviewed.sourceRange)
            XCTAssertEqual(localScope.target.editableLayerIDs, [added])
            let editID = try XCTUnwrap(localScope.candidateIDs.first)
            let forbidden = RegionPlannerCandidate(id: editID, label: "Change the sky", edits: [
                .setLocalOpacity(layerID: skyLayer.id, opacity: 0.9)
            ])
            XCTAssertThrowsError(try state.materializeRegionCandidates(scope: localScope, candidates: [forbidden], provenance: "fixture"))
            let localEdit = RegionPlannerCandidate(id: editID, label: "Warm jacket", edits: [
                .setLocalParameter(layerID: added, parameter: .warmth, value: .number(0.2)),
                .setLocalOpacity(layerID: added, opacity: 0.4)
            ])
            let localReceipt = try state.materializeRegionCandidates(scope: localScope, candidates: [localEdit], provenance: "fixture")
            let localRecipe = try state.recipe(gradeID: XCTUnwrap(localReceipt.candidateGrades[editID]))
            XCTAssertEqual(localRecipe.localLayers.map(\.id), [added, skyLayer.id])
            XCTAssertEqual(localRecipe.localLayers[1], skyLayer)
            XCTAssertEqual(localRecipe.localLayers[0].opacity, 0.4)
            XCTAssertEqual(localRecipe.localLayers[0].operations(at: frame.pts)?.warmth, 0.2)
            XCTAssertEqual(localRecipe.localLayers[0].operations(at: frame.pts)?.exposureEV, 0.25)
        }
    }

    func testRegionPlannerUsesExistingTargetsAndPinsAnAuthorizedAppearanceBaseline() throws {
        try withVideo { _, state, project, frame, _ in
            let clip = try state.clip(id: frame.clipID)
            let names = ["Subject", "Jacket"]
            for (offset, name) in names.enumerated() {
                let revision = Int64(3 + offset)
                _ = try state.saveManualMask(projectID: project.id, expectedRevision: revision - 1, frame: frame,
                    label: name, edits: [topLeftBox], viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
                let pending = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first { $0.label == name })
                let clarification = try state.reviewedRegionPlanningOptions(projectID: project.id, frame: frame)
                XCTAssertFalse(clarification.options.contains { $0.id == pending.id })
                _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: revision, frame: frame,
                    regionID: pending.id, priorManifestDigest: pending.manifestDigest, sourceRange: pending.sourceRange)
            }
            let clarification = try state.reviewedRegionPlanningOptions(projectID: project.id, frame: frame)
            XCTAssertEqual(clarification.reasonCode, "TARGET_AMBIGUOUS")
            XCTAssertEqual(clarification.options.map(\.label), ["Jacket", "Subject"])
            XCTAssertEqual(clarification, try state.reviewedRegionPlanningOptions(projectID: project.id, frame: frame))
            let jacket = try XCTUnwrap(clarification.options.first)
            let subject = try XCTUnwrap(clarification.options.last)
            let instruction = try state.recordInstruction(projectID: project.id, expectedRevision: 4,
                clipID: clip.id, text: "Keep the jacket unchanged.", scope: .region,
                region: (jacket.maskRevisionDigest, jacket.sourceRange))
            let feedbackID = try XCTUnwrap(instruction.feedbackID)
            let plan = try state.regionPlanningScope(projectID: project.id, expectedRevision: 5,
                clipID: clip.id, baseGradeID: clip.workingGradeID, maskRevisionDigest: jacket.maskRevisionDigest,
                sourceRange: jacket.sourceRange, allowAppearanceLock: true, userFeedbackID: feedbackID)
            XCTAssertEqual(plan.userFeedbackID, feedbackID)
            let baseline = try state.grade(id: clip.workingGradeID)
            let options = try state.manualMasks(projectID: project.id, frame: frame)
            XCTAssertEqual(jacket.id, options.first { $0.label == "Jacket" }?.id)
            let foreignTrack = try MaskBundle.decode(state.artifact(digest: subject.maskRevisionDigest)).maskTrackID
            func request(track: UUID, digest: String, baseline: UUID, index: Int = 0) -> RegionPlannerCandidate {
                .init(id: plan.candidateIDs[index], label: "Keep jacket", edits: [
                    .requestAppearanceLock(maskTrackID: track, maskRevisionDigest: digest, sourceRange: jacket.sourceRange,
                                           baselineGradeVersionID: baseline)
                ])
            }
            let valid = request(track: plan.target.maskTrackID, digest: jacket.maskRevisionDigest, baseline: baseline.id)
            let wrongBaseline = request(track: plan.target.maskTrackID, digest: jacket.maskRevisionDigest,
                                        baseline: UUIDv7.make(), index: 1)
            let foreignMask = request(track: foreignTrack, digest: subject.maskRevisionDigest, baseline: baseline.id, index: 1)
            for invalid in [wrongBaseline, foreignMask] {
                XCTAssertThrowsError(try state.materializeRegionCandidates(scope: plan,
                    candidates: [valid, invalid], provenance: "fixture"))
                XCTAssertTrue(try state.proposals(projectID: project.id, clipID: clip.id).isEmpty)
            }
            let receipt = try state.materializeRegionCandidates(scope: plan, candidates: [valid], provenance: "fixture")
            XCTAssertEqual(receipt, try state.materializeRegionCandidates(scope: plan, candidates: [valid], provenance: "fixture"))
            let gradeID = try XCTUnwrap(receipt.candidateGrades[valid.id])
            let stored = try XCTUnwrap(state.recipe(gradeID: gradeID).appearanceLocks.only)
            XCTAssertEqual(stored.baselineRecipeDigest, baseline.recipeDigest)
            XCTAssertEqual(stored.baselineGradeVersionID, baseline.id)
            XCTAssertEqual(stored.maskRevisionDigest, jacket.maskRevisionDigest)
            XCTAssertEqual(try state.clip(id: clip.id).workingGradeID, baseline.id)
            let applied = try state.applyCandidate(projectID: project.id, expectedRevision: 5, clipID: clip.id,
                                                    baseGradeID: baseline.id, gradeID: gradeID)
            let feedback = try XCTUnwrap(state.feedback(projectID: project.id).first { $0.id == applied.feedbackID })
            XCTAssertEqual(feedback.scope, .region)
            XCTAssertNil(try state.clip(id: clip.id).acceptedGradeID)
        }
    }

    func testAppearanceLockPinsAncestorAcrossEditsUnlockAndPortableReplay() throws {
        try withVideo { root, state, project, frame, _ in
            let initial = try state.clip(id: frame.clipID)
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                label: "Keep this region", edits: [topLeftBox],
                viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let proposed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let proposedBundle = try MaskBundle.decode(state.artifact(digest: proposed.manifestDigest))
            XCTAssertThrowsError(try state.pinAppearance(projectID: project.id, expectedRevision: 3, clipID: frame.clipID,
                baseGradeID: initial.workingGradeID, maskTrackID: proposedBundle.maskTrackID,
                maskRevisionDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange))
            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
            let approved = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let fullRange = try XCTUnwrap(state.asset(id: frame.sourceAssetID).sourceRange)
            XCTAssertThrowsError(try state.pinAppearance(projectID: project.id, expectedRevision: 3, clipID: frame.clipID,
                baseGradeID: initial.workingGradeID, maskTrackID: proposedBundle.maskTrackID,
                maskRevisionDigest: approved.manifestDigest, sourceRange: fullRange)) {
                XCTAssertEqual($0 as? MaskBundleError, .invalidReview)
            }
            let pin = try state.pinAppearance(projectID: project.id, expectedRevision: 3, clipID: frame.clipID,
                baseGradeID: initial.workingGradeID, maskTrackID: proposedBundle.maskTrackID,
                maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange)
            let pinnedID = try XCTUnwrap(pin.gradeID)
            let lockID = try XCTUnwrap(pin.appearanceLockID)
            let baseline = try state.grade(id: initial.workingGradeID)
            var recipe = try state.recipe(gradeID: pinnedID)
            XCTAssertEqual(recipe.appearanceLocks.only?.baselineGradeVersionID, baseline.id)
            XCTAssertEqual(recipe.appearanceLocks.only?.baselineRecipeDigest, baseline.recipeDigest)
            var unsafeEdit = recipe
            unsafeEdit.appearanceLocks = []
            XCTAssertThrowsError(try state.commitManualGrade(projectID: project.id, expectedRevision: 4, clipID: frame.clipID,
                baseGradeID: pinnedID, recipe: unsafeEdit))
            recipe.globalOps.exposureEV = 1
            let edit = try state.commitManualGrade(projectID: project.id, expectedRevision: 4, clipID: frame.clipID,
                baseGradeID: pinnedID, recipe: recipe)
            let editedID = try XCTUnwrap(edit.gradeID)
            let frozen = try state.freezeLocalGrade(gradeID: editedID, sourceRange: approved.sourceRange)
            let inputs = try frozen.frame(at: frame.pts, sampleIndex: frame.sampleIndex)
            XCTAssertEqual(inputs.nodes[inputs.rootRecipeDigest]?.appearanceLocks.only?.coverage, approved.plane.littleEndianBytes)
            XCTAssertEqual(inputs.nodes[baseline.recipeDigest]?.recipe.globalOps.exposureEV, 0)
            XCTAssertTrue(frozen.dependencyDigests.contains(baseline.recipeDigest))

            let commandID = ProjectCoordinator.newID()
            let unlocked = try state.unlockAppearance(projectID: project.id, expectedRevision: 5, clipID: frame.clipID,
                baseGradeID: editedID, lockIDs: [lockID], commandID: commandID)
            XCTAssertEqual(try state.unlockAppearance(projectID: project.id, expectedRevision: 5, clipID: frame.clipID,
                baseGradeID: editedID, lockIDs: [lockID], commandID: commandID), unlocked)
            XCTAssertTrue(try state.recipe(gradeID: XCTUnwrap(unlocked.gradeID)).appearanceLocks.isEmpty)
            XCTAssertEqual(try state.recipe(gradeID: editedID), recipe)
            XCTAssertEqual(try state.grade(id: baseline.id), baseline)

            let nested = try state.pinAppearance(projectID: project.id, expectedRevision: 6, clipID: frame.clipID,
                baseGradeID: XCTUnwrap(unlocked.gradeID), maskTrackID: proposedBundle.maskTrackID,
                maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange, baselineGradeVersionID: editedID)
            let nestedID = try XCTUnwrap(nested.gradeID)
            let pinnedGrade = try state.grade(id: editedID)
            let plan = try state.freezeLocalGrade(gradeID: nestedID, sourceRange: approved.sourceRange)
            XCTAssertTrue(plan.dependencyDigests.contains(pinnedGrade.recipeDigest))
            XCTAssertEqual(try plan.frame(at: frame.pts, sampleIndex: frame.sampleIndex).nodes.count, 3)

            let asset = try state.asset(id: frame.sourceAssetID)
            let mappingDigest = try state.clipMappingDigest(clipID: frame.clipID, mappingID: frame.mappingID)
            let mappingData = try CanonicalJSON.encode([
                "source_range": CanonicalJSON.value(approved.sourceRange), "clip_mapping_digest": .string(mappingDigest)
            ] as [String: JSONValue])
            let mapping = try state.putArtifact(mappingData, mediaType: "application/json", role: "export_mapping",
                                                dependencies: [mappingDigest])
            let nestedRecipeDigest = try state.grade(id: nestedID).recipeDigest
            let token = ProjectCoordinator.newID()
            let clipID = JSONValue.string(frame.clipID.uuidString.lowercased())
            let pins = plan.dependencyDigests + [nestedRecipeDigest, mapping, asset.probeDigest]
            func snapshot(_ pins: [String]) throws -> Data {
                try CanonicalJSON.encode([
                    "schema_version": .string("1.0.0"), "project_id": .string(project.id.uuidString.lowercased()),
                    "project_revision": .string("7"), "output_preset_id": .string("master_prores422hq_709"),
                    "destination_token": .string(token.uuidString.lowercased()),
                    "grade_bindings": .array([.object([
                        "clip_instance_id": clipID, "grade_version_id": .string(nestedID.uuidString.lowercased()),
                        "recipe_digest": .string(nestedRecipeDigest)
                    ])]),
                    "source_bindings": .array([.object([
                        "source_asset_id": .string(asset.id.uuidString.lowercased()), "source_digest": .string(asset.sha256),
                        "interpretation_digest": .string(asset.probeDigest), "frame_index_digest": .string(frame.frameIndexDigest)
                    ])]),
                    "timeline_mapping": .array([.object([
                        "clip_instance_id": clipID, "clip_mapping_version_id": .string(frame.mappingID.uuidString.lowercased()),
                        "mapping_digest": .string(mapping)
                    ])]),
                    "dependency_digests": .array(pins.map(JSONValue.string))
                ] as [String: JSONValue])
            }
            let destination = root.appending(path: "Locked export.mov")
            XCTAssertThrowsError(try state.beginVideoExport(projectID: project.id, expectedRevision: 7,
                snapshot: snapshot(pins.filter { $0 != pinnedGrade.recipeDigest }), destination: destination, destinationToken: token)) {
                XCTAssertEqual($0 as? PersistenceError, .invalid("Locked export is missing a frozen baseline or mask dependency"))
            }
            let snapshotBytes = try snapshot(pins)
            let ticket = try state.beginVideoExport(projectID: project.id, expectedRevision: 7,
                snapshot: snapshotBytes, destination: destination, destinationToken: token)
            XCTAssertEqual(try state.jobInput(ticket), snapshotBytes)
            _ = try state.cancelJob(ticket)

            let bundleURL = root.appending(path: "Locked.themegrade")
            _ = try state.exportProjectBundle(projectID: project.id, to: bundleURL, mediaPolicy: .linked)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            _ = try imported.importBundle(from: bundleURL)
            let replay = try imported.freezeLocalGrade(gradeID: editedID, sourceRange: approved.sourceRange)
            let replayInputs = try replay.frame(at: frame.pts, sampleIndex: frame.sampleIndex)
            XCTAssertEqual(replayInputs.nodes[replayInputs.rootRecipeDigest]?.appearanceLocks.only?.lock.id, lockID)
            XCTAssertEqual(replayInputs.nodes[baseline.recipeDigest]?.recipe.globalOps.exposureEV, 0)
            let nestedReplay = try imported.freezeLocalGrade(gradeID: nestedID, sourceRange: approved.sourceRange)
            let nestedInputs = try nestedReplay.frame(at: frame.pts, sampleIndex: frame.sampleIndex)
            XCTAssertEqual(nestedInputs.nodes.count, 3)
            XCTAssertEqual(nestedInputs.nodes[pinnedGrade.recipeDigest]?.appearanceLocks.only?.lock.id, lockID)
            try imported.verifyIntegrity()

            let preview = try XCTUnwrap(Data(base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX1sAAAAASUVORK5CYII="))
            let remembered = try state.rememberGrade(projectID: project.id, expectedRevision: 7,
                clipID: frame.clipID, gradeID: nestedID, sourcePreview: preview, resultPreview: preview,
                descriptor: Data("{}".utf8))
            XCTAssertEqual(remembered.state, .succeeded)
            let themeBundle = root.appending(path: "Locked theme.themegrade")
            _ = try state.exportThemeBundle(themeID: project.themeID, versionID: XCTUnwrap(remembered.themeVersionID),
                                            to: themeBundle, mediaPolicy: .linked)
            let importedTheme = try ProjectCoordinator(root: root.appending(path: "Imported theme"))
            _ = try importedTheme.importBundle(from: themeBundle)
            XCTAssertTrue(try importedTheme.projects().isEmpty)
            let themeReplay = try importedTheme.freezeLocalGrade(gradeID: nestedID, sourceRange: approved.sourceRange)
            XCTAssertEqual(try themeReplay.frame(at: frame.pts, sampleIndex: frame.sampleIndex).nodes.count, 3)
            try importedTheme.verifyIntegrity()
        }
    }

    func testAppearanceLocksRejectDifferentBaselineOverlapAndLocalProposals() throws {
        try withVideo { _, state, project, frame, _ in
            let initial = try state.clip(id: frame.clipID)
            let masks = try (0..<2).map { offset -> (String, MaskBundle, RationalRange) in
                let name = "Jacket \(offset)"
                _ = try state.saveManualMask(projectID: project.id, expectedRevision: Int64(2 + offset), frame: frame,
                    label: name, edits: [topLeftBox], viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
                let proposed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first { $0.label == name })
                _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: Int64(3 + offset), frame: frame,
                    regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
                let reviewed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first { $0.label == name })
                return (reviewed.manifestDigest, try MaskBundle.decode(state.artifact(digest: reviewed.manifestDigest)), reviewed.sourceRange)
            }
            let first = try state.pinAppearance(projectID: project.id, expectedRevision: 4, clipID: frame.clipID,
                baseGradeID: initial.workingGradeID, maskTrackID: masks[0].1.maskTrackID,
                maskRevisionDigest: masks[0].0, sourceRange: masks[0].2)
            let pinned = try XCTUnwrap(first.gradeID)
            let firstLock = try XCTUnwrap(first.appearanceLockID)
            XCTAssertThrowsError(try state.pinAppearance(projectID: project.id, expectedRevision: 5, clipID: frame.clipID,
                baseGradeID: pinned, maskTrackID: masks[1].1.maskTrackID,
                maskRevisionDigest: masks[1].0, sourceRange: masks[1].2)) { error in
                guard case let .overlap(a, aRange, b, bRange) = error as? AppearanceLockError else {
                    return XCTFail("Expected a specific overlap conflict, received \(error)")
                }
                XCTAssertTrue([a, b].contains(firstLock))
                XCTAssertEqual(aRange, masks[0].2)
                XCTAssertEqual(bRange, masks[1].2)
            }
            let second = try state.pinAppearance(projectID: project.id, expectedRevision: 5, clipID: frame.clipID,
                baseGradeID: pinned, maskTrackID: masks[1].1.maskTrackID,
                maskRevisionDigest: masks[1].0, sourceRange: masks[1].2, baselineGradeVersionID: initial.workingGradeID)
            let doubleLock = try XCTUnwrap(second.gradeID)
            let frozen = try state.freezeLocalGrade(gradeID: doubleLock, sourceRange: masks[1].2)
            let input = try frozen.frame(at: frame.pts, sampleIndex: frame.sampleIndex)
            XCTAssertEqual(input.nodes.count, 2)
            XCTAssertEqual(input.nodes[input.rootRecipeDigest]?.appearanceLocks.count, 2)
            let scope = try state.regionPlanningScope(projectID: project.id, expectedRevision: 6,
                clipID: frame.clipID, baseGradeID: doubleLock, maskRevisionDigest: masks[0].0, sourceRange: masks[0].2)
            let layerID = try XCTUnwrap(scope.target.newLayerID)
            let candidate = RegionPlannerCandidate(id: try XCTUnwrap(scope.candidateIDs.first), label: "Brighten jacket",
                edits: [.addLocalLayer(layerID: layerID, maskTrackID: masks[0].1.maskTrackID,
                    maskRevisionDigest: masks[0].0, sourceRange: masks[0].2, opacity: 1, ops: OpsV1(exposureEV: 0.25))])
            XCTAssertThrowsError(try state.materializeRegionCandidates(scope: scope, candidates: [candidate], provenance: "fixture")) {
                guard case let .localChange(id, _, _) = $0 as? AppearanceLockError else {
                    return XCTFail("Expected a local edit conflict, received \($0)")
                }
                XCTAssertEqual(id, layerID)
            }
            XCTAssertEqual(try state.project(id: project.id).revision, 6)
            XCTAssertNil(try state.clip(id: frame.clipID).acceptedGradeID)
            XCTAssertEqual(try state.clip(id: frame.clipID).workingGradeID, doubleLock)

            _ = try state.undoGrade(projectID: project.id, expectedRevision: 6, clipID: frame.clipID)
            XCTAssertThrowsError(try state.pinAppearance(projectID: project.id, expectedRevision: 7, clipID: frame.clipID,
                baseGradeID: pinned, maskTrackID: masks[1].1.maskTrackID,
                maskRevisionDigest: masks[1].0, sourceRange: masks[1].2, baselineGradeVersionID: doubleLock)) {
                XCTAssertEqual($0 as? AppearanceLockError, .invalidBaseline)
            }
        }
    }

    func testAppearanceBaselineDepthAdmitsSixteenAndRejectsSeventeen() throws {
        try withVideo { _, state, project, frame, _ in
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                label: "Protected", edits: [topLeftBox], viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let proposed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
            let mask = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let track = try MaskBundle.decode(state.artifact(digest: mask.manifestDigest)).maskTrackID
            var working = try state.clip(id: frame.clipID).workingGradeID
            var ancestor = working
            var revision: Int64 = 3
            for depth in 1...16 {
                let pinned = try state.pinAppearance(projectID: project.id, expectedRevision: revision, clipID: frame.clipID,
                    baseGradeID: working, maskTrackID: track, maskRevisionDigest: mask.manifestDigest,
                    sourceRange: mask.sourceRange, baselineGradeVersionID: ancestor)
                ancestor = try XCTUnwrap(pinned.gradeID)
                revision += 1
                if depth == 16 {
                    let frozen = try state.freezeLocalGrade(gradeID: ancestor, sourceRange: mask.sourceRange)
                    XCTAssertEqual(try frozen.frame(at: frame.pts, sampleIndex: frame.sampleIndex).nodes.count, 17)
                }
                let unlocked = try state.unlockAppearance(projectID: project.id, expectedRevision: revision,
                    clipID: frame.clipID, baseGradeID: ancestor, lockIDs: [try XCTUnwrap(pinned.appearanceLockID)])
                working = try XCTUnwrap(unlocked.gradeID)
                revision += 1
            }
            XCTAssertThrowsError(try state.pinAppearance(projectID: project.id, expectedRevision: revision, clipID: frame.clipID,
                baseGradeID: working, maskTrackID: track, maskRevisionDigest: mask.manifestDigest, sourceRange: mask.sourceRange,
                baselineGradeVersionID: ancestor)) {
                XCTAssertEqual($0 as? AppearanceLockError, .resourceLimit("Appearance baseline depth exceeds 16."))
            }
            XCTAssertEqual(try state.project(id: project.id).revision, revision)
            XCTAssertEqual(try state.clip(id: frame.clipID).workingGradeID, working)
        }
    }

    func testSavedLocalGradeFreezesOnlyReviewedOccurrenceCoverage() throws {
        try withVideo { root, state, project, frame, _ in
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                label: "Local grade mask", edits: [topLeftBox],
                viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let proposed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let mask = try MaskBundle.decode(state.artifact(digest: proposed.manifestDigest))
            let clip = try state.clip(id: frame.clipID)
            var recipe = try state.recipe(gradeID: clip.workingGradeID)
            var brighter = OpsV1.identity
            brighter.exposureEV = 1
            let id = ProjectCoordinator.newID()
            recipe.localLayers = [
                LocalLayerV1(id: id, maskTrackID: mask.maskTrackID, maskRevisionDigest: proposed.manifestDigest,
                    sourceRange: proposed.sourceRange, opacity: 0.75, ops: brighter)
            ]
            let first = try state.commitManualGrade(projectID: project.id, expectedRevision: 3, clipID: clip.id,
                baseGradeID: clip.workingGradeID, recipe: recipe)
            let proposedGradeID = try XCTUnwrap(first.gradeID)
            XCTAssertThrowsError(try state.freezeLocalGrade(gradeID: proposedGradeID, sourceRange: proposed.sourceRange)) {
                XCTAssertEqual($0 as? MaskBundleError, .reviewRequired)
            }
            let proposedInput = try state.previewLocalGrade(gradeID: proposedGradeID)
            XCTAssertEqual(try proposedInput.samples(at: frame.pts, sampleIndex: frame.sampleIndex).count, 1)

            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 4, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
            let approved = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            recipe.localLayers[0].maskRevisionDigest = approved.manifestDigest
            let result = try state.commitManualGrade(projectID: project.id, expectedRevision: 4, clipID: clip.id,
                baseGradeID: proposedGradeID, recipe: recipe)
            let saved = try XCTUnwrap(result.gradeID)
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.recipe(gradeID: saved), recipe)
            let frozen = try reopened.freezeLocalGrade(gradeID: saved, sourceRange: approved.sourceRange)
            XCTAssertTrue(frozen.dependencyDigests.contains(approved.manifestDigest))
            XCTAssertFalse(frozen.dependencyDigests.contains(proposed.manifestDigest))
            let inputs = try frozen.samples(at: frame.pts, sampleIndex: frame.sampleIndex)
            XCTAssertEqual(inputs.first?.operations.exposureEV, 1)
            XCTAssertEqual(inputs.first?.opacity, 0.75)
            XCTAssertEqual(inputs.first?.coverage, approved.plane.littleEndianBytes)
            XCTAssertThrowsError(try frozen.samples(at: frame.pts, sampleIndex: frame.sampleIndex + 1))
            XCTAssertThrowsError(try reopened.freezeLocalGrade(gradeID: proposedGradeID, sourceRange: proposed.sourceRange))

            let fullRange = try XCTUnwrap(reopened.asset(id: frame.sourceAssetID).sourceRange)
            let full = try reopened.freezeLocalGrade(gradeID: saved, sourceRange: fullRange)
            XCTAssertTrue(try full.samples(at: fullRange.start, sampleIndex: 0).isEmpty)
            var uncovered = recipe
            uncovered.localLayers[0].sourceRange = fullRange
            let change = try reopened.commitManualGrade(projectID: project.id, expectedRevision: 5, clipID: clip.id,
                baseGradeID: saved, recipe: uncovered)
            XCTAssertThrowsError(try reopened.freezeLocalGrade(gradeID: XCTUnwrap(change.gradeID), sourceRange: fullRange)) {
                XCTAssertEqual($0 as? MaskBundleError, .invalidReview)
            }
            XCTAssertEqual(try frozen.samples(at: frame.pts, sampleIndex: frame.sampleIndex).first?.coverage,
                           approved.plane.littleEndianBytes)

            let second = try reopened.addVideoOccurrence(projectID: project.id, expectedRevision: 6, from: clip.id)
            let secondClip = try XCTUnwrap(second.clipID)
            let secondGrade = try XCTUnwrap(second.gradeID)
            var wrongOccurrence = try reopened.recipe(gradeID: secondGrade)
            wrongOccurrence.localLayers = recipe.localLayers
            XCTAssertThrowsError(try reopened.commitManualGrade(projectID: project.id, expectedRevision: 7,
                clipID: secondClip, baseGradeID: secondGrade, recipe: wrongOccurrence)) {
                XCTAssertEqual($0 as? MaskBundleError, .sourceMismatch)
            }
        }
    }

    func testApprovalCreatesANonsemanticRevisionForTheExactSavedAnchor() throws {
        try withVideo { root, state, project, frame, _ in
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                         label: "Top left", edits: [topLeftBox],
                                         viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let prior = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let clipBefore = try state.clip(id: frame.clipID)
            let commandID = ProjectCoordinator.newID()
            let receipt = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: prior.id, priorManifestDigest: prior.manifestDigest, sourceRange: prior.sourceRange,
                commandID: commandID)
            XCTAssertEqual(receipt.beforeRevision, 3)
            XCTAssertEqual(receipt.afterRevision, 3)
            XCTAssertEqual(try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: prior.id, priorManifestDigest: prior.manifestDigest, sourceRange: prior.sourceRange,
                commandID: commandID), receipt)
            XCTAssertEqual(try state.clip(id: frame.clipID).workingGradeID, clipBefore.workingGradeID)
            XCTAssertTrue(try state.feedback(projectID: project.id).isEmpty)
            XCTAssertTrue(try state.approvedExamples(projectID: project.id).isEmpty)

            let reopened = try ProjectCoordinator(root: root)
            let approved = try XCTUnwrap(reopened.manualMasks(projectID: project.id, frame: frame).only)
            XCTAssertEqual(approved.id, prior.id)
            XCTAssertEqual(approved.reviewState, .approved)
            XCTAssertEqual(approved.plane, prior.plane)
            XCTAssertNotEqual(approved.manifestDigest, prior.manifestDigest)
            let original = try MaskBundle.decode(reopened.artifact(digest: prior.manifestDigest))
            let review = try MaskBundle.decode(reopened.artifact(digest: approved.manifestDigest))
            XCTAssertEqual(original.reviewState, .proposed)
            XCTAssertTrue(receipt.affectedIDs.contains(review.revisionID))
            XCTAssertEqual(review.samples.map(\.sampleIndex), [1])
            let eventID = try XCTUnwrap(review.samples.first?.provenance.reviewEventID)
            XCTAssertNotEqual(eventID, review.revisionID)
            XCTAssertTrue(receipt.affectedIDs.contains(eventID))
            XCTAssertEqual(review.dependencyDigests, original.dependencyDigests)
            try reopened.verifyIntegrity()
        }
    }

    func testPortableApprovalAuthenticatesOnlyTheExactBoundMaskAndNeedsItsNativeEvent() throws {
        try withVideo { root, state, project, frame, _ in
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                         label: "Top left", edits: [topLeftBox],
                                         viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let proposed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let receipt = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
            let approved = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let manifest = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))
            let eventID = try XCTUnwrap(manifest.samples.first?.provenance.reviewEventID)
            let portable = root.appending(path: "Review.themegrade")
            _ = try state.exportProjectBundle(projectID: project.id, to: portable)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            _ = try imported.importBundle(from: portable)
            XCTAssertEqual(try imported.authenticateMaskForFinalExport(projectID: project.id, clipID: frame.clipID,
                mappingID: frame.mappingID, regionID: approved.id, manifestDigest: approved.manifestDigest,
                sourceBinding: manifest.binding, sourceRange: approved.sourceRange), manifest)
            XCTAssertThrowsError(try imported.authenticateMaskForFinalExport(projectID: project.id, clipID: frame.clipID,
                mappingID: frame.mappingID, regionID: approved.id, manifestDigest: proposed.manifestDigest,
                sourceBinding: manifest.binding, sourceRange: approved.sourceRange)) { error in
                    XCTAssertEqual(error as? MaskBundleError, .reviewRequired)
                }
            let wrongSource = MaskSourceBinding(sourceAssetID: ProjectCoordinator.newID(), sourceMediaDigest: frame.sourceMediaDigest,
                frameIndexDigest: frame.frameIndexDigest, orientationTransformDigest: manifest.binding.orientationTransformDigest)
            XCTAssertThrowsError(try imported.authenticateMaskForFinalExport(projectID: project.id, clipID: frame.clipID,
                mappingID: frame.mappingID, regionID: approved.id, manifestDigest: approved.manifestDigest,
                sourceBinding: wrongSource, sourceRange: approved.sourceRange)) { error in
                    XCTAssertEqual(error as? MaskBundleError, .sourceMismatch)
                }
            let extraFrame = try RationalRange(start: RationalTime(ticks: 3, timescale: 1000), end: approved.sourceRange.end)
            XCTAssertThrowsError(try imported.authenticateMaskForFinalExport(projectID: project.id, clipID: frame.clipID,
                mappingID: frame.mappingID, regionID: approved.id, manifestDigest: approved.manifestDigest,
                sourceBinding: manifest.binding, sourceRange: extraFrame))

            let entitiesURL = portable.appending(path: "entities.json")
            var entities = try jsonObject(at: entitiesURL)
            var tables = try XCTUnwrap(entities["tables"] as? [String: Any])
            let events = try XCTUnwrap(tables["project_events"] as? [[String: Any]])
            let id = eventID.uuidString.lowercased()
            let event = try XCTUnwrap(events.first { $0["id"] as? String == id })
            XCTAssertEqual(event["event_type"] as? String, "MaskRevisionReviewed")
            let digest = try XCTUnwrap(event["payload_sha256"] as? String)
            let payload = try jsonObject(at: portable.appending(path: "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)"))
            XCTAssertEqual(payload["actor"] as? String, "user")
            XCTAssertEqual(payload["explicit"] as? Bool, true)
            XCTAssertEqual(payload["created_at"] as? String, receipt.committedAt)
            XCTAssertEqual(payload["prior_manifest_sha256"] as? String, proposed.manifestDigest)
            XCTAssertEqual(payload["approved_manifest_sha256"] as? String, approved.manifestDigest)
            let span = try XCTUnwrap(payload["source_range"])
            XCTAssertEqual(try CanonicalJSON.decode(RationalRange.self, from: JSONSerialization.data(withJSONObject: span)),
                           approved.sourceRange)

            tables["project_events"] = events.filter { $0["id"] as? String != id }
            entities["tables"] = tables
            let modified = try CanonicalJSON.canonicalize(JSONSerialization.data(withJSONObject: entities))
            try modified.write(to: entitiesURL)
            let checksumsURL = portable.appending(path: "checksums.json")
            var checksums = try jsonObject(at: checksumsURL)
            var files = try XCTUnwrap(checksums["files"] as? [String: String])
            files["entities.json"] = ContentDigest.sha256(modified)
            checksums["files"] = files
            try CanonicalJSON.canonicalize(JSONSerialization.data(withJSONObject: checksums)).write(to: checksumsURL)
            let incomplete = try ProjectCoordinator(root: root.appending(path: "Incomplete"))
            XCTAssertThrowsError(try incomplete.importBundle(from: portable)) { error in
                XCTAssertEqual(error as? MaskBundleError, .reviewRequired)
            }
        }
    }

    func testReviewRejectsStaleAndMismatchedInputsAndRollsBackOnCommitFailure() throws {
        try withVideo { root, state, project, frame, original in
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                         label: "Top left", edits: [topLeftBox],
                                         viewport: MaskViewRect(x: 0, y: 0, width: 100, height: 100))
            let proposed = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            XCTAssertThrowsError(try state.reviewMaskRevision(projectID: project.id, expectedRevision: 2, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)) { error in
                    XCTAssertEqual(error as? PersistenceError, .stale(expected: 2, actual: 3))
                }
            XCTAssertThrowsError(try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: proposed.id, priorManifestDigest: ContentDigest.sha256(Data("another revision".utf8)),
                sourceRange: proposed.sourceRange))
            let clip = try state.clip(id: frame.clipID)
            let wrongFrame = frameAt(frame, clip: clip, index: 0, pts: frame.pts)
            XCTAssertThrowsError(try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: wrongFrame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange))
            let trimmed = try RationalRange(start: frame.pts, end: RationalTime(ticks: 62, timescale: 1000))
            XCTAssertThrowsError(try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: trimmed))
            let source = root.appending(path: "Fixture.mov")
            try Data("A different video".utf8).write(to: source)
            XCTAssertThrowsError(try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange,
                previewSourceURL: source))
            try original.write(to: source)

            let duplicate = try state.addVideoOccurrence(projectID: project.id, expectedRevision: 3, from: frame.clipID)
            let secondClip = try state.clip(id: XCTUnwrap(duplicate.clipID))
            let otherFrame = frameAt(frame, clip: secondClip, index: frame.sampleIndex, pts: frame.pts)
            XCTAssertThrowsError(try state.reviewMaskRevision(projectID: project.id, expectedRevision: 4, frame: otherFrame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange))

            enum Interruption: Error { case beforeCommit }
            let interrupted = try ProjectCoordinator(root: root) { checkpoint in
                if checkpoint == .beforeCommandCommit { throw Interruption.beforeCommit }
            }
            let commandID = ProjectCoordinator.newID()
            XCTAssertThrowsError(try interrupted.reviewMaskRevision(projectID: project.id, expectedRevision: 4, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange,
                commandID: commandID)) { error in
                    XCTAssertEqual(error as? Interruption, .beforeCommit)
                }
            XCTAssertEqual(try state.manualMasks(projectID: project.id, frame: frame).only?.manifestDigest, proposed.manifestDigest)
            XCTAssertEqual(try state.project(id: project.id).revision, 4)
            try state.verifyIntegrity()

            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 4, frame: frame,
                regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange,
                commandID: commandID)
            XCTAssertEqual(try state.manualMasks(projectID: project.id, frame: frame).only?.reviewState, .approved)
        }
    }

    private func jsonObject(at url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testRotatedManualMaskReopensAtItsExactVariableRateSampleAndOccurrence() throws {
        try withVideo { root, state, project, frame, original in
            let viewport = MaskViewRect(x: 0, y: 0, width: 100, height: 100)
            let receipt = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                   label: "Top left", edits: [topLeftBox], viewport: viewport)
            XCTAssertEqual(receipt.afterRevision, 3)
            let duplicate = try state.addVideoOccurrence(projectID: project.id, expectedRevision: 3, from: frame.clipID)
            let secondClip = try state.clip(id: XCTUnwrap(duplicate.clipID))
            let reopened = try ProjectCoordinator(root: root)
            let mask = try XCTUnwrap(reopened.manualMasks(projectID: project.id, frame: frame).only)
            XCTAssertEqual(mask.label, "Top left")
            XCTAssertEqual(mask.sourceRange.start, try RationalTime(ticks: 23, timescale: 1000))
            XCTAssertEqual(mask.sourceRange.end, try RationalTime(ticks: 63, timescale: 1000))
            XCTAssertEqual(mask.previewMapping.displayBounds, MaskViewRect(x: 37.5, y: 0, width: 25, height: 100))
            XCTAssertEqual(mask.previewMapping.sourcePoint(at: MaskPoint(x: 50, y: 25)), MaskPoint(x: 0.5, y: 0.25))
            XCTAssertNil(mask.previewMapping.sourcePoint(at: MaskPoint(x: 37, y: 25)))
            XCTAssertEqual(mask.plane.littleEndianBytes, Data([255, 255, 0, 0, 0, 0, 0, 0]))

            let otherFrame = frameAt(frame, clip: secondClip, index: 1, pts: frame.pts)
            XCTAssertTrue(try reopened.manualMasks(projectID: project.id, frame: otherFrame).isEmpty)
            let firstClip = try state.clip(id: frame.clipID)
            let firstFrame = frameAt(frame, clip: firstClip, index: 0, pts: try RationalTime(ticks: 3, timescale: 1000))
            XCTAssertTrue(try reopened.manualMasks(projectID: project.id, frame: firstFrame).isEmpty)
            XCTAssertThrowsError(try reopened.manualMasks(
                projectID: project.id, frame: frameAt(frame, clip: firstClip, index: 0, pts: frame.pts)))
            XCTAssertEqual(try Data(contentsOf: root.appending(path: "Fixture.mov")), original)
            try reopened.verifyIntegrity()
        }
    }

    func testPortableProjectRetainsTheExactMaskAndItsAssets() throws {
        try withVideo { root, state, project, frame, _ in
            let viewport = MaskViewRect(x: 0, y: 0, width: 100, height: 100)
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                         label: "Top left", edits: [topLeftBox], viewport: viewport)
            let saved = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let bundleURL = root.appending(path: "Masked.themegrade")
            _ = try state.exportProjectBundle(projectID: project.id, to: bundleURL)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            _ = try imported.importBundle(from: bundleURL)
            let reloaded = try XCTUnwrap(imported.manualMasks(projectID: project.id, frame: frame).only)
            XCTAssertEqual(reloaded.id, saved.id)
            XCTAssertEqual(reloaded.manifestDigest, saved.manifestDigest)
            XCTAssertEqual(reloaded.previewMapping, saved.previewMapping)
            XCTAssertEqual(reloaded.plane, saved.plane)
            try imported.verifyIntegrity()
        }
    }

    func testSaveRejectsStaleRevisionMappingAndChangedSourceAndRetriesExactly() throws {
        try withVideo { root, state, project, frame, _ in
            let viewport = MaskViewRect(x: 0, y: 0, width: 100, height: 100)
            let commandID = ProjectCoordinator.newID()
            let receipt = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                   label: "Top left", edits: [topLeftBox], viewport: viewport, commandID: commandID)
            XCTAssertEqual(try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                    label: "Top left", edits: [topLeftBox], viewport: viewport, commandID: commandID),
                           receipt)
            XCTAssertThrowsError(try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                          label: "Stale", edits: [topLeftBox], viewport: viewport))
            let duplicate = try state.addVideoOccurrence(projectID: project.id, expectedRevision: 3, from: frame.clipID)
            let secondClip = try state.clip(id: XCTUnwrap(duplicate.clipID))
            let wrongMapping = ManualMaskFrame(clipID: frame.clipID, mappingID: secondClip.mappingID,
                sourceAssetID: frame.sourceAssetID, sourceMediaDigest: frame.sourceMediaDigest,
                frameIndexDigest: frame.frameIndexDigest, orientation: frame.orientation,
                orientedWidth: frame.orientedWidth, orientedHeight: frame.orientedHeight, sampleIndex: frame.sampleIndex, pts: frame.pts)
            XCTAssertThrowsError(try state.saveManualMask(projectID: project.id, expectedRevision: 4, frame: wrongMapping,
                                                          label: "Stale", edits: [topLeftBox], viewport: viewport))
            let source = root.appending(path: "Fixture.mov")
            try Data("Different video content".utf8).write(to: source)
            XCTAssertThrowsError(try state.saveManualMask(projectID: project.id, expectedRevision: 4, frame: frame,
                                                          label: "Stale", edits: [topLeftBox], viewport: viewport,
                                                          previewSourceURL: source))
            XCTAssertEqual(try state.project(id: project.id).revision, 4)
            XCTAssertEqual(try state.manualMasks(projectID: project.id, frame: frame).map(\.label), ["Top left"])
        }
    }

    private var topLeftBox: ManualMaskEdit {
        ManualMaskEdit(operation: .add,
                       shape: .box(from: MaskPoint(x: 0, y: 0), to: MaskPoint(x: 1, y: 0.25)))
    }

    private func frameAt(_ frame: ManualMaskFrame, clip: ClipRecord, index: Int, pts: RationalTime) -> ManualMaskFrame {
        ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: frame.sourceAssetID,
                        sourceMediaDigest: frame.sourceMediaDigest, frameIndexDigest: frame.frameIndexDigest,
                        orientation: frame.orientation, orientedWidth: frame.orientedWidth, orientedHeight: frame.orientedHeight,
                        sampleIndex: index, pts: pts)
    }

    private func withVideo(_ run: (URL, ProjectCoordinator, ProjectRecord, ManualMaskFrame, Data) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ThemeGradeMaskTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let state = try ProjectCoordinator(root: root)
        let theme = try state.createTheme(name: "Video")
        let project = try state.createProject(name: "VFR", themeID: theme.id)
        let url = root.appending(path: "Fixture.mov")
        let original = Data("Stable VFR coordinator fixture source".utf8)
        try original.write(to: url)
        let start = try RationalTime(ticks: 3, timescale: 1000)
        let second = try RationalTime(ticks: 23, timescale: 1000)
        let end = try RationalTime(ticks: 63, timescale: 1000)
        let index = Data("""
            {"schema_version":"1.0.0","samples":[
                {"sample_index":0,"pts":{"ticks":"3","timescale":1000},"duration":{"ticks":"1","timescale":50},
                 "decode_sample_reference":1,"is_sync_sample":true},
                {"sample_index":1,"pts":{"ticks":"23","timescale":1000},"duration":{"ticks":"1","timescale":25},
                 "decode_sample_reference":0,"is_sync_sample":false}
            ]}
            """.utf8)
        let input = VideoAssetInput(url: url, width: 1, height: 4, sourceStart: start, sourceEnd: end,
                                    frameIndex: index, codec: "h264", bitDepth: 8, orientation: 6)
        let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: 1, asset: input, recipe: identity)
        let clip = try state.clip(id: input.clipID)
        let asset = try state.asset(id: input.id)
        let frame = try ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: asset.id,
                                       sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest),
                                       orientation: 6, orientedWidth: 1, orientedHeight: 4, sampleIndex: 1, pts: second)
        try run(root, state, project, frame, original)
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
