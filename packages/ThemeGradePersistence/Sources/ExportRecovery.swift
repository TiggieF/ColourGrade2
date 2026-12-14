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

/// Hash on the encoder task, then keep the same inode pinned through publication.
/// Only the small journal update and final name checks require the library lock.
public final class VerifiedExportFile: Sendable {
    fileprivate let digest: String
    fileprivate let metadata: stat
    private let descriptor: Int32

    public convenience init(staged: URL, expectedSHA256: String) throws {
        guard staged.isFileURL else { throw PersistenceError.invalid("Expected a local staged export") }
        let fd = open(staged.path, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK)
        try self.init(owning: fd, expectedSHA256: expectedSHA256)
    }

    fileprivate init(owning fd: Int32, expectedSHA256: String) throws {
        guard fd >= 0 else { throw PersistenceError.missing("The staged export output is unavailable") }
        do {
            try Task.checkCancellation()
            var before = stat()
            guard ContentStore.isDigest(expectedSHA256),
                  fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
                  before.st_nlink == 1, before.st_size > 0 else {
                throw PersistenceError.invalid("Expected a nonempty single-link staged export and SHA-256")
            }
            guard fsync(fd) == 0 else {
                throw errno == ENOSPC ? PersistenceError.diskFull : .invalid("Could not flush the staged export")
            }
            let result = try ProjectCoordinator.fingerprintOpenFile(fd)
            var after = stat()
            guard result.digest == expectedSHA256, fstat(fd, &after) == 0, Self.unchanged(before, after) else {
                throw PersistenceError.conflict("The staged export does not match the encoded bytes")
            }
            digest = result.digest
            metadata = after
            descriptor = fd
        } catch {
            close(fd)
            throw error
        }
    }

    deinit { close(descriptor) }

    fileprivate func checkName(_ name: String, parentFD: Int32, renamed: Bool = false) throws {
        var current = stat(), entry = stat()
        guard fstat(descriptor, &current) == 0,
              Self.unchanged(metadata, current, renamed: renamed),
              fstatat(parentFD, name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              Self.unchanged(current, entry) else {
            throw PersistenceError.conflict("The verified export changed during publication")
        }
    }

    fileprivate static func unchanged(_ a: stat, _ b: stat, renamed: Bool = false) -> Bool {
        // Rename can update ctime. A change to mtime or size is never expected.
        b.st_mode & S_IFMT == S_IFREG && b.st_nlink == 1 &&
            a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
            a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
            (renamed || (a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec))
    }
}

private enum NativeFileExportKind {
    case video, still, lut

    init?(preset: String) {
        switch preset {
        case "master_prores422hq_709", "review_h264_709": self = .video
        case "lut_cube_global": self = .lut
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
        case .lut:
            true
        }
    }

    func stageName(_ ticket: JobTicket) -> String {
        let prefix: String
        switch self {
        case .video: prefix = ".themegrade-video-stage-"
        case .still: prefix = ".themegrade-still-stage-"
        case .lut: prefix = ".themegrade-lut-stage-"
        }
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

    public func beginLUTExport(projectID: UUID, expectedRevision: Int64, snapshot: Data,
                               destination: URL, destinationToken: UUID) throws -> JobTicket {
        try beginNativeFileExport(projectID: projectID, expectedRevision: expectedRevision, snapshot: snapshot,
                                  destination: destination, destinationToken: destinationToken, kind: .lut)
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
            throw PersistenceError.invalid("Choose a file on this Mac whose name ends with the format’s extension.")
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
                """, [.uuid(projectID)]).compactMap { row in
                let ticket = try exportTicket(row)
                guard NativeFileExportKind(preset: try reservedExportPreset(ticket)) == .video else { return nil }
                guard let state = JobState(rawValue: try row.text("state")) else {
                    throw PersistenceError.corrupt("Unknown recovered video export state")
                }
                return try RecoverableVideoExport(ticket: ticket, state: state, filename: row.text("filename"))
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

    public func reserveLUTStage(_ ticket: JobTicket) throws -> URL {
        try reserveExportStage(ticket, kind: .lut).output
    }

    private func reserveExportStage(_ ticket: JobTicket, kind: NativeFileExportKind) throws
        -> (parent: URL, output: URL, filename: String) {
        try locked {
            try requireJobAuthority(ticket)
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
                    let stage = parent.appendingPathComponent(localName, isDirectory: true)
                    let output = kind == .lut ? stage : stage.appendingPathComponent(name)
                    return (parent, output, name)
                } catch {
                    _ = unlinkat(parentFD, localName, AT_REMOVEDIR)
                    throw error
                }
            }
        }
    }

    public func completeVideoExport(_ ticket: JobTicket, outputSHA256: String, receipt: Data) throws {
        let verified = try verifyReservedFile(ticket, kind: .video, expectedSHA256: outputSHA256)
        try completeVideoExport(ticket, verified: verified, receipt: receipt)
    }

    public func completeVideoExport(_ ticket: JobTicket, verified: VerifiedExportFile, receipt: Data) throws {
        try completeNativeFileExport(ticket, kind: .video, verified: verified, receipt: receipt)
    }

    public func completeStillExport(_ ticket: JobTicket, outputSHA256: String) throws {
        let verified = try verifyReservedFile(ticket, kind: .still, expectedSHA256: outputSHA256)
        try completeStillExport(ticket, verified: verified)
    }

    public func completeStillExport(_ ticket: JobTicket, verified: VerifiedExportFile) throws {
        let preset = try reservedStillPreset(ticket)
        let receipt = try CanonicalJSON.encode(JSONValue.object([
            "output_sha256": .string(verified.digest), "preset_id": .string(preset)
        ]))
        try completeNativeFileExport(ticket, kind: .still, verified: verified, receipt: receipt)
        try? discardExportStage(ticket, kind: .still)
    }

    private func verifyReservedFile(_ ticket: JobTicket, kind: NativeFileExportKind,
                                    expectedSHA256: String) throws -> VerifiedExportFile {
        let fd = try locked {
            try requireJobAuthority(ticket)
            guard try jobState(ticket) == .running, !Task.isCancelled else { throw CancellationError() }
            return try withReservedExportParent(ticket, kind: kind) { _, parentFD, name in
                let stageFD = try verifiedExportStage(ticket, kind: kind, parentFD: parentFD, row: exportStage(ticket))
                defer { close(stageFD) }
                return openat(stageFD, name, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK)
            }
        }
        return try VerifiedExportFile(owning: fd, expectedSHA256: expectedSHA256)
    }

    public func completeLUTExport(_ ticket: JobTicket, cube: Data, manifest: Data) throws {
        try locked {
            try requireJobAuthority(ticket)
            guard try jobState(ticket) == .running, !Task.isCancelled else { throw CancellationError() }
            guard let cubeDigest = try Self.lutCubeDigest(manifest), !cube.isEmpty,
                  ContentDigest.sha256(cube) == cubeDigest else {
                throw PersistenceError.invalid("The LUT manifest does not bind the encoded cube")
            }
            let manifestDigest = ContentDigest.sha256(manifest)
            try withReservedExportParent(ticket, kind: .lut) { _, parentFD, name in
                try Self.requireUnusedExportName(name, parentFD: parentFD, kind: .lut)
                let stageName = NativeFileExportKind.lut.stageName(ticket)
                let row = try exportStage(ticket)
                let stageFD = try verifiedExportStage(ticket, kind: .lut, parentFD: parentFD, row: row)
                defer { close(stageFD) }
                let identity = try Self.fileIdentity(stageFD)
                try Self.writeLUTMember(cube, name: "grade.cube", directoryFD: stageFD)
                try Self.writeLUTMember(manifest, name: "manifest.json", directoryFD: stageFD)
                guard fsync(stageFD) == 0 else { throw Self.exportFileError("Could not flush the staged LUT folder") }
                try db.execute("""
                    UPDATE native_export_stages SET output_device=?,output_inode=?,output_sha256=?,receipt=?
                    WHERE attempt_id=?
                    """, [.int(identity.device), .text(identity.inode), .text(manifestDigest), .blob(manifest),
                          .uuid(ticket.attemptID)])

                try faultInjector?(.beforeLUTPublication)
                guard try jobState(ticket) == .running, !Task.isCancelled else { throw CancellationError() }
                guard try matchesLUTBundle(stageFD, manifestDigest: manifestDigest, cubeDigest: cubeDigest),
                      Self.hasDirectoryIdentity(parentFD: parentFD, name: stageName,
                                                device: identity.device, inode: identity.inode) else {
                    throw PersistenceError.conflict("The staged LUT folder changed before publication")
                }
                guard renameatx_np(parentFD, stageName, parentFD, name, UInt32(RENAME_EXCL)) == 0 else {
                    if errno == EEXIST {
                        throw PersistenceError.conflict("Choose an unused folder name for the LUT and manifest.")
                    }
                    throw Self.exportFileError("The reserved LUT folder could not be published")
                }
                guard fsync(parentFD) == 0 else { throw Self.exportFileError("Could not flush the published LUT folder") }
                try faultInjector?(.afterLUTPublication)
                try recordVerifiedPublication(ticket, receipt: manifest)
            }
            try? discardExportStage(ticket, kind: .lut)
        }
    }

    private func completeNativeFileExport(_ ticket: JobTicket, kind: NativeFileExportKind,
                                          verified: VerifiedExportFile, receipt: Data) throws {
        try locked {
            try requireJobAuthority(ticket)
            guard try jobState(ticket) == .running, !Task.isCancelled else { throw CancellationError() }
            guard Self.receiptBinds(receipt, digest: verified.digest) else {
                throw PersistenceError.invalid("The export receipt must identify the verified output")
            }
            try withReservedExportParent(ticket, kind: kind) { _, parentFD, name in
                try Self.requireUnusedExportName(name, parentFD: parentFD, kind: kind)
                let row = try exportStage(ticket)
                let stageFD = try verifiedExportStage(ticket, kind: kind, parentFD: parentFD, row: row)
                defer { close(stageFD) }
                try verified.checkName(name, parentFD: stageFD)
                let stage = try Self.fileIdentity(stageFD)

                // Record the file identity before the final rename. A crash after publication can
                // then finish the original attempt without overwriting or re-rendering the output.
                try db.execute("""
                    UPDATE native_export_stages SET output_device=?,output_inode=?,output_sha256=?,receipt=?
                    WHERE attempt_id=?
                    """, [.int(Int64(verified.metadata.st_dev)), .text(String(verified.metadata.st_ino)),
                          .text(verified.digest), .blob(receipt), .uuid(ticket.attemptID)])
                try faultInjector?(kind == .still ? .beforeStillPublication : .beforeVideoPublication)
                guard try jobState(ticket) == .running, !Task.isCancelled else { throw CancellationError() }
                guard Self.hasDirectoryIdentity(parentFD: parentFD, name: kind.stageName(ticket),
                                                device: stage.device, inode: stage.inode) else {
                    throw PersistenceError.conflict("The export staging folder changed before publication")
                }
                try verified.checkName(name, parentFD: stageFD)
                guard renameatx_np(stageFD, name, parentFD, name, UInt32(RENAME_EXCL)) == 0 else {
                    if errno == EEXIST && kind == .still {
                        throw StillMediaError.exportFailed("Choose an unused export filename.")
                    }
                    throw Self.exportFileError("The reserved destination could not be published")
                }
                guard fsync(parentFD) == 0 else { throw Self.exportFileError("Could not flush the published export") }
                if kind == .video { try faultInjector?(.afterVideoPublication) }
                try verified.checkName(name, parentFD: parentFD, renamed: true)
                try recordVerifiedPublication(ticket, receipt: receipt)
            }
        }
    }

    private static func receiptBinds(_ receipt: Data, digest: String) -> Bool {
        guard receipt.count <= 1024 * 1024,
              let wire = try? CanonicalJSON.decode([String: JSONValue].self, from: receipt) else { return false }
        return wire["output_sha256"]?.stringValue == digest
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

    public func failLUTExport(_ ticket: JobTicket, reason: String) throws -> JobState {
        try locked {
            let state = try reconcilePublishedExport(ticket, kind: .lut)
                ? .succeeded : finishJob(ticket, error: reason)
            try? discardExportStage(ticket, kind: .lut)
            return state
        }
    }

    public func discardVideoStage(_ ticket: JobTicket) throws {
        try discardExportStage(ticket, kind: .video)
    }

    private func discardExportStage(_ ticket: JobTicket, kind: NativeFileExportKind) throws {
        try locked {
            try requireJobAuthority(ticket)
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
                    let entries: [String]
                    switch kind {
                    case .video: entries = try FileManager.default.contentsOfDirectory(atPath: workspace.path)
                    case .still: entries = [name]
                    case .lut: entries = ["grade.cube", "manifest.json"]
                    }
                    for entry in entries {
                        guard kind != .video || entry == name ||
                              Self.encoderTemporaryName(entry, extension: (name as NSString).pathExtension) else {
                            continue
                        }
                        var item = stat()
                        if fstatat(stageFD, entry, &item, AT_SYMLINK_NOFOLLOW) == 0,
                           item.st_mode & S_IFMT == S_IFREG {
                            _ = unlinkat(stageFD, entry, 0)
                        }
                    }
                    if kind == .lut, let device = row["stage_device"].integer, let inode = row["stage_inode"].string,
                       !Self.hasDirectoryIdentity(parentFD: parentFD, name: stageName, device: device, inode: inode) {
                        throw PersistenceError.conflict("The LUT staging folder changed before cleanup")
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
        try requireJobAuthority(ticket)
        guard !detachedExportAttempts.contains(ticket.attemptID) else { return false }
        let state = try jobState(ticket)
        // A cancellation requested after the final rename cannot undo publication.
        guard state == .running || state == .interrupted || state == .cancelRequested,
              let row = try db.query("SELECT * FROM native_export_stages WHERE attempt_id=?",
                                     [.uuid(ticket.attemptID)]).first,
              let outputDevice = row["output_device"].integer, let outputInode = row["output_inode"].string,
              let expected = row["output_sha256"].string, let receipt = row["receipt"].data else { return false }
        return try withReservedExportParent(ticket, kind: kind) { _, parentFD, name in
            if kind == .lut {
                guard try reconcilePublishedLUT(ticket, parentFD: parentFD, name: name, device: outputDevice,
                                                inode: outputInode, manifestDigest: expected, receipt: receipt) else {
                    return false
                }
                try recordVerifiedPublication(ticket, receipt: receipt)
                return true
            }
            let fd = openat(parentFD, name, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK)
            guard fd >= 0 else {
                if errno == ENOENT || errno == ELOOP { return false }
                throw Self.exportFileError("The published export could not be inspected")
            }
            defer { close(fd) }
            var file = stat()
            guard Self.receiptBinds(receipt, digest: expected),
                  fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG, file.st_nlink == 1,
                  Int64(file.st_dev) == outputDevice, String(file.st_ino) == outputInode,
                  try Self.fingerprintOpenFile(fd).digest == expected else { return false }
            // A link to the staged inode at the destination cannot stand in for an exclusive rename.
            let stageName = kind.stageName(ticket)
            var directory = stat()
            if fstatat(parentFD, stageName, &directory, AT_SYMLINK_NOFOLLOW) == 0 {
                let stageFD = try verifiedExportStage(ticket, kind: kind, parentFD: parentFD, row: row)
                defer { close(stageFD) }
                var stillStaged = stat()
                if fstatat(stageFD, name, &stillStaged, AT_SYMLINK_NOFOLLOW) == 0 { return false }
                guard errno == ENOENT else { throw Self.exportFileError("The staged output could not be inspected") }
            } else if errno != ENOENT {
                throw Self.exportFileError("The reserved export workspace could not be inspected")
            }
            var confirmed = stat()
            guard fstatat(parentFD, name, &confirmed, AT_SYMLINK_NOFOLLOW) == 0,
                  VerifiedExportFile.unchanged(file, confirmed) else { return false }
            guard fsync(parentFD) == 0 else { throw Self.exportFileError("Could not flush the recovered export") }
            try recordVerifiedPublication(ticket, receipt: receipt)
            return true
        }
    }

    // Called under the library lock only after a verified rename or verified recovery.
    private func recordVerifiedPublication(_ ticket: JobTicket, receipt: Data) throws {
        try db.transaction {
            let state = try jobState(ticket)
            guard state == .running || state == .interrupted || state == .cancelRequested else {
                throw PersistenceError.conflict("The published export attempt is no longer active")
            }
            let now = Self.timestamp()
            let result = try register(receipt, mediaType: "application/octet-stream", role: "job_output", at: now)
            try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .succeeded, now: now, output: result)
        }
    }

    private func reconcilePublishedLUT(_ ticket: JobTicket, parentFD: Int32, name: String, device: Int64,
                                       inode: String, manifestDigest: String, receipt: Data) throws -> Bool {
        var entry = stat()
        let stageName = NativeFileExportKind.lut.stageName(ticket)
        if fstatat(parentFD, stageName, &entry, AT_SYMLINK_NOFOLLOW) == 0 { return false }
        guard errno == ENOENT else { throw Self.exportFileError("The staged LUT folder could not be inspected") }
        if fstatat(parentFD, name, &entry, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return false }
            throw Self.exportFileError("The published LUT folder could not be inspected")
        }
        guard entry.st_mode & S_IFMT == S_IFDIR, Int64(entry.st_dev) == device, String(entry.st_ino) == inode,
              ContentDigest.sha256(receipt) == manifestDigest, let cubeDigest = try Self.lutCubeDigest(receipt) else {
            return false
        }
        let outputFD = try Self.openExportStage(parentFD, name: name)
        defer { close(outputFD) }
        let actual = try Self.fileIdentity(outputFD)
        guard actual.device == device, actual.inode == inode,
              try matchesLUTBundle(outputFD, manifestDigest: manifestDigest, cubeDigest: cubeDigest),
              Self.hasDirectoryIdentity(parentFD: parentFD, name: name, device: device, inode: inode) else {
            return false
        }
        guard fsync(parentFD) == 0 else { throw Self.exportFileError("Could not flush the recovered LUT folder") }
        return true
    }

    private func matchesLUTBundle(_ directoryFD: Int32, manifestDigest: String, cubeDigest: String) throws -> Bool {
        let members = ["grade.cube": cubeDigest, "manifest.json": manifestDigest]
        guard try Self.lutDirectoryEntries(directoryFD) == Set(members.keys) else { return false }
        for (name, digest) in members {
            let fd = openat(directoryFD, name, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK)
            guard fd >= 0 else {
                if errno == ENOENT || errno == ELOOP { return false }
                throw Self.exportFileError("A LUT member could not be inspected")
            }
            defer { close(fd) }
            var before = stat()
            var current = stat()
            guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1,
                  try Self.fingerprintOpenFile(fd).digest == digest,
                  fstatat(directoryFD, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
                  current.st_dev == before.st_dev, current.st_ino == before.st_ino, current.st_nlink == 1 else {
                return false
            }
        }
        return true
    }

    private static func lutDirectoryEntries(_ directoryFD: Int32) throws -> Set<String> {
        let fd = openat(directoryFD, ".", O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
        guard fd >= 0 else { throw exportFileError("The LUT folder could not be read") }
        guard let entries = fdopendir(fd) else {
            let error = exportFileError("The LUT folder could not be listed")
            close(fd)
            throw error
        }
        defer { closedir(entries) }
        var names = Set<String>()
        while true {
            errno = 0
            guard let entry = readdir(entries) else {
                if errno != 0 { throw exportFileError("The LUT folder could not be listed") }
                return names
            }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            if name != "." && name != ".." { names.insert(name) }
        }
    }

    private static func lutCubeDigest(_ manifest: Data) throws -> String? {
        guard !manifest.isEmpty, manifest.count <= 1024 * 1024 else { return nil }
        let wire = try CanonicalJSON.decode([String: JSONValue].self, from: manifest)
        guard wire["schema_version"]?.stringValue == "1.0.0",
              let digest = wire["cube_sha256"]?.stringValue, ContentStore.isDigest(digest) else { return nil }
        return digest
    }

    private static func writeLUTMember(_ data: Data, name: String, directoryFD: Int32) throws {
        let fd = openat(directoryFD, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw exportFileError("Could not create a staged LUT member") }
        defer { close(fd) }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                try Task.checkCancellation()
                let written = Darwin.write(fd, bytes.baseAddress?.advanced(by: offset), bytes.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw exportFileError("Could not write a staged LUT member") }
                offset += written
            }
        }
        guard fsync(fd) == 0 else { throw exportFileError("Could not flush a staged LUT member") }
    }

    private static func hasDirectoryIdentity(parentFD: Int32, name: String, device: Int64, inode: String) -> Bool {
        var entry = stat()
        return fstatat(parentFD, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 && entry.st_mode & S_IFMT == S_IFDIR &&
            Int64(entry.st_dev) == device && String(entry.st_ino) == inode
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

    private static func fileIdentity(_ fd: Int32) throws -> (device: Int64, inode: String) {
        var file = stat()
        guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFDIR else {
            throw exportFileError("The reserved export object is unavailable")
        }
        return (Int64(file.st_dev), String(file.st_ino))
    }

    private static func requireUnusedExportName(_ name: String, parentFD: Int32, kind: NativeFileExportKind) throws {
        var file = stat()
        if fstatat(parentFD, name, &file, AT_SYMLINK_NOFOLLOW) == 0 {
            if kind == .still { throw StillMediaError.exportFailed("Choose an unused export filename.") }
            if kind == .lut { throw PersistenceError.conflict("Choose an unused folder name for the LUT and manifest.") }
            throw PersistenceError.conflict("The reserved export destination already exists. Choose an unused filename.")
        }
        guard errno == ENOENT else { throw exportFileError("The reserved export destination cannot be checked") }
    }

    private static func exportFileError(_ explanation: String) -> PersistenceError {
        errno == ENOSPC ? .diskFull : .invalid(explanation)
    }
}
