import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeMedia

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

private enum NativeFileExportKind {
    case video, still

    init?(preset: String) {
        switch preset {
        case "master_prores422hq_709", "review_h264_709": self = .video
        default:
            guard StillExportPreset(rawValue: preset) != nil else { return nil }
            self = .still
        }
    }

    func acceptsExtension(_ suffix: String, preset: String) -> Bool {
        switch self {
        case .video:
            suffix == (preset == "master_prores422hq_709" ? "mov" : "mp4")
        case .still:
            suffix == StillExportPreset(rawValue: preset)?.fileExtension || (preset == StillExportPreset.jpeg.rawValue && suffix == "jpeg")
        }
    }

    func stageName(_ ticket: JobTicket) -> String {
        let prefix = self == .video ? ".themegrade-video-stage-" : ".themegrade-still-stage-"
        return prefix + ticket.attemptID.uuidString.lowercased()
    }
}

extension ProjectCoordinator {
    func recoverNativeFileExports() throws {
        let rows = try db.query("""
            SELECT j.id,j.latest_attempt_id,j.project_id,j.input_sha256,j.state FROM jobs j
            JOIN native_export_reservations r ON r.job_id=j.id
            WHERE EXISTS (SELECT 1 FROM native_export_stages s JOIN job_attempts a
                          ON a.id=s.attempt_id WHERE a.job_id=j.id)
            """)
        for row in rows {
            // An unavailable input or destination does not prevent opening the project.
            guard let ticket = try? exportTicket(row),
                  let preset = try? reservedExportPreset(ticket),
                  let kind = NativeFileExportKind(preset: preset) else { continue }
            do { _ = try reconcilePublishedExport(ticket, kind: kind) }
            catch { continue }
            let attempts = try db.query("""
                SELECT a.id FROM job_attempts a JOIN native_export_stages s ON s.attempt_id=a.id
                WHERE a.job_id=?
                """, [.uuid(ticket.jobID)])
            for attempt in attempts {
                let previous = try JobTicket(jobID: ticket.jobID, attemptID: attempt.id("id"), projectID: ticket.projectID,
                                             projectRevision: ticket.projectRevision, method: ticket.method)
                try? discardExportStage(previous, kind: kind)
            }
        }
    }

    public func beginVideoExport(projectID: UUID, expectedRevision: Int64, snapshot: Data,
                                 destination: URL, destinationToken: UUID) throws -> JobTicket {
        try beginNativeFileExport(projectID: projectID, expectedRevision: expectedRevision, snapshot: snapshot,
                                  destination: destination, destinationToken: destinationToken, kind: .video)
    }

    public func beginStillExport(projectID: UUID, expectedRevision: Int64, snapshot: Data,
                                 destination: URL, destinationToken: UUID) throws -> JobTicket {
        try beginNativeFileExport(projectID: projectID, expectedRevision: expectedRevision, snapshot: snapshot,
                                  destination: destination, destinationToken: destinationToken, kind: .still)
    }

    private func beginNativeFileExport(projectID: UUID, expectedRevision: Int64, snapshot: Data, destination: URL,
                                      destinationToken: UUID, kind: NativeFileExportKind) throws -> JobTicket {
        try Self.validateID(destinationToken)
        let wire = try CanonicalJSON.decode([String: JSONValue].self, from: snapshot)
        guard wire["schema_version"]?.stringValue == "1.0.0",
              wire["destination_token"]?.stringValue == destinationToken.uuidString.lowercased(),
              wire["project_id"]?.stringValue == projectID.uuidString.lowercased(),
              wire["project_revision"]?.stringValue == String(expectedRevision),
              let preset = wire["output_preset_id"]?.stringValue, NativeFileExportKind(preset: preset) == kind else {
            throw PersistenceError.invalid("Export snapshot and destination reservation do not agree")
        }
        guard destination.isFileURL, kind.acceptsExtension(destination.pathExtension.lowercased(), preset: preset) else {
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
        try Self.requireUnusedExportName(name, parentFD: parentFD, kind: kind)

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
                JOIN projects p ON p.id=j.project_id
                WHERE p.id=? AND p.deleted_at IS NULL AND j.state IN ('interrupted','failed','cancelled')
                    AND (lower(r.filename) LIKE '%.mov' OR lower(r.filename) LIKE '%.mp4')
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
            if let owner = previous.projectID { _ = try project(id: owner) }
            if try reconcilePublishedExport(previous, kind: .video) {
                throw PersistenceError.conflict("The previous export was already published and has been recovered")
            }
            try withReservedExportParent(previous, kind: .video) { _, fd, name in
                try Self.requireUnusedExportName(name, parentFD: fd, kind: .video)
            }
            return try retryJob(previous)
        }
    }

    public func reserveVideoStage(_ ticket: JobTicket) throws -> ReservedVideoStage {
        let stage = try reserveExportStage(ticket, kind: .video)
        return ReservedVideoStage(parent: stage.parent, output: stage.output, filename: stage.filename)
    }

    public func reserveStillStage(_ ticket: JobTicket) throws -> URL {
        try reserveExportStage(ticket, kind: .still).output
    }

    private func reserveExportStage(_ ticket: JobTicket, kind: NativeFileExportKind) throws
        -> (parent: URL, output: URL, filename: String) {
        try locked {
            guard try jobState(ticket) == .running else { throw CancellationError() }
            return try withReservedExportParent(ticket, kind: kind) { parent, parentFD, name in
                try Self.requireUnusedExportName(name, parentFD: parentFD, kind: kind)
                let localName = kind.stageName(ticket)
                guard mkdirat(parentFD, localName, 0o700) == 0 else {
                    throw Self.exportFileError("The reserved export workspace could not be created")
                }
                do {
                    let stageFD = try Self.openExportStage(parentFD, name: localName)
                    defer { close(stageFD) }
                    let identity = try Self.fileIdentity(stageFD)
                    try db.execute("""
                        INSERT INTO native_export_stages(attempt_id,stage_device,stage_inode) VALUES(?,?,?)
                        """, [.uuid(ticket.attemptID), .int(identity.device), .text(identity.inode)])
                    let output = parent.appendingPathComponent(localName, isDirectory: true)
                        .appendingPathComponent(name)
                    return (parent, output, name)
                } catch {
                    _ = unlinkat(parentFD, localName, AT_REMOVEDIR)
                    throw error
                }
            }
        }
    }

    public func completeVideoExport(_ ticket: JobTicket, outputSHA256: String, receipt: Data) throws {
        try completeNativeFileExport(ticket, kind: .video, outputSHA256: outputSHA256, receipt: receipt)
    }

    public func completeStillExport(_ ticket: JobTicket, outputSHA256: String) throws {
        let preset = try reservedStillPreset(ticket)
        let receipt = try CanonicalJSON.encode(JSONValue.object([
            "output_sha256": .string(outputSHA256), "preset_id": .string(preset)
        ]))
        try completeNativeFileExport(ticket, kind: .still, outputSHA256: outputSHA256, receipt: receipt)
        try? discardExportStage(ticket, kind: .still)
    }

    private func completeNativeFileExport(_ ticket: JobTicket, kind: NativeFileExportKind,
                                          outputSHA256: String, receipt: Data) throws {
        try locked {
            guard try jobState(ticket) == .running else { throw CancellationError() }
            guard ContentStore.isDigest(outputSHA256), receipt.count <= 1024 * 1024 else {
                throw PersistenceError.invalid("Invalid native file output completion record")
            }
            try withReservedExportParent(ticket, kind: kind) { _, parentFD, name in
                try Self.requireUnusedExportName(name, parentFD: parentFD, kind: kind)
                let row = try exportStage(ticket)
                let stageFD = try verifiedExportStage(ticket, kind: kind, parentFD: parentFD, row: row)
                defer { close(stageFD) }
                let outputFD = openat(stageFD, name, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK)
                guard outputFD >= 0 else { throw Self.exportFileError("The staged export output is unavailable") }
                defer { close(outputFD) }
                let identity = try Self.fileIdentity(outputFD, regular: true)
                if kind == .still {
                    var file = stat()
                    guard fstat(outputFD, &file) == 0, file.st_nlink == 1,
                          try fingerprintOpenFile(outputFD).digest == outputSHA256 else {
                        throw PersistenceError.conflict("The staged still image does not match the encoded bytes")
                    }
                }
                guard fsync(outputFD) == 0 else { throw Self.exportFileError("Could not flush the staged export") }

                // Record the file identity before the final rename. A crash after publication can
                // then finish the original attempt without overwriting or re-rendering the output.
                try db.execute("""
                    UPDATE native_export_stages SET output_device=?,output_inode=?,output_sha256=?,receipt=?
                    WHERE attempt_id=?
                    """, [.int(identity.device), .text(identity.inode), .text(outputSHA256), .blob(receipt),
                          .uuid(ticket.attemptID)])
                if kind == .still {
                    try faultInjector?(.beforeStillPublication)
                    var current = stat()
                    guard fstatat(stageFD, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
                          Int64(current.st_dev) == identity.device, String(current.st_ino) == identity.inode,
                          current.st_nlink == 1 else {
                        throw PersistenceError.conflict("The staged still changed before publication")
                    }
                }
                guard renameatx_np(stageFD, name, parentFD, name, UInt32(RENAME_EXCL)) == 0 else {
                    if errno == EEXIST && kind == .still {
                        throw StillMediaError.exportFailed("Choose an unused export filename.")
                    }
                    throw Self.exportFileError("The reserved destination could not be published")
                }
                _ = fsync(parentFD)
                if kind == .video { try faultInjector?(.afterVideoPublication) }
                guard try finishJob(ticket, output: receipt) == .succeeded else { throw CancellationError() }
            }
        }
    }

    public func failVideoExport(_ ticket: JobTicket, reason: String) throws {
        try locked {
            if try reconcilePublishedExport(ticket, kind: .video) { return }
            _ = try finishJob(ticket, error: reason)
            try discardVideoStage(ticket)
        }
    }

    public func failStillExport(_ ticket: JobTicket, reason: String) throws -> JobState {
        try locked {
            _ = try reservedStillPreset(ticket)
            let state = try reconcilePublishedExport(ticket, kind: .still)
                ? .succeeded : finishJob(ticket, error: reason)
            try? discardExportStage(ticket, kind: .still)
            return state
        }
    }

    public func discardVideoStage(_ ticket: JobTicket) throws {
        try discardExportStage(ticket, kind: .video)
    }

    private func discardExportStage(_ ticket: JobTicket, kind: NativeFileExportKind) throws {
        try locked {
            guard !detachedExportAttempts.contains(ticket.attemptID),
                  let row = try db.query("SELECT * FROM native_export_stages WHERE attempt_id=?",
                                         [.uuid(ticket.attemptID)]).first else { return }
            try withReservedExportParent(ticket, kind: kind) { parent, parentFD, name in
                let stageName = kind.stageName(ticket)
                var directory = stat()
                if fstatat(parentFD, stageName, &directory, AT_SYMLINK_NOFOLLOW) == 0 {
                    let stageFD = try verifiedExportStage(ticket, kind: kind, parentFD: parentFD, row: row)
                    defer { close(stageFD) }
                    let workspace = parent.appendingPathComponent(stageName, isDirectory: true)
                    // The video encoder may leave its temporary file alongside the reserved output.
                    // Leave unknown entries in place instead of recursively removing the directory.
                    let entries = kind == .still ? [name] : try FileManager.default.contentsOfDirectory(atPath: workspace.path)
                    for entry in entries {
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

    private func reconcilePublishedExport(_ ticket: JobTicket, kind: NativeFileExportKind) throws -> Bool {
        guard !detachedExportAttempts.contains(ticket.attemptID) else { return false }
        let state = try jobState(ticket)
        // A cancellation requested after a still was renamed cannot undo its publication.
        guard state == .running || state == .interrupted || (kind == .still && state == .cancelRequested),
              let row = try db.query("SELECT * FROM native_export_stages WHERE attempt_id=?",
                                     [.uuid(ticket.attemptID)]).first,
              let outputDevice = row["output_device"].integer, let outputInode = row["output_inode"].string,
              let expected = row["output_sha256"].string, let receipt = row["receipt"].data else { return false }
        return try withReservedExportParent(ticket, kind: kind) { _, parentFD, name in
            let fd = openat(parentFD, name, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK)
            guard fd >= 0 else {
                if errno == ENOENT || errno == ELOOP { return false }
                throw Self.exportFileError("The published export could not be inspected")
            }
            defer { close(fd) }
            var file = stat()
            guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
                  Int64(file.st_dev) == outputDevice, String(file.st_ino) == outputInode,
                  try fingerprintOpenFile(fd).digest == expected else { return false }
            if kind == .still {
                // A link to the staged inode at the destination cannot stand in for an exclusive rename.
                let stageName = kind.stageName(ticket)
                var directory = stat()
                if fstatat(parentFD, stageName, &directory, AT_SYMLINK_NOFOLLOW) == 0 {
                    let stageFD = try verifiedExportStage(ticket, kind: kind, parentFD: parentFD, row: row)
                    defer { close(stageFD) }
                    var stillStaged = stat()
                    if fstatat(stageFD, name, &stillStaged, AT_SYMLINK_NOFOLLOW) == 0 { return false }
                    guard errno == ENOENT else { throw Self.exportFileError("The staged still could not be inspected") }
                } else if errno != ENOENT {
                    throw Self.exportFileError("The reserved export workspace could not be inspected")
                }
            }
            var confirmed = stat()
            guard fstatat(parentFD, name, &confirmed, AT_SYMLINK_NOFOLLOW) == 0,
                  confirmed.st_dev == file.st_dev, confirmed.st_ino == file.st_ino else { return false }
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

    private func reservedExportPreset(_ ticket: JobTicket) throws -> String {
        let snapshot = try CanonicalJSON.decode([String: JSONValue].self, from: jobInput(ticket))
        guard let preset = snapshot["output_preset_id"]?.stringValue else {
            throw PersistenceError.corrupt("The frozen export preset is missing")
        }
        return preset
    }

    private func reservedStillPreset(_ ticket: JobTicket) throws -> String {
        let preset = try reservedExportPreset(ticket)
        guard NativeFileExportKind(preset: preset) == .still else {
            throw PersistenceError.invalid("Expected a reserved still export")
        }
        return preset
    }

    private func withReservedExportParent<T>(_ ticket: JobTicket, kind: NativeFileExportKind,
        _ work: (URL, Int32, String) throws -> T) throws -> T {
        guard ticket.method == "export" else { throw PersistenceError.invalid("Expected a native file export") }
        let snapshot = try CanonicalJSON.decode([String: JSONValue].self, from: jobInput(ticket))
        guard let preset = snapshot["output_preset_id"]?.stringValue, NativeFileExportKind(preset: preset) == kind else {
            throw PersistenceError.invalid("The frozen preset does not match the native export kind")
        }
        let row = try required("SELECT * FROM native_export_reservations WHERE job_id=?",
                               [.uuid(ticket.jobID)], label: "Native export destination")
        guard let bookmark = row["bookmark"].data,
              snapshot["destination_token"]?.stringValue == row["destination_token"].string else {
            throw PersistenceError.corrupt("Destination binding does not match the frozen export")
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

    private func verifiedExportStage(_ ticket: JobTicket, kind: NativeFileExportKind, parentFD: Int32,
                                     row: SQLRow) throws -> Int32 {
        let stageFD = try Self.openExportStage(parentFD, name: kind.stageName(ticket))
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

    private static func validExportFilename(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix(".themegrade-") && value != "." && value != ".."
            && !value.contains("/") && !value.contains("\u{0}")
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

    private static func openExportStage(_ parentFD: Int32, name: String) throws -> Int32 {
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

    private static func requireUnusedExportName(_ name: String, parentFD: Int32, kind: NativeFileExportKind) throws {
        var file = stat()
        if fstatat(parentFD, name, &file, AT_SYMLINK_NOFOLLOW) == 0 {
            if kind == .still { throw StillMediaError.exportFailed("Choose an unused export filename.") }
            throw PersistenceError.conflict("The reserved export destination already exists. Choose an unused filename.")
        }
        guard errno == ENOENT else { throw exportFileError("The reserved export destination cannot be checked") }
    }

    private static func exportFileError(_ explanation: String) -> PersistenceError {
        errno == ENOSPC ? .diskFull : .invalid(explanation)
    }
}
