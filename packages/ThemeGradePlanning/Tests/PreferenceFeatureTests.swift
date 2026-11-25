import XCTest
import ThemeGradePlanning

final class PreferenceFeatureTests: XCTestCase {
    func testNativeFeatureOrderMatchesPinnedWorkerForSignedRender() throws {
        // The worker sees an opaque red source pixel and a transparent pixel (zero RGB).
        let source = try PreferenceFeatures.sourceContext(encodedRGBA: [1, 0, 0, 1, 0, 1, 0, 0], profile: .sRGB)
        let actual = try PreferenceFeatures.extract(renderedRGBA: [1.25, -0.25, 0, 1, 0, 1, 1, 1],
            source: source, outputProfile: .sRGB)
        // Frozen values from tg-pref-logistic-1's worker extractor for these two pixels.
        let expected = [0.5, 0.2126, 0.2126, 0.7874, 1, 0, 0, 0.5,
                        0.05315, 0.02259938, 0.02259938, 0.08370062, 0.1063, 0, 0, 0.05315,
                        0.1063, 0.04519876, 0.04519876, 0.16740124, 0.2126, 0, 0, 0.1063,
                        0.25, 0.1063, 0.1063, 0.3937, 0.5, 0, 0, 0.25]
        XCTAssertEqual(PreferenceFeatures.schemaVersion, "tg-pref-features-1")
        XCTAssertEqual(actual.count, expected.count)
        for (observed, reference) in zip(actual, expected) {
            XCTAssertEqual(observed, reference, accuracy: 1e-12)
        }
        XCTAssertThrowsError(try PreferenceFeatures.extract(renderedRGBA: [0, 0, 0, 1],
            source: source, outputProfile: .sRGB))
        XCTAssertThrowsError(try PreferenceFeatures.extract(renderedRGBA: [.nan, 0, 0, 1, 0, 0, 0, 1],
            source: source, outputProfile: .sRGB))
    }
}
