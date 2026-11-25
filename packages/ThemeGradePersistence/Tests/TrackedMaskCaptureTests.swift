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
