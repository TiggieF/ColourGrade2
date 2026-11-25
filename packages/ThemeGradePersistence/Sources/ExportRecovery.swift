import Darwin
import Foundation
import ThemeGradeContracts

public struct RecoverableVideoExport: Identifiable, Sendable {
    public var id: UUID { ticket.jobID }
    public let ticket: JobTicket
    public let state: JobState
    public let filename: String
}

public struct ReservedVideoStage: Sendable {
    public let parent: URL
    public let output: URL
    public let filename: String
}

extension ProjectCoordinator {
    func initializeVideoExportRecovery() throws {
        try db.script("""
            CREATE TABLE IF NOT EXISTS native_export_reservations(
                destination_token TEXT PRIMARY KEY,
                job_id TEXT NOT NULL UNIQUE REFERENCES jobs(id),
                bookmark BLOB NOT NULL,
                filename TEXT NOT NULL,
                parent_device INTEGER NOT NULL,
                parent_inode TEXT NOT NULL
            ) STRICT;
            CREATE TABLE IF NOT EXISTS native_export_stages(
                attempt_id TEXT PRIMARY KEY REFERENCES job_attempts(id),
                stage_device INTEGER NOT NULL,
                stage_inode TEXT NOT NULL,
                output_device INTEGER,
                output_inode TEXT,
                output_sha256 TEXT,
                receipt BLOB
            ) STRICT;
            """)
        let rows = try db.query("""
            SELECT j.id,j.latest_attempt_id,j.project_id,j.input_sha256,j.state FROM jobs j
            JOIN native_export_reservations r ON r.job_id=j.id
            WHERE EXISTS (SELECT 1 FROM native_export_stages s JOIN job_attempts a
                          ON a.id=s.attempt_id WHERE a.job_id=j.id)
            """)
        for row in rows {
            let ticket = try exportTicket(row)
            // A moved or unavailable destination does not prevent opening the project.
            do { _ = try reconcilePublishedVideo(ticket) }
            catch { continue }
            let attempts = try db.query("""
                SELECT a.id FROM job_attempts a JOIN native_export_stages s ON s.attempt_id=a.id
                WHERE a.job_id=?
                """, [.uuid(ticket.jobID)])
            for attempt in attempts {
                let previous = try JobTicket(jobID: ticket.jobID, attemptID: attempt.id("id"), projectID: ticket.projectID,
                                             projectRevision: ticket.projectRevision, method: ticket.method)
                try? discardVideoStage(previous)
            }
        }
    }

    public func beginVideoExport(projectID: UUID, expectedRevision: Int64, snapshot: Data,
                                 destination: URL, destinationToken: UUID) throws -> JobTicket {
        try Self.validateID(destinationToken)
        let wire = try CanonicalJSON.decode([String: JSONValue].self, from: snapshot)
        guard wire["schema_version"]?.stringValue == "1.0.0",
              wire["destination_token"]?.stringValue == destinationToken.uuidString.lowercased(),
              wire["project_id"]?.stringValue == projectID.uuidString.lowercased(),
              wire["project_revision"]?.stringValue == String(expectedRevision),
              let preset = wire["output_preset_id"]?.stringValue else {
            throw PersistenceError.invalid("Video export snapshot and destination reservation do not agree")
        }
        guard destination.isFileURL, destination.pathExtension.lowercased() == Self.videoExtension(preset) else {
            throw PersistenceError.invalid("Choose a local output with the extension required by the frozen preset")
        }
        let name = destination.lastPathComponent
        guard Self.validExportFilename(name) else {
            throw PersistenceError.invalid("Invalid local export filename")
        }
        let parent = destination.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let access = parent.startAccessingSecurityScopedResource()
        defer { if access { parent.stopAccessingSecurityScopedResource() } }
        let parentFD = try Self.openExportDirectory(parent)
        defer { close(parentFD) }
        let identity = try Self.fileIdentity(parentFD)
        try Self.requireUnusedExportName(name, parentFD: parentFD)

        let bookmark = try (try? parent.bookmarkData(options: .withSecurityScope))
            ?? parent.bookmarkData(options: .minimalBookmark)
        return try createJob(projectID: projectID, expectedRevision: expectedRevision, method: "export",
                             input: snapshot, start: true) { ticket in
            try self.verifyAppearanceExportSnapshot(wire, projectID: projectID, snapshotDigest: ContentDigest.sha256(snapshot))
            try self.db.execute("""
                INSERT INTO native_export_reservations(destination_token,job_id,bookmark,filename,parent_device,parent_inode)
                VALUES(?,?,?,?,?,?)
                """, [.uuid(destinationToken), .uuid(ticket.jobID), .blob(bookmark), .text(name),
                      .int(identity.device), .text(identity.inode)])
        }
    }

    public func recoverableVideoExports(projectID: UUID) throws -> [RecoverableVideoExport] {
        try locked {
            try db.query("""
                SELECT j.id,j.latest_attempt_id,j.project_id,j.input_sha256,j.state,r.filename
                FROM jobs j JOIN native_export_reservations r ON r.job_id=j.id
                WHERE j.project_id=? AND j.state IN ('interrupted','failed','cancelled')
                ORDER BY j.updated_at DESC,j.id DESC
                """, [.uuid(projectID)]).map { row in
                guard let state = JobState(rawValue: try row.text("state")) else {
                    throw PersistenceError.corrupt("Unknown recovered video export state")
                }
                return try RecoverableVideoExport(ticket: exportTicket(row), state: state, filename: row.text("filename"))
            }
        }
    }

    public func retryVideoExport(_ previous: JobTicket) throws -> JobTicket {
        try locked {
            if try reconcilePublishedVideo(previous) {
                throw PersistenceError.conflict("The previous export was already published and has been recovered")
            }
            try withReservedExportParent(previous) { _, fd, name in
                try Self.requireUnusedExportName(name, parentFD: fd)
            }
            return try retryJob(previous)
        }
    }

    public func reserveVideoStage(_ ticket: JobTicket) throws -> ReservedVideoStage {
        try locked {
            guard try jobState(ticket) == .running else { throw CancellationError() }
            return try withReservedExportParent(ticket) { parent, parentFD, name in
                try Self.requireUnusedExportName(name, parentFD: parentFD)
                let localName = Self.videoStageName(ticket)
                guard mkdirat(parentFD, localName, 0o700) == 0 else {
                    throw Self.exportFileError("The reserved export workspace could not be created")
                }
                do {
                    let stageFD = try Self.openVideoStage(parentFD, name: localName)
                    defer { close(stageFD) }
                    let identity = try Self.fileIdentity(stageFD)
                    try db.execute("""
                        INSERT INTO native_export_stages(attempt_id,stage_device,stage_inode) VALUES(?,?,?)
                        """, [.uuid(ticket.attemptID), .int(identity.device), .text(identity.inode)])
                    let output = parent.appendingPathComponent(localName, isDirectory: true)
                        .appendingPathComponent(name)
                    return ReservedVideoStage(parent: parent, output: output, filename: name)
                } catch {
                    _ = unlinkat(parentFD, localName, AT_REMOVEDIR)
                    throw error
                }
            }
        }
    }

    public func completeVideoExport(_ ticket: JobTicket, outputSHA256: String, receipt: Data) throws {
        try locked {
            guard try jobState(ticket) == .running else { throw CancellationError() }
            guard ContentStore.isDigest(outputSHA256), receipt.count <= 1024 * 1024 else {
                throw PersistenceError.invalid("Invalid video output completion record")
            }
            try withReservedExportParent(ticket) { _, parentFD, name in
                try Self.requireUnusedExportName(name, parentFD: parentFD)
                let row = try exportStage(ticket)
                let stageFD = try verifiedVideoStage(ticket, parentFD: parentFD, row: row)
                defer { close(stageFD) }
                let outputFD = openat(stageFD, name, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK)
                guard outputFD >= 0 else { throw Self.exportFileError("The staged video output is unavailable") }
                defer { close(outputFD) }
                let identity = try Self.fileIdentity(outputFD, regular: true)
                guard fsync(outputFD) == 0 else { throw Self.exportFileError("Could not flush the staged video") }

                // Record the file identity before the final rename. A crash after publication can
                // then finish the original attempt without overwriting or re-rendering the output.
                try db.execute("""
                    UPDATE native_export_stages SET output_device=?,output_inode=?,output_sha256=?,receipt=?
                    WHERE attempt_id=?
                    """, [.int(identity.device), .text(identity.inode), .text(outputSHA256), .blob(receipt),
                          .uuid(ticket.attemptID)])
                guard renameatx_np(stageFD, name, parentFD, name, UInt32(RENAME_EXCL)) == 0 else {
                    throw Self.exportFileError("The reserved destination could not be published")
                }
                _ = fsync(parentFD)
                try faultInjector?(.afterVideoPublication)
                guard try finishJob(ticket, output: receipt) == .succeeded else { throw CancellationError() }
            }
        }
    }

    public func failVideoExport(_ ticket: JobTicket, reason: String) throws {
        try locked {
            if try reconcilePublishedVideo(ticket) { return }
            _ = try finishJob(ticket, error: reason)
            try discardVideoStage(ticket)
        }
    }

    public func discardVideoStage(_ ticket: JobTicket) throws {
        try locked {
            guard let row = try db.query("SELECT * FROM native_export_stages WHERE attempt_id=?",
                                         [.uuid(ticket.attemptID)]).first else { return }
            try withReservedExportParent(ticket) { parent, parentFD, name in
                let stageName = Self.videoStageName(ticket)
                var directory = stat()
                if fstatat(parentFD, stageName, &directory, AT_SYMLINK_NOFOLLOW) == 0 {
                    let stageFD = try verifiedVideoStage(ticket, parentFD: parentFD, row: row)
                    defer { close(stageFD) }
                    let workspace = parent.appendingPathComponent(stageName, isDirectory: true)
                    // The encoder uses one private file and the reserved output basename.
                    // Ignore unknown entries so cleanup cannot recursively remove an unrelated tree.
                    for entry in try FileManager.default.contentsOfDirectory(atPath: workspace.path) {
                        guard entry == name || Self.encoderTemporaryName(entry, extension: (name as NSString).pathExtension) else {
                            continue
                        }
                        var item = stat()
                        if fstatat(stageFD, entry, &item, AT_SYMLINK_NOFOLLOW) == 0,
                           item.st_mode & S_IFMT == S_IFREG {
                            _ = unlinkat(stageFD, entry, 0)
                        }
                    }
                    guard unlinkat(parentFD, stageName, AT_REMOVEDIR) == 0 else {
                        throw Self.exportFileError("The export staging workspace could not be cleaned")
                    }
                } else if errno != ENOENT {
                    throw Self.exportFileError("The export staging workspace is unavailable")
                }
                try db.execute("DELETE FROM native_export_stages WHERE attempt_id=?", [.uuid(ticket.attemptID)])
            }
        }
    }

    private func reconcilePublishedVideo(_ ticket: JobTicket) throws -> Bool {
        let state = try jobState(ticket)
        guard state == .running || state == .interrupted,
              let row = try db.query("SELECT * FROM native_export_stages WHERE attempt_id=?",
                                     [.uuid(ticket.attemptID)]).first,
              let outputDevice = row["output_device"].integer, let outputInode = row["output_inode"].string,
              let expected = row["output_sha256"].string, let receipt = row["receipt"].data else { return false }
        return try withReservedExportParent(ticket) { parent, parentFD, name in
            var file = stat()
            guard fstatat(parentFD, name, &file, AT_SYMLINK_NOFOLLOW) == 0,
                  file.st_mode & S_IFMT == S_IFREG, Int64(file.st_dev) == outputDevice,
                  String(file.st_ino) == outputInode else { return false }
            let url = parent.appendingPathComponent(name)
            guard try fingerprintFile(url).digest == expected else { return false }
            if state == .running {
                return try finishJob(ticket, output: receipt) == .succeeded
            }
            return try db.transaction {
                let now = Self.timestamp()
                let result = try register(receipt, mediaType: "application/octet-stream", role: "job_output", at: now)
                try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .succeeded, now: now, output: result)
                return true
            }
        }
    }

    private func exportTicket(_ row: SQLRow) throws -> JobTicket {
        let manifest = try jsonArtifact(row.text("input_sha256")).objectValue
        return try JobTicket(jobID: row.id("id"), attemptID: row.id("latest_attempt_id"), projectID: row["project_id"].id,
                             projectRevision: manifest?["project_revision"]?.stringValue.flatMap(Int64.init), method: "export")
    }

    private func exportStage(_ ticket: JobTicket) throws -> SQLRow {
        try required("SELECT * FROM native_export_stages WHERE attempt_id=?", [.uuid(ticket.attemptID)],
                     label: "Reserved export staging workspace")
    }

    private func withReservedExportParent<T>(_ ticket: JobTicket,
        _ work: (URL, Int32, String) throws -> T) throws -> T {
        guard ticket.method == "export" else { throw PersistenceError.invalid("Expected a native video export") }
        let snapshot = try CanonicalJSON.decode([String: JSONValue].self, from: jobInput(ticket))
        let row = try required("SELECT * FROM native_export_reservations WHERE job_id=?",
                               [.uuid(ticket.jobID)], label: "Native export destination")
        guard let bookmark = row["bookmark"].data,
              snapshot["destination_token"]?.stringValue == row["destination_token"].string else {
            throw PersistenceError.corrupt("Video export destination binding does not match the frozen export")
        }
        var stale = false
        let parent: URL
        if let secured = try? URL(resolvingBookmarkData: bookmark,
                                  options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale), !stale {
            parent = secured
        } else {
            parent = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        guard !stale else { throw PersistenceError.missing("The reserved folder bookmark is stale") }
        let access = parent.startAccessingSecurityScopedResource()
        defer { if access { parent.stopAccessingSecurityScopedResource() } }
        let fd = try Self.openExportDirectory(parent)
        defer { close(fd) }
        let identity = try Self.fileIdentity(fd)
        let filename = try row.text("filename")
        guard identity.device == row["parent_device"].integer, identity.inode == row["parent_inode"].string,
              Self.validExportFilename(filename) else {
            throw PersistenceError.corrupt("The reserved export folder identity changed")
        }
        return try work(parent, fd, filename)
    }

    private func verifiedVideoStage(_ ticket: JobTicket, parentFD: Int32, row: SQLRow) throws -> Int32 {
        let stageFD = try Self.openVideoStage(parentFD, name: Self.videoStageName(ticket))
        do {
            let identity = try Self.fileIdentity(stageFD)
            guard identity.device == row["stage_device"].integer, identity.inode == row["stage_inode"].string else {
                throw PersistenceError.corrupt("The reserved export staging folder identity changed")
            }
            return stageFD
        } catch {
            close(stageFD)
            throw error
        }
    }

    private static func videoExtension(_ preset: String) -> String? {
        switch preset {
        case "master_prores422hq_709": "mov"
        case "review_h264_709": "mp4"
        default: nil
        }
    }

    private static func validExportFilename(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix(".themegrade-") && value != "." && value != ".."
            && !value.contains("/") && !value.contains("\u{0}")
    }

    private static func videoStageName(_ ticket: JobTicket) -> String {
        ".themegrade-video-stage-" + ticket.attemptID.uuidString.lowercased()
    }

    private static func encoderTemporaryName(_ value: String, extension suffix: String) -> Bool {
        let prefix = ".themegrade-export-"
        guard value.hasPrefix(prefix), (value as NSString).pathExtension == suffix else { return false }
        let stem = (value as NSString).deletingPathExtension
        return UUID(uuidString: String(stem.dropFirst(prefix.count))) != nil
    }

    private static func openExportDirectory(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
        guard fd >= 0 else { throw exportFileError("The reserved folder is unavailable") }
        return fd
    }

    private static func openVideoStage(_ parentFD: Int32, name: String) throws -> Int32 {
        let fd = openat(parentFD, name, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
        guard fd >= 0 else { throw exportFileError("The reserved workspace is unavailable") }
        return fd
    }

    private static func fileIdentity(_ fd: Int32, regular: Bool = false) throws -> (device: Int64, inode: String) {
        var file = stat()
        guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == (regular ? S_IFREG : S_IFDIR) else {
            throw exportFileError("The reserved export object is unavailable")
        }
        return (Int64(file.st_dev), String(file.st_ino))
    }

    private static func requireUnusedExportName(_ name: String, parentFD: Int32) throws {
        var file = stat()
        if fstatat(parentFD, name, &file, AT_SYMLINK_NOFOLLOW) == 0 {
            throw PersistenceError.conflict("The reserved export destination already exists. Choose an unused filename.")
        }
        guard errno == ENOENT else { throw exportFileError("The reserved export destination cannot be checked") }
    }

    private static func exportFileError(_ explanation: String) -> PersistenceError {
        errno == ENOSPC ? .diskFull : .invalid(explanation)
    }
}
