import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import XCTest

/// N10-T10: renaming a project changes only its display name.
final class ProjectRenameTests: XCTestCase {
    func testRenameKeepsRevisionSurvivesReopenAndRefusesBadInput() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let state = try ProjectCoordinator(root: library)
        let theme = try state.createTheme(name: "Summer")
        let before = try state.createProject(name: "First still", themeID: theme.id)

        let commandID = UUIDv7.make()
        let renamed = try state.renameProject(projectID: before.id, expectedRevision: before.revision,
                                              name: "  Beach day  ", commandID: commandID)
        XCTAssertEqual(renamed.name, "Beach day")
        XCTAssertEqual(renamed.revision, before.revision, "Renaming is display metadata")
        XCTAssertEqual(renamed.themeVersionID, before.themeVersionID)
        // Retrying the same command returns the same result.
        XCTAssertEqual(try state.renameProject(projectID: before.id, expectedRevision: before.revision,
                                               name: "  Beach day  ", commandID: commandID).name, "Beach day")

        XCTAssertThrowsError(try state.renameProject(projectID: before.id, expectedRevision: before.revision + 1, name: "Late"))
        XCTAssertThrowsError(try state.renameProject(projectID: before.id, expectedRevision: before.revision, name: "   "))
        XCTAssertThrowsError(try state.renameProject(projectID: before.id, expectedRevision: before.revision,
                                                     name: String(repeating: "a", count: 161)))
        XCTAssertEqual(try state.renameProject(projectID: before.id, expectedRevision: before.revision,
                                               name: String(repeating: "a", count: 160)).name.count, 160)
        _ = try state.renameProject(projectID: before.id, expectedRevision: before.revision, name: "Beach day")
        XCTAssertEqual(try state.project(id: before.id).revision, before.revision)

        let reopened = try ProjectCoordinator(root: library)
        XCTAssertEqual(try reopened.project(id: before.id).name, "Beach day")
        XCTAssertEqual(try reopened.project(id: before.id).revision, before.revision)

        _ = try reopened.removeProject(projectID: before.id, expectedRevision: before.revision)
        XCTAssertThrowsError(try reopened.renameProject(projectID: before.id, expectedRevision: before.revision + 1,
                                                        name: "Gone"))
    }
}
