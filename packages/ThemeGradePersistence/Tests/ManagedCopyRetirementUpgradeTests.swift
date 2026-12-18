import Foundation
import ThemeGradeContracts
@testable import ThemeGradePersistence
import XCTest

final class ManagedCopyRetirementUpgradeTests: XCTestCase {
    func testVersionTwoSameDigestRegistrationIsRetainedWhenMigrated() throws {
        try withLibrary { root, library, source in
            let projectID: UUID
            let assetID: UUID
            let managed: URL
            do {
                let state = try ProjectCoordinator(root: library)
                (projectID, assetID, managed) = try importAndRelink(state, source: source)
                _ = try state.removeProject(projectID: projectID, expectedRevision: state.project(id: projectID).revision)
            }
            let legacy = try reopenAtVersionTwo(library)
            XCTAssertEqual(try legacy.schemaVersion(), 2)
            let digest = ContentDigest.sha256(try Data(contentsOf: source))
            try registerLegacyCollision(legacy, digest: digest, managed: managed)

            let migrated = try ProjectCoordinator(root: library)
            let candidate = try XCTUnwrap(migrated.managedCopiesForRetirement(projectID: projectID).first)
            XCTAssertEqual(candidate.assetID, assetID)
            XCTAssertTrue(try XCTUnwrap(candidate.blockReason).contains("predates managed-copy ownership tracking"))
            XCTAssertThrowsError(try migrated.retireManagedCopy(projectID: projectID, confirmed: candidate))
            XCTAssertEqual(try migrated.artifact(digest: digest), try Data(contentsOf: source))
            XCTAssertEqual(try Data(contentsOf: managed), try Data(contentsOf: source))
            try migrated.verifyIntegrity()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
                           ["Library", "Source.png"])
        }
    }

    func testAlreadyOpenVersionTwoConnectionLeavesNewRegistrationsOnMigratedRootIneligible() throws {
        try withLibrary { _, library, source in
            do {
                _ = try ProjectCoordinator(root: library)
            }
            let legacy = try reopenAtVersionTwo(library)
            XCTAssertEqual(try legacy.schemaVersion(), 2)
            let migrated = try ProjectCoordinator(root: library)
            let (projectID, assetID, managed) = try importAndRelink(migrated, source: source)
            let digest = ContentDigest.sha256(try Data(contentsOf: source))
            // This connection was opened at schema 2 and does not acquire the schema 3 root lock.
            // Its old register statement still succeeds after migration without creating an ownership record.
            try registerLegacyCollision(legacy, digest: digest, managed: managed)

            _ = try migrated.removeProject(projectID: projectID, expectedRevision: migrated.project(id: projectID).revision)
            let candidate = try XCTUnwrap(migrated.managedCopiesForRetirement(projectID: projectID).first)
            XCTAssertEqual(candidate.assetID, assetID)
            XCTAssertTrue(try XCTUnwrap(candidate.blockReason).contains("migrated library"))
            XCTAssertThrowsError(try migrated.retireManagedCopy(projectID: projectID, confirmed: candidate))
            XCTAssertEqual(try Data(contentsOf: managed), try Data(contentsOf: source))
        }
    }

    func testCoordinatorCannotRetireCopyHeldByAnInterruptedJobAfterRecovery() throws {
        for retryCompleted in [false, true] {
            try withLibrary { _, library, source in
                let first = try ProjectCoordinator(root: library)
                let (projectID, assetID, openedManagedURL) = try importAndRelink(first, source: source)
                let asset = try first.asset(id: assetID)
                // Supply already registered bytes so the job does not introduce an independent opaque blob role.
                let ticket = try first.beginJob(projectID: projectID, expectedRevision: first.project(id: projectID).revision,
                                                method: "analysis.probe", input: first.artifact(digest: asset.probeDigest))
                XCTAssertEqual(try first.jobState(ticket), .running)

                let observer = try ProjectCoordinator(root: library)
                XCTAssertEqual(try observer.jobState(ticket), .running)
                XCTAssertThrowsError(try observer.retryJob(ticket))
                _ = consume first
                let second = try ProjectCoordinator(root: library)
                XCTAssertEqual(try second.jobState(ticket), .interrupted)
                if retryCompleted {
                    let retry = try second.retryJob(ticket)
                    XCTAssertEqual(try second.finishJob(retry), .succeeded)
                    XCTAssertEqual(try observer.jobState(ticket), .interrupted)
                }
                _ = try second.removeProject(projectID: projectID, expectedRevision: second.project(id: projectID).revision)
                let candidate = try XCTUnwrap(second.managedCopiesForRetirement(projectID: projectID).first)
                XCTAssertTrue(try XCTUnwrap(candidate.blockReason).contains("interrupted job"))
                XCTAssertThrowsError(try second.retireManagedCopy(projectID: projectID, confirmed: candidate))
                XCTAssertEqual(try Data(contentsOf: openedManagedURL), try Data(contentsOf: source))
            }
        }
    }

    private func reopenAtVersionTwo(_ library: URL) throws -> SQLiteConnection {
        let db = try SQLiteConnection(url: library.appending(path: LibraryMigration.databaseName))
        // Create the legacy fixture with its actual schema-2 ownership model and retain the SQLite connection.
        try db.script("""
            \(withoutVersionFive) DROP TABLE styles; DROP VIEW available_blob_records;
            DROP TABLE independently_retained_blobs;
            DROP TABLE managed_copy_retirements;
            DROP TABLE IF EXISTS managed_copy_retirement_origin;
            PRAGMA user_version=2;
            """)
        return db
    }

    private func registerLegacyCollision(_ legacy: SQLiteConnection, digest: String, managed: URL) throws {
        let existing = try Data(contentsOf: managed)
        XCTAssertEqual(ContentDigest.sha256(existing), digest)
        // This is the schema-2 register statement after ContentStore.put reuses the verified existing bytes.
        try legacy.transaction {
            let changes = try legacy.execute("""
                INSERT OR IGNORE INTO blob_records(sha256,byte_length,media_type,role,created_at) VALUES(?,?,?,?,?)
                """, [.text(digest), .int(Int64(existing.count)), .text("application/octet-stream"),
                      .text("independent_fixture"), .text(ProjectCoordinator.timestamp())])
            XCTAssertEqual(changes, 0)
        }
    }

    private func importAndRelink(_ state: ProjectCoordinator, source: URL) throws -> (UUID, UUID, URL) {
        let theme = try state.createTheme(name: "Fixture theme")
        let project = try state.createProject(name: "Fixture project", themeID: theme.id)
        let asset = StillAssetInput(url: source, width: 1, height: 1, profile: .sRGB, managed: true)
        let recipe = RecipeV1(sourceAssetID: asset.id, clipInstanceID: asset.clipID, inputProfileID: .sRGB)
        _ = try state.importStill(projectID: project.id, expectedRevision: project.revision, asset: asset, recipe: recipe)
        let managed = try state.sourceURL(assetID: asset.id)
        _ = try state.relinkAsset(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                                  assetID: asset.id, url: source)
        return (project.id, asset.id, managed)
    }

    private func withLibrary(_ work: (URL, URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "Source.png")
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7WbK8AAAAASUVORK5CYII="))
        try png.write(to: source)
        try work(root, root.appending(path: "Library"), source)
    }
}
