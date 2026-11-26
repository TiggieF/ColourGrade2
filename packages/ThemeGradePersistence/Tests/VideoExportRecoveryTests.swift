import CSQLite
import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import XCTest

final class VideoExportRecoveryTests: XCTestCase {
    func testReopenRemovesInterruptedStageAndRetryKeepsTheSameFrozenJob() throws {
        try inFolder { root in
            let library = root.appendingPathComponent("Library")
            let destination = root.appendingPathComponent("Master.mov")
            let started = try makeReservation(library: library, destination: destination)
            let staging = try started.state.reserveVideoStage(started.ticket)
            try Data("interrupted".utf8).write(to: staging.output)
            let scratch = staging.output.deletingLastPathComponent().appendingPathComponent(
                ".themegrade-export-" + UUID().uuidString.lowercased() + ".mov")
            try Data("writer temporary data".utf8).write(to: scratch)
            let firstAttempt = started.ticket.attemptID

            let reopened = try ProjectCoordinator(root: library)
            let recoverable = try XCTUnwrap(reopened.recoverableVideoExports(projectID: started.project.id).only)
            XCTAssertEqual(recoverable.state, .interrupted)
            XCTAssertEqual(recoverable.ticket, started.ticket)
            XCTAssertFalse(FileManager.default.fileExists(atPath: staging.output.deletingLastPathComponent().path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

            let next = try reopened.retryVideoExport(recoverable.ticket)
            XCTAssertEqual(next.jobID, started.ticket.jobID)
            XCTAssertNotEqual(next.attemptID, firstAttempt)
            XCTAssertEqual(try reopened.jobInput(next), started.snapshot)
            XCTAssertEqual(try reopened.jobState(started.ticket), .interrupted)

            let restart = try reopened.reserveVideoStage(next)
            let laterTheme = try reopened.createTheme(name: "After enqueue")
            _ = try reopened.pinTheme(projectID: started.project.id, expectedRevision: started.project.revision,
                themeID: laterTheme.id, themeVersionID: laterTheme.currentVersionID)
            XCTAssertEqual(try reopened.jobInput(next), started.snapshot)
            let data = Data("completed output".utf8)
            try data.write(to: restart.output)
            try reopened.completeVideoExport(next, outputSHA256: ContentDigest.sha256(data), receipt: Data("receipt".utf8))
            try reopened.discardVideoStage(next)
            XCTAssertEqual(try reopened.cancelJob(next), .succeeded)
            XCTAssertEqual(try Data(contentsOf: destination), data)
            XCTAssertEqual(try reopened.jobState(next), .succeeded)
            XCTAssertTrue(try reopened.recoverableVideoExports(projectID: started.project.id).isEmpty)
        }
    }

    func testReopenReconcilesCrashAfterExclusivePublish() throws {
        try inFolder { root in
            let library = root.appendingPathComponent("Library")
            let destination = root.appendingPathComponent("Master.mov")
            let started = try makeReservation(library: library, destination: destination) { point in
                if point == .afterVideoPublication { throw PersistenceError.diskFull }
            }
            let staging = try started.state.reserveVideoStage(started.ticket)
            let bytes = Data("verified output".utf8)
            try bytes.write(to: staging.output)
            XCTAssertThrowsError(try started.state.completeVideoExport(started.ticket, outputSHA256: ContentDigest.sha256(bytes),
                                                                        receipt: Data("receipt".utf8)))
            XCTAssertEqual(try started.state.jobState(started.ticket), .running)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)

            let reopened = try ProjectCoordinator(root: library)
            XCTAssertEqual(try reopened.jobState(started.ticket), .succeeded)
            XCTAssertTrue(try reopened.recoverableVideoExports(projectID: started.project.id).isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: staging.output.deletingLastPathComponent().path))
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
        }
    }

    func testCancellationAndDestinationCollisionCannotPublishOrOverwrite() throws {
        try inFolder { root in
            let destination = root.appendingPathComponent("Master.mov")
            let started = try makeReservation(library: root.appendingPathComponent("Library"), destination: destination)
            let stage = try started.state.reserveVideoStage(started.ticket)
            let new = Data("pending output".utf8)
            let existing = Data("already existing output".utf8)
            try new.write(to: stage.output)
            try existing.write(to: destination)
            XCTAssertThrowsError(try started.state.completeVideoExport(started.ticket, outputSHA256: ContentDigest.sha256(new),
                                                                        receipt: Data("receipt".utf8)))
            XCTAssertEqual(try started.state.cancelJob(started.ticket), .cancelRequested)
            XCTAssertThrowsError(try started.state.completeVideoExport(started.ticket, outputSHA256: ContentDigest.sha256(new),
                                                                        receipt: Data("receipt".utf8))) {
                XCTAssertTrue($0 is CancellationError)
            }
            try started.state.failVideoExport(started.ticket, reason: "Cancelled")
            XCTAssertEqual(try started.state.jobState(started.ticket), .cancelled)
            XCTAssertEqual(try Data(contentsOf: destination), existing)
            XCTAssertThrowsError(try started.state.retryVideoExport(started.ticket))
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.output.deletingLastPathComponent().path))
        }
    }

    func testMigratingAnInterruptedVersionOneExportPreservesItsFrozenRetry() throws {
        try inFolder { root in
            let library = root.appendingPathComponent("Library")
            let destination = root.appendingPathComponent("Master.mov")
            let started = try makeReservation(library: library, destination: destination)
            let stage = try started.state.reserveVideoStage(started.ticket)
            try Data("interrupted in version one".utf8).write(to: stage.output)

            // Match the archived P2 schema while keeping the active video journal rows in the WAL.
            try markP2Schema(library)
            let migrated = try ProjectCoordinator(root: library)
            let saved = try XCTUnwrap(migrated.recoverableVideoExports(projectID: started.project.id).only)
            XCTAssertEqual(saved.ticket, started.ticket)
            XCTAssertEqual(saved.state, .interrupted)
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.output.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            let backups = try FileManager.default.contentsOfDirectory(atPath: library.appending(path: ".migration-backups").path)
            XCTAssertEqual(backups.count, 1)

            let retry = try migrated.retryVideoExport(saved.ticket)
            XCTAssertNotEqual(retry.attemptID, saved.ticket.attemptID)
            XCTAssertEqual(try migrated.jobInput(retry), started.snapshot)
        }
    }

    private func markP2Schema(_ library: URL) throws {
        var database: OpaquePointer?
        let url = library.appending(path: "themegrade.sqlite3")
        XCTAssertEqual(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        let connection = try XCTUnwrap(database)
        defer { sqlite3_close(connection) }
        let sql = "BEGIN IMMEDIATE; DROP VIEW available_blob_records; DROP TABLE independently_retained_blobs; DROP TABLE managed_copy_retirements; DROP TABLE managed_copy_retirement_origin; DROP TABLE fcpxml_return_publications; PRAGMA user_version=1; COMMIT;"
        XCTAssertEqual(sqlite3_exec(connection, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(connection)))
    }

    func testOpeningABackupLeavesTheSourceStageAndRecoversNewAttempts() throws {
        try inFolder { root in
            let library = root.appendingPathComponent("Library")
            let original = try makeReservation(library: library, destination: root.appendingPathComponent("Original.mov"))
            let originalStage = try original.state.reserveVideoStage(original.ticket)
            let originalBytes = Data("the live writer still owns these bytes".utf8)
            try originalBytes.write(to: originalStage.output)
            let backup = root.appendingPathComponent("Backup")
            try original.state.makeBackup(to: backup)

            let openedBackup = try ProjectCoordinator(root: backup)
            XCTAssertEqual(try openedBackup.jobState(original.ticket), .interrupted)
            XCTAssertEqual(try Data(contentsOf: originalStage.output), originalBytes)
            XCTAssertEqual(try original.state.jobState(original.ticket), .running)

            let fresh = try makeReservation(library: backup, destination: root.appendingPathComponent("Backup.mov"))
            let freshStage = try fresh.state.reserveVideoStage(fresh.ticket)
            try Data("unfinished export created inside the backup".utf8).write(to: freshStage.output)
            let reopened = try ProjectCoordinator(root: backup)
            XCTAssertEqual(try reopened.jobState(fresh.ticket), .interrupted)
            XCTAssertFalse(FileManager.default.fileExists(atPath: freshStage.output.path))
            XCTAssertEqual(try Data(contentsOf: originalStage.output), originalBytes)
        }
    }

    func testAStageWithAMissingFrozenSnapshotCannotBlockCommittedProjects() throws {
        try inFolder { root in
            let library = root.appendingPathComponent("Library")
            let started = try makeReservation(library: library, destination: root.appendingPathComponent("Master.mov"))
            let stage = try started.state.reserveVideoStage(started.ticket)
            let bytes = Data("unverifiable partial output".utf8)
            try bytes.write(to: stage.output)
            let digest = ContentDigest.sha256(started.snapshot)
            let blob = library.appending(path: "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)")
            try FileManager.default.removeItem(at: blob)

            let reopened = try ProjectCoordinator(root: library)
            XCTAssertEqual(try reopened.project(id: started.project.id), started.project)
            XCTAssertEqual(try reopened.jobState(started.ticket), .interrupted)
            XCTAssertThrowsError(try reopened.jobInput(started.ticket))
            XCTAssertEqual(try Data(contentsOf: stage.output), bytes)
        }
    }

    private func makeReservation(library: URL, destination: URL,
        fault: ((PersistenceCheckpoint) throws -> Void)? = nil) throws
        -> (state: ProjectCoordinator, ticket: JobTicket, snapshot: Data, project: ProjectRecord) {
        let state = try ProjectCoordinator(root: library, faultInjector: fault)
        let theme = try state.createTheme(name: "Daylight")
        let project = try state.createProject(name: "A frozen export", themeID: theme.id)
        let token = UUIDv7.make()
        let snapshot = try CanonicalJSON.encode([
            "schema_version": "1.0.0", "destination_token": token.uuidString.lowercased(),
            "project_id": project.id.uuidString.lowercased(), "project_revision": String(project.revision),
            "output_preset_id": "master_prores422hq_709"
        ])
        let job = try state.beginVideoExport(projectID: project.id, expectedRevision: project.revision,
                                             snapshot: snapshot, destination: destination, destinationToken: token)
        return (state, job, snapshot, project)
    }

    private func inFolder(_ work: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        try work(url)
    }
}

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}
