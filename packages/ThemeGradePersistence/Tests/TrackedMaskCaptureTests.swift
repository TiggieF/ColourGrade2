import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePlanning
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
        var verifiedPlanes: [String: Data] = [:]
        let output = try coordinator.captureTrackedMaskChunk(worker: worker, scope: scope, payload: payload,
            inputs: inputs, expectation: expectation) { digest, bytes in verifiedPlanes[digest] = bytes }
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
        XCTAssertThrowsError(try coordinator.captureTrackedMaskChunk(worker: worker, scope: scope, payload: payload,
            inputs: inputs, expectation: differentRevision) { _, _ in
                XCTFail("A mismatched revision reached the native plane consumer.")
            })
        let differentProfile = MaskTrackingExpectation(binding: binding, trackID: trackID, revisionID: revisionID,
            size: size, featherRadiusPx: 0, frames: frames, inputProfile: .sRGB)
        XCTAssertThrowsError(try coordinator.captureTrackedMaskChunk(worker: worker, scope: scope, payload: payload,
            inputs: inputs, expectation: differentProfile) { _, _ in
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
            let saved = try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3,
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
        }
    }

    func testTrackedReviewListsExactVisibleProposalAndPreservesSavedGradeOnApproval() throws {
        try withTrackingProject { root, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let original = try state.clip(id: clipID)
            let asset = try state.asset(id: original.sourceAssetID)
            let frame = try ManualMaskFrame(clipID: clipID, mappingID: original.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest), orientation: 1,
                orientedWidth: 32, orientedHeight: 24, sampleIndex: 0, pts: range.start)
            let tracked = try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3,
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

    func testTrackingRetriesExactlyAndRejectsChangedOrDuplicateRequests() throws {
        try withTrackingProject { _, state, worker, projectID, clipID, regionID, priorDigest, range, proxies in
            let revisionID = UUIDv7.make()
            func track(_ id: UUID, _ bytes: [Data]) throws -> SavedTrackedMask {
                try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3, clipID: clipID,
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
            XCTAssertThrowsError(try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3,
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
                try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3, clipID: clipID,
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
            let saved = try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3,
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
            let tracked = try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3,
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
            let tracked = try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3,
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
            XCTAssertThrowsError(try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 4,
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
            let retracked = try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 4,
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
            XCTAssertThrowsError(try state.trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: 3,
                clipID: clipID, regionID: regionID, priorManifestDigest: priorDigest, revisionID: UUIDv7.make(),
                sourceRange: range, workingLinearProxies: proxies))
        }
    }

    private func withTrackingProject(
        approved: Bool = true,
        fault: ((PersistenceCheckpoint) throws -> Void)? = nil,
        _ run: (URL, ProjectCoordinator, WorkerClient, UUID, UUID, UUID, String, RationalRange, [Data]) throws -> Void
    ) throws {
        guard let path = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_TRACKING_RESOURCES"] else {
            throw XCTSkip("Set THEMEGRADE_TEST_TRACKING_RESOURCES to the pinned OpenCV worker resources")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let state = try ProjectCoordinator(root: root, faultInjector: fault)
        let worker = WorkerClient(root: root.appending(path: "worker"), resources: URL(filePath: path))
        let theme = try state.createTheme(name: "Tracking")
        let project = try state.createProject(name: "Tracking", themeID: theme.id)
        let url = root.appending(path: "Fixture.mov")
        try Data("Stable VFR coordinator source".utf8).write(to: url)
        let start = try RationalTime(ticks: 3, timescale: 1000)
        let end = try RationalTime(ticks: 63, timescale: 1000)
        let index = Data("""
            {"schema_version":"1.0.0","samples":[
                {"sample_index":0,"pts":{"ticks":"3","timescale":1000},"duration":{"ticks":"1","timescale":50},
                 "decode_sample_reference":0,"is_sync_sample":true},
                {"sample_index":1,"pts":{"ticks":"23","timescale":1000},"duration":{"ticks":"1","timescale":25},
                 "decode_sample_reference":1,"is_sync_sample":false}
            ]}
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
        try run(root, state, worker, project.id, clip.id, prior.id, prior.manifestDigest,
                RationalRange(start: start, end: end), [proxy, proxy])
    }
}
