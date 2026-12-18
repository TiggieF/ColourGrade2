import CSQLite
import Foundation
import ThemeGradePersistence
import XCTest

final class LibraryMigrationTests: XCTestCase {
    func testOpeningAnUnknownDatabaseLeavesItsBytesAndDirectoryUnchanged() throws {
        try withLibrary { root in
            try executeSQL(root, "CREATE TABLE saved(value TEXT); INSERT INTO saved VALUES('keep me'); PRAGMA user_version=99;")
            let database = root.appending(path: "themegrade.sqlite3")
            let before = try Data(contentsOf: database)
            let entries = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()

            XCTAssertThrowsError(try ProjectCoordinator(root: root)) {
                XCTAssertEqual($0 as? PersistenceError, .version(99))
            }
            XCTAssertEqual(try Data(contentsOf: database), before)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), entries)
        }
    }

    func testOpeningVersionOneBacksUpItsArtifactsAndPublishesTheNewSchema() throws {
        try withLibrary { root in
            // The P2 app used the same baseline and both native video journals. It did not have the editor journal.
            let bytes = Data("saved artifact in the WAL".utf8)
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Saved theme")
            let project = try state.createProject(name: "Saved project", themeID: theme.id)
            let digest = try state.putArtifact(bytes, mediaType: "text/plain", role: "fixture")
            try executeSQL(root, "\(withoutVersionFive) DROP TABLE styles; DROP VIEW available_blob_records; DROP TABLE independently_retained_blobs; DROP TABLE managed_copy_retirements; DROP TABLE managed_copy_retirement_origin; DROP TABLE IF EXISTS fcpxml_return_publications; PRAGMA user_version=1;")

            let migrated = try ProjectCoordinator(root: root)
            XCTAssertEqual(try schemaVersion(root), 5)
            XCTAssertEqual(try migrated.project(id: project.id), project)
            XCTAssertEqual(try migrated.artifact(digest: digest), bytes)
            try migrated.verifyIntegrity()

            let backupDirectory = root.appending(path: ".migration-backups")
            let backups = try FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil)
            XCTAssertEqual(backups.count, 1)
            let backup = try XCTUnwrap(backups.first)
            XCTAssertEqual(try schemaVersion(backup), 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: backup.appending(path: "backup-manifest.json").path))
            let copy = root.appending(path: "Restored")
            try FileManager.default.copyItem(at: backup, to: copy)
            let restored = try ProjectCoordinator(root: copy)
            XCTAssertEqual(try restored.project(id: project.id), project)
            XCTAssertEqual(try restored.artifact(digest: digest), bytes)
            try restored.verifyIntegrity()
        }
    }

    func testOpeningVersionTwoPreservesTheBackupClosureBeforeInstallingRetirementSchema() throws {
        try withLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Version two theme")
            let payload = Data("version two object".utf8)
            let digest = try state.putArtifact(payload, mediaType: "text/plain", role: "fixture")
            try executeSQL(root, """
                \(withoutVersionFive) DROP TABLE styles; DROP VIEW available_blob_records;
                DROP TABLE independently_retained_blobs;
                DROP TABLE managed_copy_retirements;
                DROP TABLE managed_copy_retirement_origin;
                PRAGMA user_version=2;
                """)
            let migrated = try ProjectCoordinator(root: root)
            XCTAssertEqual(try schemaVersion(root), 5)
            XCTAssertEqual(try migrated.theme(id: theme.id), theme)
            XCTAssertEqual(try migrated.artifact(digest: digest), payload)
            let backups = try FileManager.default.contentsOfDirectory(at: root.appending(path: ".migration-backups"),
                                                                      includingPropertiesForKeys: nil)
            let backup = try XCTUnwrap(backups.first)
            XCTAssertEqual(backups.count, 1)
            XCTAssertEqual(try schemaVersion(backup), 2)
            let object = backup.appending(path: "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)")
            XCTAssertEqual(try Data(contentsOf: object), payload)
            let restored = try ProjectCoordinator(root: backup)
            try restored.verifyIntegrity()
            XCTAssertEqual(try restored.artifact(digest: digest), payload)
        }
    }

    func testMigrationFailureRollsBackDDLAndPreservesTheVerifiedBackup() throws {
        try withLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Theme before migration")
            try executeSQL(root, "\(withoutVersionFive) DROP TABLE styles; DROP VIEW available_blob_records; DROP TABLE independently_retained_blobs; DROP TABLE managed_copy_retirements; DROP TABLE managed_copy_retirement_origin; DROP TABLE fcpxml_return_publications; PRAGMA user_version=1;")

            XCTAssertThrowsError(try ProjectCoordinator(root: root) { checkpoint in
                if checkpoint == .beforeMigrationCommit { throw PersistenceError.diskFull }
            }) { XCTAssertEqual($0 as? PersistenceError, .diskFull) }
            XCTAssertEqual(try schemaVersion(root), 1)
            XCTAssertEqual(try state.theme(id: theme.id), theme)
            XCTAssertEqual(try schemaValue(root, "SELECT count(*) FROM sqlite_schema WHERE name='fcpxml_return_publications'"), 0)
            let backups = try FileManager.default.contentsOfDirectory(at: root.appending(path: ".migration-backups"),
                                                                      includingPropertiesForKeys: nil)
            let backup = try XCTUnwrap(backups.first)
            XCTAssertEqual(try schemaVersion(backup), 1)
            XCTAssertEqual(try schemaValue(backup, "SELECT count(*) FROM themes"), 1)

            let reopened = try ProjectCoordinator(root: root)
            XCTAssertEqual(try schemaVersion(root), 5)
            XCTAssertEqual(try reopened.theme(id: theme.id), theme)
        }
    }

    func testMissingBackupArtifactPreventsMigrationAndLeavesNoPublishedSnapshot() throws {
        try withLibrary { root in
            let state = try ProjectCoordinator(root: root)
            let theme = try state.createTheme(name: "Saved theme")
            let payload = Data("required artifact".utf8)
            let digest = try state.putArtifact(payload, mediaType: "text/plain", role: "fixture")
            let object = root.appending(path: "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)")
            try FileManager.default.removeItem(at: object)
            try executeSQL(root, "\(withoutVersionFive) DROP TABLE styles; DROP VIEW available_blob_records; DROP TABLE independently_retained_blobs; DROP TABLE managed_copy_retirements; DROP TABLE managed_copy_retirement_origin; DROP TABLE fcpxml_return_publications; PRAGMA user_version=1;")

            XCTAssertThrowsError(try ProjectCoordinator(root: root)) {
                XCTAssertEqual($0 as? PersistenceError, .missing("Artifact \(digest)"))
            }
            XCTAssertEqual(try schemaVersion(root), 1)
            XCTAssertEqual(try state.theme(id: theme.id), theme)
            let backups = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: ".migration-backups").path)
            XCTAssertTrue(backups.isEmpty)
        }
    }

    private func schemaVersion(_ root: URL) throws -> Int32 {
        try schemaValue(root, "PRAGMA user_version")
    }

    private func schemaValue(_ root: URL, _ sql: String) throws -> Int32 {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(root.appending(path: "themegrade.sqlite3").path, &database, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        let connection = try XCTUnwrap(database)
        defer { sqlite3_close(connection) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(connection, sql, -1, &statement, nil), SQLITE_OK)
        let query = try XCTUnwrap(statement)
        defer { sqlite3_finalize(query) }
        XCTAssertEqual(sqlite3_step(query), SQLITE_ROW)
        return sqlite3_column_int(query, 0)
    }

    private func withLibrary(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func executeSQL(_ root: URL, _ sql: String) throws {
        var database: OpaquePointer?
        let url = root.appending(path: "themegrade.sqlite3")
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        let connection = try XCTUnwrap(database)
        defer { sqlite3_close(connection) }
        let status = sqlite3_exec(connection, sql, nil, nil, nil)
        XCTAssertEqual(status, SQLITE_OK, String(cString: sqlite3_errmsg(connection)))
    }
}
