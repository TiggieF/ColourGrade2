import Foundation
import ThemeGradeContracts
@testable import ThemeGradePersistence
import XCTest

final class CameraRecoveryManifestTests: XCTestCase {
    func testRejectInvalidOrMissingToneSettingsEvenWithMatchingHash() throws {
        let digest = String(repeating: "f", count: 64)
        func bind(_ fields: [String: WireValue]) throws {
            let transform = WireValue.object(fields)
            let hash = ContentDigest.sha256(try CanonicalJSON.encode(transform))
            var manifest: [String: WireValue] = ["source_sha256": .string(digest), "width": 32, "height": 32]
            let record = WireValue.object(["version": 1, "originalSHA256": .string(digest), "outputSHA256": .string(digest),
                "width": 32, "height": 32, "transform": transform, "transformSHA256": .string(hash)])
            try ProjectCoordinator.bindDevelopment(CanonicalJSON.encode(record), to: &manifest)
        }
        let good: WireValue = .object(["version": 1, "highlights": 80, "shadows": 50])
        try bind(["route": "sdrPhoto", "recovery": good])
        XCTAssertThrowsError(try bind(["route": "sdrPhoto"]))
        XCTAssertThrowsError(try bind(["route": "sdrPhoto", "recovery": good, "sensor": .object([:])]))
        XCTAssertThrowsError(try bind(["route": "sdrPhoto", "recovery": good, "cubeSHA256": .string(digest)]))
        for values: [String: WireValue] in [
            ["version": 2, "highlights": 30, "shadows": 10],
            ["version": 1, "highlights": 0, "shadows": 0],
            ["version": 1, "highlights": 101, "shadows": 10],
            ["version": 1, "highlights": 50, "shadows": .int(-1)],
            ["version": 1, "highlights": 80, "shadows": "10"]
        ] {
            XCTAssertThrowsError(try bind(["route": "sdrPhoto", "recovery": .object(values)]))
            XCTAssertThrowsError(try bind(["route": "logPhoto", "recovery": .object(values)]))
        }
    }
}
