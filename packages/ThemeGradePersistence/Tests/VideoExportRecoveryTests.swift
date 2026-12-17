import CSQLite
import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import XCTest

final class VideoExportRecoveryTests: XCTestCase {
    func testReservedMovieCannotBypassVerifiedPublicationWithGenericCompletion() throws {
        try inFolder { root in
            let destination = root.appending(path: "Master.mov")
            let attempt = try makeReservation(library: root.appending(path: "Library"), destination: destination)
            let state = try attempt.state
            let ticket = attempt.ticket
            let encoded = try makeMovie(root.appending(path: "Encoded.mov"))
            let receipt = try videoReceipt(encoded)
            let stage = try state.reserveVideoStage(ticket)
            try encoded.dropLast(17).write(to: stage.output)
            XCTAssertThrowsError(try state.finishJob(ticket, output: receipt))
            XCTAssertThrowsError(try state.finishJob(ticket))
            XCTAssertEqual(try state.jobState(ticket), .running)
            XCTAssertNil(try state.jobOutput(ticket))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            try state.failVideoExport(ticket, reason: "Truncated video")
            XCTAssertEqual(try state.jobState(ticket), .failed)
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.output.path))
        }
    }

    func testEncodedMoviesRequireTheActualStagedDigest() throws {
        for suffix in ["mov", "mp4"] {
            try inFolder { root in
                let source = root.appending(path: "Fixture.\(suffix)")
                let encoded = try makeMovie(source)
                let digest = ContentDigest.sha256(encoded)
                let receipt = try videoReceipt(encoded)
                var changed = encoded
                changed[encoded.count / 2] ^= 1
                let variants = [Data(encoded.dropLast(17)), changed, encoded]
                for (index, data) in variants.enumerated() {
                    let destination = root.appending(path: "Output-\(index).\(suffix)")
                    let library = root.appending(path: "Library-\(index)")
                    var attempt = try makeReservation(library: library, destination: destination)
                    let stage = try attempt.state.reserveVideoStage(attempt.ticket)
                    try data.write(to: stage.output)
                    if data == encoded {
                        try attempt.state.completeVideoExport(attempt.ticket, outputSHA256: digest, receipt: receipt)
                        try attempt.state.discardVideoStage(attempt.ticket)
                        attempt.owner = nil
                        let reopened = try ProjectCoordinator(root: library)
                        XCTAssertEqual(try reopened.jobState(attempt.ticket), .succeeded)
                        let result = try XCTUnwrap(reopened.jobOutput(attempt.ticket))
                        let wire = try CanonicalJSON.decode([String: String].self, from: result)
                        XCTAssertEqual(wire["output_sha256"], ContentDigest.sha256(try Data(contentsOf: destination)))
                    } else {
                        XCTAssertThrowsError(try attempt.state.completeVideoExport(attempt.ticket,
                            outputSHA256: digest, receipt: receipt), "\(suffix) variant \(index)")
                        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
                        XCTAssertNil(try attempt.state.jobOutput(attempt.ticket))
                        XCTAssertEqual(try attempt.state.jobState(attempt.ticket), .running)
                    }
                }
                XCTAssertEqual(try Data(contentsOf: source), encoded)
            }
        }
    }

    func testSecondCoordinatorCannotActOnAnotherWritersStage() throws {
        try inFolder { root in
            let library = root.appending(path: "Library")
            let destination = root.appending(path: "Master.mov")
            let attempt = try makeReservation(library: library, destination: destination)
            let observer = try ProjectCoordinator(root: library)
            let ticket = attempt.ticket
            XCTAssertThrowsError(try observer.reserveVideoStage(ticket))
            let stage = try attempt.state.reserveVideoStage(ticket)
            let bytes = Data("belongs to the live writer".utf8)
            try bytes.write(to: stage.output)
            let digest = ContentDigest.sha256(bytes)
            let verified = try VerifiedExportFile(staged: stage.output, expectedSHA256: digest)
            let receipt = try videoReceipt(bytes)
            XCTAssertThrowsError(try observer.completeVideoExport(ticket, outputSHA256: digest, receipt: receipt))
            XCTAssertThrowsError(try observer.completeVideoExport(ticket, verified: verified, receipt: receipt))
            XCTAssertThrowsError(try observer.discardVideoStage(ticket))
            XCTAssertThrowsError(try observer.failVideoExport(ticket, reason: "Foreign request"))
            XCTAssertEqual(try observer.jobState(ticket), .running)
            XCTAssertNil(try observer.jobOutput(ticket))
            XCTAssertEqual(try Data(contentsOf: stage.output), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            try attempt.state.completeVideoExport(ticket, verified: verified, receipt: receipt)
            try attempt.state.discardVideoStage(ticket)
            XCTAssertEqual(try observer.jobState(ticket), .succeeded)
            XCTAssertEqual(try observer.jobOutput(ticket), receipt)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
        }
    }

    func testChangesBetweenVerificationAndRenameCannotSucceed() throws {
        enum Interruption: CaseIterable {
            case sameLengthWrite, identicalReplacement, linkAtDestination, destinationCollision, diskFull, cancelled
        }
        for interruption in Interruption.allCases {
            try inFolder { root in
                let destination = root.appending(path: "Master.mov")
                let bytes = Data("verified output".utf8)
                let unrelated = Data("existing output".utf8)
                var staged: URL?
                weak var owner: ProjectCoordinator?
                var ticket: JobTicket?
                var reached = false
                let attempt = try makeReservation(library: root.appending(path: "Library"),
                                                  destination: destination) { point in
                    guard point == .beforeVideoPublication else { return }
                    reached = true
                    let output = try XCTUnwrap(staged)
                    switch interruption {
                    case .sameLengthWrite:
                        let file = try FileHandle(forWritingTo: output)
                        try file.write(contentsOf: unrelated)
                        try file.close()
                    case .identicalReplacement:
                        // Content alone would allow this. The descriptor must still name the staged inode.
                        try bytes.write(to: output, options: .atomic)
                    case .linkAtDestination:
                        try FileManager.default.linkItem(at: output, to: destination)
                    case .destinationCollision:
                        try unrelated.write(to: destination)
                    case .diskFull:
                        throw PersistenceError.diskFull
                    case .cancelled:
                        let state = try XCTUnwrap(owner)
                        XCTAssertEqual(try state.cancelJob(XCTUnwrap(ticket)), .cancelRequested)
                    }
                }
                owner = try attempt.state
                ticket = attempt.ticket
                let stage = try attempt.state.reserveVideoStage(attempt.ticket)
                staged = stage.output
                try bytes.write(to: stage.output)
                let verified = try VerifiedExportFile(staged: stage.output, expectedSHA256: ContentDigest.sha256(bytes))
                XCTAssertThrowsError(try attempt.state.completeVideoExport(attempt.ticket, verified: verified,
                    receipt: videoReceipt(bytes)), "\(interruption)") { error in
                    if interruption == .cancelled { XCTAssertTrue(error is CancellationError) }
                }
                XCTAssertTrue(reached)
                try attempt.state.failVideoExport(attempt.ticket, reason: "Interrupted during publication")
                XCTAssertNil(try attempt.state.jobOutput(attempt.ticket))
                XCTAssertEqual(try attempt.state.jobState(attempt.ticket), interruption == .cancelled ? .cancelled : .failed)
                XCTAssertFalse(FileManager.default.fileExists(atPath: stage.output.deletingLastPathComponent().path))
                switch interruption {
                case .linkAtDestination: XCTAssertEqual(try Data(contentsOf: destination), bytes)
                case .destinationCollision: XCTAssertEqual(try Data(contentsOf: destination), unrelated)
                default: XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
                }
            }
        }
    }

    func testCrashAfterJournalBeforeRenameDoesNotCountAsPublication() throws {
        try inFolder { root in
            let library = root.appending(path: "Library")
            let destination = root.appending(path: "Master.mov")
            let bytes = Data("unpublished output".utf8)
            var attempt = try makeReservation(library: library, destination: destination) { point in
                if point == .beforeVideoPublication { throw PersistenceError.diskFull }
            }
            let stage = try attempt.state.reserveVideoStage(attempt.ticket)
            try bytes.write(to: stage.output)
            XCTAssertThrowsError(try attempt.state.completeVideoExport(attempt.ticket,
                outputSHA256: ContentDigest.sha256(bytes), receipt: videoReceipt(bytes)))
            XCTAssertEqual(try attempt.state.jobState(attempt.ticket), .running)
            XCTAssertEqual(try Data(contentsOf: stage.output), bytes)
            attempt.owner = nil
            let reopened = try ProjectCoordinator(root: library)
            XCTAssertEqual(try reopened.jobState(attempt.ticket), .interrupted)
            XCTAssertNil(try reopened.jobOutput(attempt.ticket))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.output.deletingLastPathComponent().path))
        }
    }

    func testMismatchedReceiptAndChangedPublishedBytesCannotBecomeSuccess() throws {
        try inFolder { root in
            let destination = root.appending(path: "Master.mov")
            let bytes = Data("encoded output".utf8)
            let changed = Data("changed output".utf8)
            let attempt = try makeReservation(library: root.appending(path: "Library"),
                                              destination: destination) { point in
                if point == .afterVideoPublication {
                    let file = try FileHandle(forWritingTo: destination)
                    try file.write(contentsOf: changed)
                    try file.close()
                    throw PersistenceError.diskFull
                }
            }
            let stage = try attempt.state.reserveVideoStage(attempt.ticket)
            try bytes.write(to: stage.output)
            let verified = try VerifiedExportFile(staged: stage.output, expectedSHA256: ContentDigest.sha256(bytes))
            XCTAssertThrowsError(try attempt.state.completeVideoExport(attempt.ticket, verified: verified,
                                                                       receipt: videoReceipt(changed)))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertNil(try attempt.state.jobOutput(attempt.ticket))
            XCTAssertThrowsError(try attempt.state.completeVideoExport(attempt.ticket, verified: verified,
                                                                       receipt: videoReceipt(bytes)))
            try attempt.state.failVideoExport(attempt.ticket, reason: "Interrupted after rename")
            XCTAssertEqual(try attempt.state.jobState(attempt.ticket), .failed)
            XCTAssertNil(try attempt.state.jobOutput(attempt.ticket))
            XCTAssertEqual(try Data(contentsOf: destination), changed)
        }
    }

    private func videoReceipt(_ bytes: Data) throws -> Data {
        try CanonicalJSON.encode(["output_sha256": ContentDigest.sha256(bytes)])
    }

    private func makeMovie(_ destination: URL) throws -> Data {
        let candidates = [ProcessInfo.processInfo.environment["THEMEGRADE_FFMPEG"],
                          "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].compactMap { $0 }
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("FFmpeg is unavailable for the ProRes and H.264 fixtures.")
        }
        let codec = destination.pathExtension == "mov"
            ? ["-c:v", "prores_ks", "-profile:v", "3", "-pix_fmt", "yuv422p10le"]
            : ["-c:v", "libx264", "-pix_fmt", "yuv420p"]
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-nostdin", "-loglevel", "error", "-f", "lavfi", "-i",
            "testsrc2=size=64x64:rate=24", "-frames:v", "3"] + codec + [destination.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return try Data(contentsOf: destination)
    }

    func testReopenRemovesInterruptedStageAndRetryKeepsTheSameFrozenJob() throws {
        try inFolder { root in
            let library = root.appendingPathComponent("Library")
            let destination = root.appendingPathComponent("Master.mov")
            var started = try makeReservation(library: library, destination: destination)
            let staging = try started.state.reserveVideoStage(started.ticket)
            try Data("interrupted".utf8).write(to: staging.output)
            let scratch = staging.output.deletingLastPathComponent().appendingPathComponent(
                ".themegrade-export-" + UUID().uuidString.lowercased() + ".mov")
            try Data("writer temporary data".utf8).write(to: scratch)
            let firstAttempt = started.ticket.attemptID

            started.owner = nil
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
            try reopened.completeVideoExport(next, outputSHA256: ContentDigest.sha256(data), receipt: videoReceipt(data))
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
            var started = try makeReservation(library: library, destination: destination) { point in
                if point == .afterVideoPublication { throw PersistenceError.diskFull }
            }
            let staging = try started.state.reserveVideoStage(started.ticket)
            let bytes = Data("verified output".utf8)
            try bytes.write(to: staging.output)
            XCTAssertThrowsError(try started.state.completeVideoExport(started.ticket, outputSHA256: ContentDigest.sha256(bytes),
                                                                        receipt: videoReceipt(bytes)))
            XCTAssertEqual(try started.state.jobState(started.ticket), .running)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)

            started.owner = nil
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
                                                                        receipt: videoReceipt(new)))
            XCTAssertEqual(try started.state.cancelJob(started.ticket), .cancelRequested)
            XCTAssertThrowsError(try started.state.completeVideoExport(started.ticket, outputSHA256: ContentDigest.sha256(new),
                                                                        receipt: videoReceipt(new))) {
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
            var started = try makeReservation(library: library, destination: destination)
            let stage = try started.state.reserveVideoStage(started.ticket)
            try Data("interrupted in version one".utf8).write(to: stage.output)

            // Match the archived P2 schema with an abandoned export reservation.
            try markP2Schema(library)
            started.owner = nil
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
        let sql = "BEGIN IMMEDIATE; \(withoutVersionFive) DROP TABLE styles; DROP VIEW available_blob_records; DROP TABLE independently_retained_blobs; DROP TABLE managed_copy_retirements; DROP TABLE managed_copy_retirement_origin; DROP TABLE fcpxml_return_publications; PRAGMA user_version=1; COMMIT;"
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

            var fresh = try makeReservation(library: backup, destination: root.appendingPathComponent("Backup.mov"))
            let freshStage = try fresh.state.reserveVideoStage(fresh.ticket)
            try Data("unfinished export created inside the backup".utf8).write(to: freshStage.output)
            fresh.owner = nil
            let reopened = try ProjectCoordinator(root: backup)
            XCTAssertEqual(try reopened.jobState(fresh.ticket), .interrupted)
            XCTAssertFalse(FileManager.default.fileExists(atPath: freshStage.output.path))
            XCTAssertEqual(try Data(contentsOf: originalStage.output), originalBytes)
        }
    }

    func testAStageWithAMissingFrozenSnapshotCannotBlockCommittedProjects() throws {
        try inFolder { root in
            let library = root.appendingPathComponent("Library")
            var started = try makeReservation(library: library, destination: root.appendingPathComponent("Master.mov"))
            let stage = try started.state.reserveVideoStage(started.ticket)
            let bytes = Data("unverifiable partial output".utf8)
            try bytes.write(to: stage.output)
            let digest = ContentDigest.sha256(started.snapshot)
            let blob = library.appending(path: "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)")
            try FileManager.default.removeItem(at: blob)

            started.owner = nil
            let reopened = try ProjectCoordinator(root: library)
            XCTAssertEqual(try reopened.project(id: started.project.id), started.project)
            XCTAssertEqual(try reopened.jobState(started.ticket), .interrupted)
            XCTAssertThrowsError(try reopened.jobInput(started.ticket))
            XCTAssertEqual(try Data(contentsOf: stage.output), bytes)
        }
    }

    private struct Reservation {
        var owner: ProjectCoordinator?
        let ticket: JobTicket
        let snapshot: Data
        let project: ProjectRecord

        var state: ProjectCoordinator { get throws { try XCTUnwrap(owner) } }
    }

    private func makeReservation(library: URL, destination: URL,
        fault: ((PersistenceCheckpoint) throws -> Void)? = nil) throws -> Reservation {
        let state = try ProjectCoordinator(root: library, faultInjector: fault)
        let theme = try state.createTheme(name: "Daylight")
        let project = try state.createProject(name: "A frozen export", themeID: theme.id)
        let token = UUIDv7.make()
        let snapshot = try CanonicalJSON.encode([
            "schema_version": "1.0.0", "destination_token": token.uuidString.lowercased(),
            "project_id": project.id.uuidString.lowercased(), "project_revision": String(project.revision),
            "output_preset_id": destination.pathExtension == "mp4" ? "review_h264_709" : "master_prores422hq_709"
        ])
        let job = try state.beginVideoExport(projectID: project.id, expectedRevision: project.revision,
                                             snapshot: snapshot, destination: destination, destinationToken: token)
        return Reservation(owner: state, ticket: job, snapshot: snapshot, project: project)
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
