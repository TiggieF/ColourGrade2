import Foundation
import ThemeGradeContracts
import XCTest
@testable import ThemeGradeMasks

final class MaskBundleTests: XCTestCase {
    func testExactReviewCreatesNewManifestAndKeepsPlaneBytes() throws {
        let draft = try makeBundle()
        let reviewed = draft.samples[1].frame
        let event = UUIDv7.make()
        let approved = try draft.approving([reviewed], revisionID: UUIDv7.make(), reviewEventID: event)

        XCTAssertEqual(draft.reviewState, .needsReview)
        XCTAssertEqual(approved.reviewState, .approved)
        XCTAssertNotEqual(draft.revisionID, approved.revisionID)
        XCTAssertNotEqual(try draft.digest(), try approved.digest())
        XCTAssertEqual(approved.samples.map(\.frame), [reviewed])
        XCTAssertEqual(approved.samples.first?.provenance.reviewEventID, event)
        XCTAssertEqual(approved.dependencyDigests, draft.dependencyDigests)
        XCTAssertThrowsError(try draft.validateCoverage([reviewed], boundTo: draft.binding, forFinalExport: true))
        XCTAssertNoThrow(try approved.validateCoverage([reviewed], boundTo: draft.binding, forFinalExport: true))
        XCTAssertThrowsError(try approved.validateCoverage(draft.samples.map(\.frame), boundTo: draft.binding,
                                                           forFinalExport: true))
        XCTAssertEqual(try MaskBundle.decode(approved.canonicalBytes()), approved)
    }

    func testWireRequiresExplicitNullableKeysAndRejectsUnknownFields() throws {
        let bundle = try makeBundle()
        let data = try bundle.canonicalBytes()
        let wire = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(wire.contains("\"model_weights_digest\":null"))
        XCTAssertTrue(wire.contains("\"review_event_id\":null"))
        let missing = wire.replacingOccurrences(of: "\"model_weights_digest\":null,", with: "")
        XCTAssertThrowsError(try MaskBundle.decode(Data(missing.utf8)))
        let augmented = wire.replacingOccurrences(of: "\"review_event_id\":null",
                                                  with: "\"review_event_id\":null,\"trusted\":true")
        XCTAssertThrowsError(try MaskBundle.decode(Data(augmented.utf8)))
    }

    func testUnknownVisibilityAndWrongTimeCannotReceiveApproval() throws {
        let bundle = try makeBundle(lastVisibility: .unknown)
        let expected = bundle.samples[1].frame
        XCTAssertThrowsError(try bundle.approving([expected], revisionID: UUIDv7.make(), reviewEventID: UUIDv7.make()))
        let indexAlias = MaskFrameIdentity(sampleIndex: expected.sampleIndex, pts: bundle.samples[0].pts)
        XCTAssertThrowsError(try bundle.validateCoverage([indexAlias], boundTo: bundle.binding, forFinalExport: false))
    }

    func testPlaneLoadChecksContentIdentityBeforeUse() throws {
        let bundle = try makeBundle()
        let first = bundle.samples[0].frame
        let bytes = Data([0x34, 0x12])
        let result = try bundle.loadPlanes(for: first, forFinalExport: false) { _ in bytes }
        XCTAssertEqual(result.coverage.littleEndianBytes, bytes)
        XCTAssertEqual(result.confidence.littleEndianBytes, bytes)
        XCTAssertThrowsError(try bundle.loadPlanes(for: first, forFinalExport: false) { _ in Data([0x35, 0x12]) })
    }

    private func makeBundle(lastVisibility: MaskVisibility = .visible) throws -> MaskBundle {
        let digest = ContentDigest.sha256(Data([0x34, 0x12]))
        let first = MaskBundleSample(sampleIndex: 10, pts: try RationalTime(ticks: 1001, timescale: 3000),
            maskBlobSHA256: digest, confidenceBlobSHA256: digest, frameConfidence: 1, visibility: .visible,
            provenance: MaskAnchorProvenance(kind: .manualAnchor, anchorSampleIndices: [10], direction: .none,
                                             reviewEventID: nil))
        let second = MaskBundleSample(sampleIndex: 11, pts: try RationalTime(ticks: 11011, timescale: 30000),
            maskBlobSHA256: digest, confidenceBlobSHA256: digest, frameConfidence: 0.35, visibility: lastVisibility,
            provenance: MaskAnchorProvenance(kind: .propagated, anchorSampleIndices: [10], direction: .forward,
                                             reviewEventID: nil))
        return try MaskBundle(binding: MaskSourceBinding(sourceAssetID: UUIDv7.make(), sourceMediaDigest: digest,
                frameIndexDigest: digest, orientationTransformDigest: digest), maskTrackID: UUIDv7.make(),
            revisionID: UUIDv7.make(), size: MaskRasterSize(width: 1, height: 1), creationMethod: .farnebackV1,
            creationVersion: "1.0.0", featherRadiusPx: 0, workerBuildDigest: digest, adapterConfigDigest: digest,
            reviewState: .needsReview, samples: [first, second])
    }
}
