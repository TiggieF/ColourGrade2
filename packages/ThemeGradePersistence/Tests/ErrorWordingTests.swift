import ThemeGradePersistence
import XCTest

/// Errors reach people in an alert, so protocol codes and prefixes stay out of sentences written for them.
final class ErrorWordingTests: XCTestCase {
    func testSentencesWrittenForPeopleAreShownAsTheyAre() {
        XCTAssertEqual(PersistenceError.invalid("Choose a video occurrence.").localizedDescription,
                       "Choose a video occurrence.")
        XCTAssertEqual(PersistenceError.missing("Can’t find the original of A.png, or it has changed. Use Locate Original… to choose the same file.").localizedDescription,
                       "Can’t find the original of A.png, or it has changed. Use Locate Original… to choose the same file.")
        XCTAssertEqual(PersistenceError.conflict("Choose an unused folder name for the LUT and manifest.").localizedDescription,
                       "Choose an unused folder name for the LUT and manifest.")
    }

    func testInternalFragmentsKeepTheirPrefix() {
        XCTAssertEqual(PersistenceError.invalid("Bundle manifest fields or identity are invalid").localizedDescription,
                       "Invalid request: Bundle manifest fields or identity are invalid")
        XCTAssertEqual(PersistenceError.missing("Project").localizedDescription, "Missing data: Project")
    }

    func testProtocolCodesAreExplained() {
        for error in [PersistenceError.conflict("E_STALE_CONTEXT"), .conflict("IDEMPOTENCY_MISMATCH"), .stale(expected: 4, actual: 5)] {
            let text = error.localizedDescription
            XCTAssertFalse(text.contains("E_STALE_CONTEXT") || text.contains("IDEMPOTENCY_MISMATCH"), text)
            XCTAssertTrue(text.hasSuffix("Try again."), text)
        }
    }
}
