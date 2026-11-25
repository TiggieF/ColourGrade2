import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import XCTest

final class CoordinatorTests: XCTestCase {
    func testProjectReopensWithSameSemanticRevision() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try ProjectCoordinator(root: root)
        let theme = try coordinator.createTheme(name: "Summer")
        let project = try coordinator.createProject(name: "First still", themeID: theme.id)
        let reopened = try ProjectCoordinator(root: root)
        XCTAssertEqual(try reopened.project(id: project.id), project)
        XCTAssertEqual(project.revision, 1)
        XCTAssertEqual(project.themeVersionID, theme.currentVersionID)
    }
}
