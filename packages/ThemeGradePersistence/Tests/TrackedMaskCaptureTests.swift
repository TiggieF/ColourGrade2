import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePlanning
import ThemeGradeWorkflows
import XCTest
@testable import ThemeGradePersistence

final class TrackedMaskCaptureTests: XCTestCase {
    func testNativeWorkerReturnsVerifiedMaskAndNoLiveStagingPath() throws {
        guard let path = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_TRACKING_RESOURCES"] else {
            throw XCTSkip("Set THEMEGRADE_TEST_TRACKING_RESOURCES to the pinned OpenCV worker resources")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try ProjectCoordinator(root: root)
        let staging = root.appendingPathComponent("staging")
        let worker = WorkerClient(root: staging, resources: URL(filePath: path))
        let width = 32
        let height = 24
        let size = try MaskRasterSize(width: width, height: height)
        let sourceDigest = String(repeating: "a", count: 64)
        let binding = MaskSourceBinding(sourceAssetID: UUIDv7.make(), sourceMediaDigest: sourceDigest,
                                       frameIndexDigest: String(repeating: "b", count: 64),
                                       orientationTransformDigest: String(repeating: "c", count: 64))
        let scope = WorkerScope(projectID: UUIDv7.make(), revision: 1, sourceAssetID: binding.sourceAssetID,
            sourceDigest: sourceDigest, clipInstanceID: UUIDv7.make(), mappingID: UUIDv7.make(), gradeID: UUIDv7.make(),
            themeID: UUIDv7.make(), themeVersionID: UUIDv7.make(),
            sourceRange: try RationalRange(start: RationalTime(ticks: 0, timescale: 1),
                                           end: RationalTime(ticks: 2, timescale: 24)))
        var pixels: [Float] = []
        var coverage: [UInt16] = []
        for y in 0..<height {
            for x in 0..<width {
                let included = (8..<21).contains(x) && (5..<17).contains(y)
                let value: Float = included ? 0.25 + Float((x + y) % 5) / 10 : 0.05
                pixels.append(contentsOf: [value, value, value, 1])
                coverage.append(included ? .max : 0)
            }
        }
        let plane = try MaskPlane(size: size, samples: coverage)
        let anchor = WorkerInput(filename: "anchor.u16le", bytes: plane.littleEndianBytes,
                                 mediaType: "application/x-themegrade-mask-u16le", role: "mask")
        var inputs = [anchor]
        var frames: [MaskFrameIdentity] = []
        var rows: [JSONValue] = []
        let duration = try CanonicalJSON.value(RationalTime(ticks: 1, timescale: 24))
        for index in 0..<2 {
            let pts = try RationalTime(ticks: Int64(index), timescale: 24)
            let time = try CanonicalJSON.value(pts)
            frames.append(MaskFrameIdentity(sampleIndex: index, pts: pts))
            let input = WorkerInput(filename: "preview\(index).rgba", bytes: pixels.withUnsafeBytes { Data($0) },
                                    mediaType: "application/x-themegrade-rgbaf32le", role: "preview")
            inputs.append(input)
            let image: JSONValue = .object([
                "artifact": input.reference, "width": .number(Double(width)), "height": .number(Double(height)),
                "profile_id": .string(ColorProfile.rec709.rawValue), "sample_encoding": .string("working_linear"),
                "source_time": time, "linear_provenance": .object(["source_sha256": .string(sourceDigest),
                    "conversion_version": .string("tg-color-1"), "source_time": time])
            ])
            rows.append(.object(["sample_index": .number(Double(index)), "pts": time, "duration": duration, "image": image]))
        }
        let trackID = UUIDv7.make()
        let revisionID = UUIDv7.make()
        let expectation = MaskTrackingExpectation(binding: binding, trackID: trackID, revisionID: revisionID,
                                                   size: size, featherRadiusPx: 0, frames: frames)
        let payload: JSONValue = .object([
            "frame_index_digest": .string(binding.frameIndexDigest),
            "orientation_transform_digest": .string(binding.orientationTransformDigest),
            "mask_track_id": .uuid(trackID), "revision_id": .uuid(revisionID), "source_width": .number(Double(width)),
            "source_height": .number(Double(height)), "width": .number(Double(width)), "height": .number(Double(height)),
            "feather_radius_px": .number(0), "tracker": .object(["adapter_id": .string("farneback_v1")]),
            "frames": .array(rows), "anchors": .array([.object(["sample_index": .number(0), "mask": anchor.reference,
                "review_event_id": .null])]), "invisible_spans": .array([])
        ])
        func capture(_ expectation: MaskTrackingExpectation,
                     receive: (String, Data) throws -> Void) throws -> CapturedTrackedMask {
            try coordinator.validateTrackingRequest(scope: scope, payload: payload, expectation: expectation)
            return try worker.runMaskTracking(scope: scope, payload: payload, inputs: inputs) { response, attempt in
                try coordinator.verifyTrackedMaskResult(response, at: attempt, expectation: expectation,
                                                       range: XCTUnwrap(scope.sourceRange), receivePlane: receive)
            }
        }
        var verifiedPlanes: [String: Data] = [:]
        let output = try capture(expectation) { digest, bytes in verifiedPlanes[digest] = bytes }
        XCTAssertEqual(output.bundle.samples.map(\.frame), frames)
        XCTAssertEqual(verifiedPlanes[plane.sha256], plane.littleEndianBytes)
        XCTAssertEqual(Set(verifiedPlanes.keys), Set(output.bundle.dependencyDigests))
        XCTAssertEqual(ContentDigest.sha256(output.manifest), try output.bundle.digest())
        XCTAssertThrowsError(try output.bundle.validateCoverage(frames, boundTo: binding, forFinalExport: true))
        let attempt = staging.appendingPathComponent(scope.jobID.uuidString.lowercased())
            .appendingPathComponent(scope.attemptID.uuidString.lowercased())
        XCTAssertFalse(FileManager.default.fileExists(atPath: attempt.path))

        let differentRevision = MaskTrackingExpectation(binding: binding, trackID: trackID, revisionID: UUIDv7.make(),
                                                         size: size, featherRadiusPx: 0, frames: frames)
        XCTAssertThrowsError(try capture(differentRevision) { _, _ in
                XCTFail("A mismatched revision reached the native plane consumer.")
            })
        let differentProfile = MaskTrackingExpectation(binding: binding, trackID: trackID, revisionID: revisionID,
            size: size, featherRadiusPx: 0, frames: frames, inputProfile: .sRGB)
        XCTAssertThrowsError(try capture(differentProfile) { _, _ in
                XCTFail("A mismatched native input profile reached the plane consumer.")
            })
        XCTAssertFalse(FileManager.default.fileExists(atPath: attempt.path))
    }
}

extension TrackedMaskCaptureTests {
    func testTrackingPublishesOneImmutableProposalThatReopensWithItsPlanes() throws {
        try withTrackingProject { root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let original = try state.clip(id: clipID)
            let revisionID = UUIDv7.make()
            let saved = try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: revisionID,
                sourceRange: range, workingLinearProxies: proxies)
            XCTAssertEqual(saved.revisionID, revisionID)
            XCTAssertEqual(saved.priorManifestDigest, priorDigest)
            XCTAssertEqual(try state.jobState(saved.job), .succeeded)
            XCTAssertEqual(try state.project(id: projectID).revision, 3)
            XCTAssertEqual(try state.clip(id: clipID), original)

            let reopened = try ProjectCoordinator(root: root)
            let record = try XCTUnwrap(reopened.trackedMaskChunk(projectID: projectID, clipID: clipID,
                                                                regionID: regionID, revisionID: revisionID))
            XCTAssertEqual(record, saved)
            let bundle = try MaskBundle.decode(reopened.artifact(digest: record.manifestDigest))
            XCTAssertEqual(bundle.samples.map(\.sampleIndex), [0, 1])
            XCTAssertEqual(bundle.samples.map(\.pts), [range.start, try RationalTime(ticks: 23, timescale: 1000)])
            XCTAssertEqual(bundle.reviewState, .proposed)
            for sample in bundle.samples {
                let planes = try bundle.loadPlanes(for: sample.frame, forFinalExport: false, read: reopened.artifact)
                XCTAssertEqual(planes.coverage.littleEndianBytes.count, 32 * 24 * 2)
            }
            XCTAssertEqual(try MaskBundle.decode(reopened.artifact(digest: priorDigest)).samples.count, 1)
            try reopened.verifyIntegrity()

            let portable = root.appending(path: "tracked.themegrade")
            _ = try reopened.exportProjectBundle(projectID: projectID, to: portable)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            _ = try imported.importBundle(from: portable)
            XCTAssertEqual(try imported.trackedMaskChunk(projectID: projectID, clipID: clipID, regionID: regionID,
                                                         revisionID: revisionID), saved)
            try imported.verifyIntegrity()

            _ = try reopened.removeProject(projectID: projectID, expectedRevision: 3)
            XCTAssertThrowsError(try reopened.trackedMaskChunk(projectID: projectID, clipID: clipID,
                                                                regionID: regionID, revisionID: revisionID))
            let asset = try reopened.asset(id: original.sourceAssetID)
            let frame = try ManualMaskFrame(clipID: clipID, mappingID: original.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: 0, pts: range.start)
            XCTAssertThrowsError(try reopened.manualMasks(projectID: projectID, frame: frame))
            XCTAssertThrowsError(try reopened.trackedMasks(projectID: projectID, frame: frame))
            XCTAssertEqual(try reopened.jobState(saved.job), .succeeded)
            try reopened.verifyIntegrity()
        }
    }

    func testTrackedReviewListsExactVisibleProposalAndPreservesSavedGradeOnApproval() throws {
        try withTrackingProject { root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let original = try state.clip(id: clipID)
            let asset = try state.asset(id: original.sourceAssetID)
            let frame = try ManualMaskFrame(clipID: clipID, mappingID: original.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: 0, pts: range.start)
            let tracked = try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: UUIDv7.make(),
                sourceRange: range, workingLinearProxies: proxies)
            let proposal = try XCTUnwrap(state.trackedMasks(projectID: projectID, frame: frame).first)
            XCTAssertEqual(proposal.sourceRange, range)
            XCTAssertEqual(proposal.manifestDigest, tracked.manifestDigest)
            XCTAssertEqual(proposal.bundle.reviewState, .proposed)
            XCTAssertEqual(proposal.sample(at: frame)?.sampleIndex, 0)
            let plane = try XCTUnwrap(proposal.coverage(at: frame, read: state.artifact))
            XCTAssertTrue(plane.littleEndianBytes.contains { $0 != 0 })
            let wrongFrame = ManualMaskFrame(clipID: clipID, mappingID: original.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: frame.frameIndexDigest, orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: 1, pts: range.start)
            XCTAssertNil(proposal.sample(at: wrongFrame))
            XCTAssertThrowsError(try state.authenticateMaskForFinalExport(projectID: projectID, clipID: clipID,
                mappingID: original.mappingID, regionID: regionID, manifestDigest: proposal.manifestDigest,
                sourceBinding: proposal.bundle.binding, sourceRange: range))

            _ = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 3, frame: frame,
                regionID: regionID, priorManifestDigest: proposal.manifestDigest, sourceRange: range)
            let reopened = try ProjectCoordinator(root: root)
            let revisions = try reopened.trackedMasks(projectID: projectID, frame: frame)
            XCTAssertEqual(revisions.count, 2)
            let approved = try XCTUnwrap(revisions.first { $0.bundle.reviewState == .approved })
            XCTAssertNotEqual(approved.manifestDigest, proposal.manifestDigest)
            XCTAssertEqual(approved.bundle.samples.map(\.maskBlobSHA256), proposal.bundle.samples.map(\.maskBlobSHA256))
            XCTAssertEqual(try reopened.authenticateMaskForFinalExport(projectID: projectID, clipID: clipID,
                mappingID: original.mappingID, regionID: regionID, manifestDigest: approved.manifestDigest,
                sourceBinding: approved.bundle.binding, sourceRange: range), approved.bundle)
            XCTAssertEqual(try reopened.clip(id: clipID), original)
            XCTAssertEqual(try reopened.project(id: projectID).revision, 3)
            try reopened.verifyIntegrity()
        }
    }

    func testWorkerUpgradeStartsANewTrackingSequenceAndCanResumeIt() async throws {
        let (root, state, worker, projectID, clipID, regionID, prior, range, proxies) = try trackingProject(frameCount: 5)
        let files = FileManager.default
        defer { try? files.removeItem(at: root) }
        func interruptAfterFirstChunk(worker: WorkerClient) async throws -> SavedTrackedMask {
            let revisionID = UUIDv7.make()
            do {
                _ = try await AnalysisWorkflow(state: state, worker: worker).trackMaskRange(projectID: projectID, expectedRevision: 3,
                    clipID: clipID, regionID: regionID, approvedAnchorDigest: prior, revisionID: revisionID,
                    sourceRange: range, chunkFrameLimit: 3) { frames, _, _ in
                        if frames.lowerBound != 0 { throw CancellationError() }
                        return Array(proxies[frames])
                    }
                XCTFail("Expected cancellation after the first tracking chunk")
            } catch is CancellationError {
                // The first chunk has already been published.
            }
            return try XCTUnwrap(state.trackedMaskChunk(projectID: projectID, clipID: clipID, regionID: regionID,
                                                          revisionID: revisionID))
        }
        let original = try await interruptAfterFirstChunk(worker: worker)

        let resources = root.appending(path: "UpdatedWorker")
        let modules = resources.appending(path: "Analysis")
        try files.createDirectory(at: modules, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: resources.appending(path: "Python"),
            withDestinationURL: worker.python.deletingLastPathComponent().deletingLastPathComponent())
        try files.createSymbolicLink(at: resources.appending(path: "AnalysisDependencies"),
            withDestinationURL: worker.dependenciesDirectory)
        let updatedModule = modules.appending(path: "themegrade_worker")
        try files.copyItem(at: worker.moduleDirectory.appending(path: "themegrade_worker"), to: updatedModule)
        let initializer = updatedModule.appending(path: "__init__.py")
        let updated = try Data(contentsOf: initializer) + Data("\n# Simulated worker upgrade\n".utf8)
        try updated.write(to: initializer)
        let updatedWorker = WorkerClient(root: root.appending(path: "UpdatedStaging"), resources: resources)

        let upgraded = try await interruptAfterFirstChunk(worker: updatedWorker)
        let originalBundle = try MaskBundle.decode(state.artifact(digest: original.manifestDigest))
        let upgradedBundle = try MaskBundle.decode(state.artifact(digest: upgraded.manifestDigest))
        XCTAssertEqual(original.sourceRange, upgraded.sourceRange)
        XCTAssertNotEqual(original.revisionID, upgraded.revisionID)
        XCTAssertNotEqual(originalBundle.workerBuildDigest, upgradedBundle.workerBuildDigest)
        let finished = try await AnalysisWorkflow(state: state, worker: updatedWorker).trackMaskRange(projectID: projectID, expectedRevision: 3,
            clipID: clipID, regionID: regionID, approvedAnchorDigest: prior, revisionID: UUIDv7.make(),
            sourceRange: range, chunkFrameLimit: 3) { frames, _, _ in Array(proxies[frames]) }
        XCTAssertEqual(finished.count, 2)
        XCTAssertEqual(finished.first, upgraded)
        let reused = try await AnalysisWorkflow(state: state, worker: updatedWorker).trackMaskRange(projectID: projectID, expectedRevision: 3,
            clipID: clipID, regionID: regionID, approvedAnchorDigest: prior, revisionID: UUIDv7.make(),
            sourceRange: range, chunkFrameLimit: 3) { frames, _, _ in Array(proxies[frames]) }
        XCTAssertEqual(finished.map(\.manifestDigest), reused.map(\.manifestDigest))
        let clip = try state.clip(id: clipID)
        let asset = try state.asset(id: clip.sourceAssetID)
        let frame = try ManualMaskFrame(clipID: clipID, mappingID: clip.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
            orientedWidth: asset.width, orientedHeight: asset.height, sampleIndex: 0, pts: range.start)
        XCTAssertTrue(try state.trackedMasks(projectID: projectID, frame: frame).contains { $0.id == original.revisionID })
        try state.verifyIntegrity()
    }

    func testApprovedTrackingChunksAssembleOneExactExportMaskAcrossReopenAndBundleImport() async throws {
        let fixture = try trackingProject(frameCount: 5)
        let (root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies) = fixture
        defer { try? FileManager.default.removeItem(at: root) }
        let clip = try state.clip(id: clipID)
        let asset = try state.asset(id: clip.sourceAssetID)
        let source = try state.sourceURL(assetID: asset.id)
        let originalBytes = try Data(contentsOf: source)
        let chunks = try await AnalysisWorkflow(state: state, worker: worker).trackMaskRange(projectID: projectID, expectedRevision: 3,
            clipID: clipID, regionID: regionID, approvedAnchorDigest: priorDigest, revisionID: UUIDv7.make(),
            sourceRange: range, chunkFrameLimit: 3) { frames, _, _ in Array(proxies[frames]) }
        XCTAssertEqual(chunks.count, 2)
        let startFrame = try ManualMaskFrame(clipID: clipID, mappingID: clip.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
            orientedWidth: 32, orientedHeight: 24, sampleIndex: 0, pts: range.start)
        var approvedChunks: [TrackedMaskReviewRevision] = []
        for chunk in chunks {
            let proposal = try MaskBundle.decode(state.artifact(digest: chunk.manifestDigest))
            let first = try XCTUnwrap(proposal.samples.first)
            let frame = ManualMaskFrame(clipID: clipID, mappingID: clip.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: startFrame.frameIndexDigest, orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: first.sampleIndex, pts: first.pts)
            let receipt = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 3, frame: frame,
                regionID: regionID, priorManifestDigest: chunk.manifestDigest, sourceRange: chunk.sourceRange)
            approvedChunks.append(try XCTUnwrap(state.trackedMasks(projectID: projectID, frame: frame)
                .first { $0.id == receipt.maskRevisionID }))
        }
        XCTAssertEqual(approvedChunks.map(\.frameRange), [0..<3, 2..<5])
        let command = UUIDv7.make()
        let receipt = try state.assembleApprovedMaskChunks(projectID: projectID, expectedRevision: 3, frame: startFrame,
            regionID: regionID, manifestDigests: approvedChunks.reversed().map(\.manifestDigest), commandID: command)
        XCTAssertEqual(try state.assembleApprovedMaskChunks(projectID: projectID, expectedRevision: 3, frame: startFrame,
            regionID: regionID, manifestDigests: approvedChunks.map(\.manifestDigest), commandID: command), receipt)
        let assembled = try XCTUnwrap(state.trackedMasks(projectID: projectID, frame: startFrame)
            .first { $0.id == receipt.maskRevisionID })
        XCTAssertTrue(assembled.isAssembly)
        XCTAssertEqual(assembled.bundle.reviewState, .approved)
        XCTAssertEqual(assembled.sourceRange, range)
        XCTAssertEqual(assembled.frameRange, 0..<5)
        XCTAssertEqual(assembled.bundle.samples.map(\.maskBlobSHA256),
            approvedChunks[0].bundle.samples.map(\.maskBlobSHA256) + approvedChunks[1].bundle.samples.dropFirst().map(\.maskBlobSHA256))
        XCTAssertEqual(assembled.bundle.samples.map(\.confidenceBlobSHA256),
            approvedChunks[0].bundle.samples.map(\.confidenceBlobSHA256) + approvedChunks[1].bundle.samples.dropFirst().map(\.confidenceBlobSHA256))
        XCTAssertEqual(try state.clip(id: clipID), clip)
        XCTAssertEqual(try state.project(id: projectID).revision, 3)
        XCTAssertEqual(try Data(contentsOf: source), originalBytes)

        let priorRecipe = try state.recipe(gradeID: clip.workingGradeID)
        var recipe = priorRecipe
        var brighter = OpsV1.identity
        brighter.exposureEV = 1
        recipe.localLayers = [LocalLayerV1(id: UUIDv7.make(), maskTrackID: assembled.bundle.maskTrackID,
            maskRevisionDigest: assembled.manifestDigest, sourceRange: assembled.sourceRange, opacity: 0.75, ops: brighter)]
        let grade = try state.commitManualGrade(projectID: projectID, expectedRevision: 3, clipID: clipID,
            baseGradeID: clip.workingGradeID, recipe: recipe)
        let gradeID = try XCTUnwrap(grade.gradeID)

        let reopened = try ProjectCoordinator(root: root)
        let portable = root.appending(path: "assembled.themegrade")
        _ = try reopened.exportProjectBundle(projectID: projectID, to: portable)
        let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
        _ = try imported.importBundle(from: portable)
        for copy in [reopened, imported] {
            let mask = try copy.authenticateMaskForFinalExport(projectID: projectID, clipID: clipID,
                mappingID: clip.mappingID, regionID: regionID, manifestDigest: assembled.manifestDigest,
                sourceBinding: assembled.bundle.binding, sourceRange: range)
            XCTAssertEqual(mask, assembled.bundle)
            XCTAssertEqual(try copy.recipe(gradeID: clip.workingGradeID), priorRecipe)
            XCTAssertEqual(try copy.recipe(gradeID: gradeID), recipe)
            let frozen = try copy.freezeLocalGrade(gradeID: gradeID, sourceRange: range)
            XCTAssertTrue(frozen.dependencyDigests.contains(assembled.manifestDigest))
            for sample in mask.samples {
                let locals = try frozen.samples(at: sample.pts, sampleIndex: sample.sampleIndex)
                let local = try XCTUnwrap(locals.first)
                XCTAssertEqual(local.operations.exposureEV, 1)
                XCTAssertEqual(local.opacity, 0.75)
                XCTAssertEqual(local.coverage, try copy.artifact(digest: sample.maskBlobSHA256))
            }
            try copy.verifyIntegrity()
        }
    }

    func testAssemblyRejectsUnreviewedUnknownGappedConflictingAndCancelledSelections() async throws {
        var cancelBeforeCommit = false
        let fixture = try trackingProject(frameCount: 5, fault: { checkpoint in
            if cancelBeforeCommit && checkpoint == .beforeCommandCommit { withUnsafeCurrentTask { $0?.cancel() } }
        })
        let (root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies) = fixture
        defer { try? FileManager.default.removeItem(at: root) }
        let clip = try state.clip(id: clipID)
        let asset = try state.asset(id: clip.sourceAssetID)
        let indexDigest = try XCTUnwrap(asset.frameIndexDigest)
        var black = [Float](repeating: 0, count: 32 * 24 * 4)
        for index in stride(from: 3, to: black.count, by: 4) { black[index] = 1 }
        let framesWithOcclusion = proxies.dropLast() + [black.withUnsafeBytes { Data($0) }]
        let proposed = try await AnalysisWorkflow(state: state, worker: worker).trackMaskRange(projectID: projectID, expectedRevision: 3,
            clipID: clipID, regionID: regionID, approvedAnchorDigest: priorDigest, revisionID: UUIDv7.make(),
            sourceRange: range, chunkFrameLimit: 3) { frames, _, _ in Array(framesWithOcclusion[frames]) }
        XCTAssertEqual(proposed.count, 2)
        let left = try XCTUnwrap(proposed.first)
        let right = try XCTUnwrap(proposed.last)
        let rightBundle = try MaskBundle.decode(state.artifact(digest: right.manifestDigest))
        XCTAssertEqual(rightBundle.samples.last?.visibility, .unknown)

        func frame(_ index: Int, _ pts: RationalTime) -> ManualMaskFrame {
            ManualMaskFrame(clipID: clipID, mappingID: clip.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: indexDigest, orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: index, pts: pts)
        }
        let start = frame(0, range.start)
        let seam = frame(2, right.sourceRange.start)
        func approve(_ chunk: SavedTrackedMask, _ frame: ManualMaskFrame, _ selected: RationalRange,
                     invisible: Bool = false) throws -> String {
            let receipt = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 3, frame: frame,
                regionID: regionID, priorManifestDigest: chunk.manifestDigest, sourceRange: selected, markInvisible: invisible)
            let revisions = try state.trackedMasks(projectID: projectID, frame: frame)
            let revision = try XCTUnwrap(revisions.first { $0.id == receipt.maskRevisionID })
            return revision.manifestDigest
        }
        let approvedLeft = try approve(left, start, left.sourceRange)
        let trimmedLeft = try approve(left, start, RationalRange(start: range.start, end: RationalTime(ticks: 23, timescale: 1000)))
        let rightVisible = try RationalRange(start: right.sourceRange.start, end: RationalTime(ticks: 123, timescale: 1000))
        let approvedRight = try approve(right, seam, rightVisible)
        let invisibleRight = try approve(right, seam, right.sourceRange, invisible: true)
        let idsBefore = try Set(state.trackedMasks(projectID: projectID, frame: start).map(\.id))

        func assemble(_ digests: [String], commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
            try state.assembleApprovedMaskChunks(projectID: projectID, expectedRevision: 3, frame: start,
                regionID: regionID, manifestDigests: digests, commandID: commandID)
        }
        XCTAssertThrowsError(try assemble([approvedLeft, right.manifestDigest])) {
            XCTAssertEqual($0 as? MaskBundleError, .reviewRequired)
        }
        XCTAssertThrowsError(try assemble([trimmedLeft, approvedRight])) {
            XCTAssertTrue($0.localizedDescription.contains("share exactly one source frame"))
        }
        XCTAssertThrowsError(try assemble([approvedLeft, invisibleRight])) {
            XCTAssertTrue($0.localizedDescription.contains("disagree at shared frame 3"))
        }
        XCTAssertThrowsError(try assemble([approvedLeft, approvedLeft]))
        XCTAssertThrowsError(try state.assembleApprovedMaskChunks(projectID: projectID, expectedRevision: 3, frame: start,
            regionID: UUIDv7.make(), manifestDigests: [approvedLeft, approvedRight]))
        let wrongSource = root.appending(path: "Different.mov")
        try Data("Different source".utf8).write(to: wrongSource)
        XCTAssertThrowsError(try state.assembleApprovedMaskChunks(projectID: projectID, expectedRevision: 3, frame: start,
            regionID: regionID, manifestDigests: [approvedLeft, approvedRight], previewSourceURL: wrongSource))

        struct CommandAttempt: @unchecked Sendable {
            // The test awaits the isolated attempt before touching the coordinator or changing fault injection.
            let run: () throws -> CommandReceipt
        }
        let command = UUIDv7.make()
        let attempt = CommandAttempt { try assemble([approvedLeft, approvedRight], commandID: command) }
        cancelBeforeCommit = true
        let cancelled = await Task.detached { Result { try attempt.run() } }.value
        cancelBeforeCommit = false
        XCTAssertThrowsError(try cancelled.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try Set(state.trackedMasks(projectID: projectID, frame: start).map(\.id)), idsBefore)
        XCTAssertEqual(try state.clip(id: clipID), clip)
        XCTAssertEqual(try state.project(id: projectID).revision, 3)
        let retry = try assemble([approvedLeft, approvedRight], commandID: command)
        XCTAssertNotNil(retry.maskRevisionID)
        XCTAssertEqual(try state.trackedMasks(projectID: projectID, frame: start).count, idsBefore.count + 1)

        let invisibleLeft = try approve(left, start, left.sourceRange, invisible: true)
        let invisibleReceipt = try assemble([invisibleLeft, invisibleRight])
        let revisions = try state.trackedMasks(projectID: projectID, frame: start)
        let invisible = try XCTUnwrap(revisions.first { $0.id == invisibleReceipt.maskRevisionID })
        XCTAssertEqual(invisible.frameRange, 0..<5)
        XCTAssertEqual(invisible.bundle.samples.map(\.visibility), Array(repeating: .invisible, count: 5))
        let coverage = try XCTUnwrap(invisible.coverage(at: seam, read: state.artifact))
        XCTAssertTrue(coverage.littleEndianBytes.allSatisfy { $0 == 0 })
        try state.verifyIntegrity()
    }

    func testTrackingRetriesExactlyAndRejectsChangedOrDuplicateRequests() throws {
        try withTrackingProject { _, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let revisionID = UUIDv7.make()
            func track(_ id: UUID, _ bytes: [Data]) throws -> SavedTrackedMask {
                try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3, clipID: clipID,
                    regionID: regionID, priorManifestDigest: priorDigest, revisionID: id,
                    sourceRange: range, workingLinearProxies: bytes)
            }
            let saved = try track(revisionID, proxies)
            XCTAssertEqual(try track(revisionID, proxies), saved)
            var changed = proxies
            changed[1][0] ^= 1
            XCTAssertThrowsError(try track(revisionID, changed))
            XCTAssertThrowsError(try track(UUIDv7.make(), proxies))
        }
    }

    func testTrackingCanUseTheSameIntervalAfterTheSavedGradeChanges() throws {
        try withTrackingProject { _, state, worker, projectID, clipID, regionID, prior, range, proxies in
            func track(at revision: Int64) throws -> SavedTrackedMask {
                try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: revision, clipID: clipID,
                    regionID: regionID, priorManifestDigest: prior, revisionID: UUIDv7.make(),
                    sourceRange: range, workingLinearProxies: proxies)
            }
            let original = try track(at: 3)
            let base = try state.clip(id: clipID).workingGradeID
            var recipe = try state.recipe(gradeID: base)
            recipe.globalOps.exposureEV = 0.25
            let edited = try state.commitManualGrade(projectID: projectID, expectedRevision: 3, clipID: clipID,
                                                      baseGradeID: base, recipe: recipe)
            let currentRevision = try XCTUnwrap(edited.afterRevision)
            let updated = try track(at: currentRevision)
            XCTAssertEqual(updated.sourceRange, original.sourceRange)
            XCTAssertNotEqual(updated.manifestDigest, original.manifestDigest)
            XCTAssertEqual(updated.job.projectRevision, currentRevision)
            XCTAssertThrowsError(try track(at: currentRevision))
            XCTAssertEqual(try state.trackedMaskChunk(projectID: projectID, clipID: clipID, regionID: regionID,
                                                      revisionID: original.revisionID), original)
            try state.verifyIntegrity()
        }
    }

    func testCancelledCaptureAndUnavailableWorkerCannotPublishAndReplayDoesNotNeedWorker() throws {
        var cancel = true
        try withTrackingProject(fault: { checkpoint in
            if cancel && checkpoint == .afterTrackingCapture { throw CancellationError() }
        }) { root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let revisionID = UUIDv7.make()
            func track(_ client: WorkerClient) throws -> SavedTrackedMask {
                try AnalysisWorkflow(state: state, worker: client).trackMaskChunk(
                    projectID: projectID, expectedRevision: 3, clipID: clipID, regionID: regionID,
                    priorManifestDigest: priorDigest, revisionID: revisionID, sourceRange: range,
                    workingLinearProxies: proxies)
            }
            func proposal() throws -> SavedTrackedMask? {
                try state.trackedMaskChunk(projectID: projectID, clipID: clipID, regionID: regionID, revisionID: revisionID)
            }
            XCTAssertThrowsError(try track(worker)) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertNil(try proposal())
            cancel = false

            // A valid source digest admits the job, but no Python runtime can start.
            let resources = root.appending(path: "NoRuntime")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: resources.appending(path: "Analysis"),
                                                        withDestinationURL: worker.moduleDirectory)
            let broken = WorkerClient(root: worker.root, resources: resources)
            XCTAssertThrowsError(try track(broken)) { error in
                guard case WorkerError.unavailable = error else { return XCTFail("Unexpected error: \(error)") }
            }
            XCTAssertNil(try proposal())
            let published = try track(worker)
            XCTAssertEqual(try proposal(), published)
            let offline = WorkerClient(root: worker.root, resources: root.appending(path: "Missing"))
            XCTAssertEqual(try track(offline), published)
            XCTAssertEqual(try state.project(id: projectID).revision, 3)
            try state.verifyIntegrity()
        }
    }

    func testTrackingDiscardsVerifiedOutputWhenTheOccurrenceContextChanges() throws {
        var changeContext: (() throws -> Void)?
        try withTrackingProject(fault: { checkpoint in
            if checkpoint == .afterTrackingCapture { try changeContext?() }
        }) { _, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            changeContext = {
                _ = try state.addVideoOccurrence(projectID: projectID, expectedRevision: 3, from: clipID)
            }
            defer { changeContext = nil }
            let revisionID = UUIDv7.make()
            XCTAssertThrowsError(try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: revisionID,
                sourceRange: range, workingLinearProxies: proxies))
            XCTAssertEqual(try state.project(id: projectID).revision, 4)
            XCTAssertNil(try state.trackedMaskChunk(projectID: projectID, clipID: clipID, regionID: regionID,
                                                   revisionID: revisionID))
            try state.verifyIntegrity()
        }
    }

    func testTrackingRollsBackTheRevisionAndCanRetryAfterACommitFailure() throws {
        enum Injected: Error { case stop }
        var failCommit = false
        try withTrackingProject(fault: { checkpoint in
            if failCommit && checkpoint == .beforeCommandCommit { throw Injected.stop }
        }) { _, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let revisionID = UUIDv7.make()
            func track() throws -> SavedTrackedMask {
                try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3, clipID: clipID,
                    regionID: regionID, priorManifestDigest: priorDigest, revisionID: revisionID,
                    sourceRange: range, workingLinearProxies: proxies)
            }
            failCommit = true
            XCTAssertThrowsError(try track()) { XCTAssertTrue($0 is Injected) }
            XCTAssertNil(try state.trackedMaskChunk(projectID: projectID, clipID: clipID, regionID: regionID,
                                                   revisionID: revisionID))
            XCTAssertEqual(try state.project(id: projectID).revision, 3)
            failCommit = false
            let saved = try track()
            XCTAssertEqual(try state.jobState(saved.job), .succeeded)
            try state.verifyIntegrity()
        }
    }

    func testTrackingPersistsLowConfidenceReviewSpansAtExactSourceTime() throws {
        try withTrackingProject { root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let opaqueBlack = [[Float]](repeating: [0, 0, 0, 1], count: 32 * 24).flatMap { $0 }
            let occluded = opaqueBlack.withUnsafeBytes { Data($0) }
            let saved = try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: UUIDv7.make(),
                sourceRange: range, workingLinearProxies: [proxies[0], occluded])
            XCTAssertEqual(saved.reviewState, .needsReview)
            XCTAssertEqual(saved.reviewSpans.count, 1)
            XCTAssertEqual(saved.reviewSpans.first?["first_sample_index"], .number(1))
            XCTAssertEqual(saved.reviewSpans.first?["source_range"], try CanonicalJSON.value(RationalRange(
                start: RationalTime(ticks: 23, timescale: 1000), end: range.end)))
            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try reopened.trackedMaskChunk(projectID: projectID, clipID: clipID, regionID: regionID,
                                                         revisionID: saved.revisionID), saved)
        }
    }

    func testUnknownTrackedFrameNeedsExplicitVisibilityAndLeavesOriginalProposalIntact() throws {
        try withTrackingProject { root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            var black = [Float](repeating: 0, count: 32 * 24 * 4)
            for index in stride(from: 3, to: black.count, by: 4) { black[index] = 1 }
            let tracked = try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: UUIDv7.make(),
                sourceRange: range, workingLinearProxies: [proxies[0], black.withUnsafeBytes { Data($0) }])
            let clip = try state.clip(id: clipID)
            let asset = try state.asset(id: clip.sourceAssetID)
            let start = try RationalTime(ticks: 23, timescale: 1000)
            let selected = try RationalRange(start: start, end: range.end)
            let frame = try ManualMaskFrame(clipID: clipID, mappingID: clip.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: 1, pts: start)
            let proposal = try XCTUnwrap(state.trackedMasks(projectID: projectID, frame: frame).first)
            XCTAssertEqual(proposal.sample(at: frame)?.visibility, .unknown)
            XCTAssertEqual(proposal.reviewSpans.first?.sourceRange, selected)
            XCTAssertFalse(proposal.canApprove(1..<2))
            XCTAssertThrowsError(try state.reviewMaskRevision(projectID: projectID, expectedRevision: 3, frame: frame,
                regionID: regionID, priorManifestDigest: tracked.manifestDigest, sourceRange: selected))
            XCTAssertEqual(try state.trackedMasks(projectID: projectID, frame: frame).count, 1)

            _ = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 3, frame: frame,
                regionID: regionID, priorManifestDigest: tracked.manifestDigest, sourceRange: selected, markInvisible: true)
            let reopened = try ProjectCoordinator(root: root)
            let revisions = try reopened.trackedMasks(projectID: projectID, frame: frame)
            let approved = try XCTUnwrap(revisions.first { $0.bundle.reviewState == .approved })
            XCTAssertEqual(approved.sourceRange, selected)
            XCTAssertEqual(approved.sample(at: frame)?.visibility, .invisible)
            XCTAssertEqual(approved.sample(at: frame)?.provenance.kind, .explicitInvisible)
            let zero = try XCTUnwrap(approved.coverage(at: frame, read: reopened.artifact))
            XCTAssertTrue(zero.littleEndianBytes.allSatisfy { $0 == 0 })
            XCTAssertEqual(revisions.first { $0.id == tracked.revisionID }?.sample(at: frame)?.visibility, .unknown)
            XCTAssertThrowsError(try reopened.authenticateMaskForFinalExport(projectID: projectID, clipID: clipID,
                mappingID: clip.mappingID, regionID: regionID, manifestDigest: approved.manifestDigest,
                sourceBinding: approved.bundle.binding, sourceRange: range))
            try reopened.verifyIntegrity()
        }
    }

    func testCorrectionUsesTheSameTrackAndBothApprovedAnchorsForRetracking() throws {
        try withTrackingProject { root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let original = try state.clip(id: clipID)
            let asset = try state.asset(id: original.sourceAssetID)
            let frame = try ManualMaskFrame(clipID: clipID, mappingID: original.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: 1, pts: RationalTime(ticks: 23, timescale: 1000))
            let tracked = try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: UUIDv7.make(),
                sourceRange: range, workingLinearProxies: proxies)
            let source = try XCTUnwrap(state.trackedMasks(projectID: projectID, frame: frame).first)
            let startFrame = ManualMaskFrame(clipID: clipID, mappingID: original.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: frame.frameIndexDigest, orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: 0, pts: range.start)
            let accepted = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 3, frame: startFrame,
                regionID: regionID, priorManifestDigest: source.manifestDigest, sourceRange: range)
            let corrected = try state.saveManualMask(projectID: projectID, expectedRevision: 3, frame: frame, label: source.label,
                edits: [ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0.35, y: 0.35),
                                                                   to: MaskPoint(x: 0.6, y: 0.7)))],
                viewport: MaskViewRect(x: 0, y: 0, width: 32, height: 24),
                correction: ManualMaskCorrection(regionID: regionID, priorManifestDigest: source.manifestDigest))
            XCTAssertEqual(corrected.afterRevision, 4)
            let pending = try XCTUnwrap(state.manualMasks(projectID: projectID, frame: frame).first)
            XCTAssertEqual(pending.id, regionID)
            XCTAssertEqual(pending.reviewState, .proposed)
            XCTAssertThrowsError(try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 4,
                clipID: clipID, regionID: regionID, priorManifestDigest: pending.manifestDigest, revisionID: UUIDv7.make(),
                sourceRange: range, workingLinearProxies: proxies, additionalAnchorManifestDigests: [priorDigest]))
            _ = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 4, frame: frame,
                regionID: regionID, priorManifestDigest: pending.manifestDigest, sourceRange: pending.sourceRange)
            let approved = try XCTUnwrap(state.manualMasks(projectID: projectID, frame: frame).first)
            XCTAssertEqual(approved.reviewState, .approved)
            let plan = try state.planMaskRetrack(projectID: projectID, frame: frame, regionID: regionID,
                                                 approvedAnchorDigest: approved.manifestDigest)
            XCTAssertEqual(plan.sourceRange, range)
            XCTAssertEqual(plan.additionalAnchorManifestDigests, [priorDigest])
            let retracked = try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 4,
                clipID: clipID, regionID: regionID, priorManifestDigest: approved.manifestDigest, revisionID: UUIDv7.make(),
                sourceRange: plan.sourceRange, workingLinearProxies: proxies,
                additionalAnchorManifestDigests: plan.additionalAnchorManifestDigests)
            let reopened = try ProjectCoordinator(root: root)
            let revisions = try reopened.trackedMasks(projectID: projectID, frame: frame)
            let updated = try XCTUnwrap(revisions.first { $0.id == retracked.revisionID })
            XCTAssertEqual(updated.bundle.maskTrackID, source.bundle.maskTrackID)
            XCTAssertEqual(updated.bundle.samples.map(\.provenance.kind), [.manualAnchor, .manualAnchor])
            XCTAssertEqual(updated.bundle.samples[1].maskBlobSHA256, approved.plane.sha256)
            XCTAssertNotEqual(updated.bundle.samples[1].maskBlobSHA256, source.bundle.samples[1].maskBlobSHA256)
            XCTAssertEqual(revisions.first { $0.id == tracked.revisionID }?.manifestDigest, source.manifestDigest)
            let oldApproved = try XCTUnwrap(revisions.first { $0.id == accepted.maskRevisionID })
            XCTAssertEqual(try reopened.authenticateMaskForFinalExport(projectID: projectID, clipID: clipID,
                mappingID: original.mappingID, regionID: regionID, manifestDigest: oldApproved.manifestDigest,
                sourceBinding: source.bundle.binding, sourceRange: range), oldApproved.bundle)
            XCTAssertEqual(try reopened.clip(id: clipID), original)
            try reopened.verifyIntegrity()

            let portable = root.appending(path: "corrected.themegrade")
            _ = try reopened.exportProjectBundle(projectID: projectID, to: portable)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            _ = try imported.importBundle(from: portable)
            XCTAssertEqual(try imported.trackedMasks(projectID: projectID, frame: frame).first { $0.id == retracked.revisionID }?.bundle,
                           updated.bundle)
            try imported.verifyIntegrity()
        }
    }

    func testTrackingRejectsAnAnchorWithoutNativeReview() throws {
        try withTrackingProject(approved: false) { _, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            XCTAssertThrowsError(try AnalysisWorkflow(state: state, worker: worker).trackMaskChunk(projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: UUIDv7.make(),
                sourceRange: range, workingLinearProxies: proxies))
        }
    }

    private func withTrackingProject(
        approved: Bool = true,
        fault: ((PersistenceCheckpoint) throws -> Void)? = nil,
        _ run: (URL, ProjectCoordinator, WorkerClient, UUID, UUID, UUID, String, RationalRange, [Data]) throws -> Void
    ) throws {
        let (root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies) =
            try trackingProject(approved: approved, fault: fault)
        defer { try? FileManager.default.removeItem(at: root) }
        try run(root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies)
    }

    private func trackingProject(approved: Bool = true, frameCount: Int = 2,
                                 fault: ((PersistenceCheckpoint) throws -> Void)? = nil) throws
        -> (URL, ProjectCoordinator, WorkerClient, UUID, UUID, UUID, String, RationalRange, [Data]) {
        guard let path = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_TRACKING_RESOURCES"] else {
            throw XCTSkip("Set THEMEGRADE_TEST_TRACKING_RESOURCES to the pinned OpenCV worker resources")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var ready = false
        defer { if !ready { try? FileManager.default.removeItem(at: root) } }
        let state = try ProjectCoordinator(root: root, faultInjector: fault)
        let worker = WorkerClient(root: root.appending(path: "worker"), resources: URL(filePath: path))
        let theme = try state.createTheme(name: "Tracking")
        let project = try state.createProject(name: "Tracking", themeID: theme.id)
        let url = root.appending(path: "Fixture.mov")
        try Data("Stable VFR coordinator source".utf8).write(to: url)
        let ticks: [Int64] = [3, 23, 63, 83, 123, 143]
        let start = try RationalTime(ticks: ticks[0], timescale: 1000)
        let end = try RationalTime(ticks: ticks[frameCount], timescale: 1000)
        let samples = (0..<frameCount).map { index in
            """
            {"sample_index":\(index),"pts":{"ticks":"\(ticks[index])","timescale":1000},
             "duration":{"ticks":"\(ticks[index + 1] - ticks[index])","timescale":1000},
             "decode_sample_reference":\(index),"is_sync_sample":\(index == 0)}
            """
        }
        let index = Data("""
            {"schema_version":"1.0.0","samples":[\(samples.joined(separator: ","))]}
            """.utf8)
        let input = VideoAssetInput(url: url, width: 32, height: 24, sourceStart: start, sourceEnd: end,
                                    frameIndex: index, codec: "h264", bitDepth: 8)
        let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: 1, asset: input, recipe: recipe)
        let clip = try state.clip(id: input.clipID)
        let asset = try state.asset(id: input.id)
        let frame = try ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
            orientedWidth: 32, orientedHeight: 24, sampleIndex: 0, pts: start)
        _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame, label: "Window",
            edits: [ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0.25, y: 0.25),
                                                               to: MaskPoint(x: 0.65, y: 0.75)))],
            viewport: MaskViewRect(x: 0, y: 0, width: 32, height: 24))
        let drawn = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first)
        if approved {
            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: frame, regionID: drawn.id,
                                              priorManifestDigest: drawn.manifestDigest, sourceRange: drawn.sourceRange)
        }
        let prior = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).first)
        var pixels: [Float] = []
        for y in 0..<24 {
            for x in 0..<32 {
                let value: Float = (8..<21).contains(x) && (6..<18).contains(y) ? 0.25 + Float((x + y) % 5) / 10 : 0.05
                pixels.append(contentsOf: [value, value, value, 1])
            }
        }
        let proxy = pixels.withUnsafeBytes { Data($0) }
        let range = try RationalRange(start: start, end: end)
        ready = true
        return (root, state, worker, project.id, clip.id, prior.id, prior.manifestDigest, range,
                Array(repeating: proxy, count: frameCount))
    }
}
