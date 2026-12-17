import CSQLite
import Foundation
import ThemeGradePersistence
import XCTest

/// Styles belong to the library, survive a backup, and never change a grade when they are removed (N17-T05).
final class StyleStorageTests: XCTestCase {
    private let details = StyleRecord.Details(origin: "picture", start: [-3.25, 0.1, 1.5], startVersion: "style-adapter-1",
                                              differenceBefore: 14.16, differenceAfter: 2.11)

    func testAStyleComesBackExactlyAfterRenamingReopeningAndBackingUp() throws {
        try withFolder { folder in
            let root = folder.appending(path: "Library")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let saved: StyleRecord, table: Data, picture: Data
            do {
                let state = try ProjectCoordinator(root: root)
                (table, picture) = (Data("table".utf8), Data("picture".utf8))
                let (lut, thumbnail) = try store(state, table, picture)
                let first = try state.saveStyle(name: "  Film  ", lutSHA256: lut, thumbnailSHA256: thumbnail, details: details)
                XCTAssertEqual(first.name, "Film")
                saved = try state.renameStyle(id: first.id, name: "Soft film")
                try state.makeBackup(to: folder.appending(path: "Backup"))
            }
            for library in [root, folder.appending(path: "Backup")] {
                let reopened = try ProjectCoordinator(root: library)
                XCTAssertEqual(try reopened.styles(), [saved])
                XCTAssertEqual(saved.name, "Soft film")
                XCTAssertEqual(saved.details, details)
                XCTAssertEqual(try reopened.artifact(digest: saved.lutSHA256), table)
                XCTAssertEqual(try reopened.artifact(digest: saved.thumbnailSHA256), picture)
                try reopened.verifyIntegrity()
            }
        }
    }

    func testARemovedStyleLeavesTheListButKeepsItsTableAndFreesItsName() throws {
        try withFolder { root in
            let state = try ProjectCoordinator(root: root)
            let (lut, thumbnail) = try store(state, Data("table".utf8), Data("picture".utf8))
            let style = try state.saveStyle(name: "Film", lutSHA256: lut, thumbnailSHA256: thumbnail, details: details)
            XCTAssertThrowsError(try state.saveStyle(name: "film", lutSHA256: lut, thumbnailSHA256: thumbnail, details: details))
            try state.removeStyle(id: style.id)
            XCTAssertEqual(try state.styles(), [])
            XCTAssertThrowsError(try state.style(id: style.id))
            XCTAssertThrowsError(try state.renameStyle(id: style.id, name: "Again"))
            XCTAssertEqual(try state.artifact(digest: lut), Data("table".utf8))
            let again = try state.saveStyle(name: "Film", lutSHA256: lut, thumbnailSHA256: thumbnail, details: details)
            XCTAssertNotEqual(again.id, style.id)
        }
    }

    func testAStyleNeedsANameAndStoredFiles() throws {
        try withFolder { root in
            let state = try ProjectCoordinator(root: root)
            let (lut, thumbnail) = try store(state, Data("table".utf8), Data("picture".utf8))
            let missing = String(repeating: "a", count: 64)
            XCTAssertThrowsError(try state.saveStyle(name: " ", lutSHA256: lut, thumbnailSHA256: thumbnail, details: details))
            XCTAssertThrowsError(try state.saveStyle(name: "A", lutSHA256: missing, thumbnailSHA256: thumbnail, details: details))
            XCTAssertThrowsError(try state.saveStyle(name: "A", lutSHA256: lut, thumbnailSHA256: missing, details: details))
            XCTAssertEqual(try state.styles(), [])
        }
    }

    func testAVersionThreeLibraryIsBackedUpAndGainsStyles() throws {
        try withFolder { root in
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Saved theme")
            let project = try state.createProject(name: "Saved project", themeID: theme.id)
            try execute(root, "\(withoutVersionFive) DROP TABLE styles; PRAGMA user_version=3;")

            let upgraded = try ProjectCoordinator(root: root)
            XCTAssertEqual(try upgraded.project(id: project.id), project)
            XCTAssertEqual(try upgraded.styles(), [])
            try upgraded.verifyIntegrity()
            let backups = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: ".migration-backups").path)
            XCTAssertEqual(backups.count, 1)
            XCTAssertTrue(try XCTUnwrap(backups.first).hasPrefix("schema-3-"))
        }
    }

    private func store(_ state: ProjectCoordinator, _ table: Data, _ picture: Data) throws -> (String, String) {
        try (state.putArtifact(table, mediaType: "application/json", role: "lut"),
             state.putArtifact(picture, mediaType: "image/jpeg", role: "style_thumbnail"))
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func execute(_ root: URL, _ sql: String) throws {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appending(path: "themegrade.sqlite3").path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_exec(database, sql, nil, nil, nil), SQLITE_OK)
    }
}
