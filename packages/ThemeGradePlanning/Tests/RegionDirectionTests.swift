import ThemeGradePlanning
import XCTest

final class RegionDirectionTests: XCTestCase {
    func testExplicitSpatialDirectionAsksForATargetWithoutTreatingAGlobalEditAsLocal() {
        XCTAssertTrue(RegionDirection.requiresTarget("Brighten the person."))
        XCTAssertTrue(RegionDirection.requiresTarget("Keep this region unchanged."))
        XCTAssertFalse(RegionDirection.requiresTarget("Make the highlights softer."))
    }
}
