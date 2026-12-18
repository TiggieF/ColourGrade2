import CSQLite
import Foundation
import ThemeGradeContracts

public enum PersistenceCheckpoint: Sendable, Equatable {
    case installedBlob
    case beforeCommandCommit
    case beforeMigrationCommit
    case afterThemeStep(Int)
    case beforeVideoPublication
    case afterVideoPublication
    case beforeStillPublication
    case afterEditorPublication
    case afterTrackingCapture
    case afterManagedCopyRetirementIntent
    case afterManagedCopyUnlink
    case beforePurgeCommit
    case afterPurgeCommit
    case afterSweptFile
}

struct Mutation {
    var bindings: [String: UUID] = [:]
    var candidates: [String: UUID] = [:]
    var semantic = false
    var projectEvent: (id: UUID, payloadDigest: String)?
    var removesProject = false
}

public final class ProjectCoordinator {
    let db: SQLiteConnection
    let store: ContentStore
    let root: URL
    let detachedExportAttempts: Set<UUID>
    let faultInjector: ((PersistenceCheckpoint) throws -> Void)?
    let maintenance: LibraryMaintenance
    private(set) var recoveringLanes: Set<JobLane> = []
    /// Asset probe manifests by digest. A digest names its content, so a manifest never changes (N24).
    var probeManifests: [String: WireValue] = [:]
    /// Makes the 16-bit copy that ThemeGrade 0.2 kept of a phone photo again, for a project bundle.
    public var rebuildConversion: ((StillSource) throws -> Data)?

    public static var databaseSchemaVersion: Int64 { PersistenceSchema.version }
    public static var sqliteVersion: String { String(cString: sqlite3_libversion()) }
    public static func newID() -> UUID { UUIDv7.make() }

    public init(root: URL, faultInjector: ((PersistenceCheckpoint) throws -> Void)? = nil) throws {
        guard root.isFileURL else { throw PersistenceError.invalid("Library must be a local directory") }
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        self.faultInjector = faultInjector
        try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let maintenance = try LibraryMaintenance(root: self.root)
        self.maintenance = maintenance
        let libraryRoot = self.root
        (db, store, detachedExportAttempts) = try maintenance.withLock {
            let database = try LibraryMigration.open(root: libraryRoot, faultInjector: faultInjector)
            let content = try ContentStore(root: libraryRoot, directory: maintenance.directory)
            let attempts = try LibraryBackup.detachedExportAttempts(at: libraryRoot)
            return (database, content, attempts)
        }
        try locked {
            let live = try maintenance.liveJobLanes()
            recoveringLanes = Set(JobLane.allCases).subtracting(live)
            defer { recoveringLanes.removeAll() }
            try recoverManagedCopyRetirements()
            if !live.contains(.export) {
                try recoverNativeFileExports()
                try recoverFCPXMLReturns()
            }
            try recoverInterruptedJobs(excluding: live)
            try finishSweeps()
        }
    }

    func locked<T>(_ work: () throws -> T) throws -> T {
        try maintenance.withLock(work)
    }

    static func timestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func validateID(_ id: UUID) throws {
        let value = id.uuidString.lowercased()
        let bytes = Array(value.utf8)
        guard bytes[14] == 55, [56, 57, 97, 98].contains(bytes[19]) else {
            throw PersistenceError.invalid("Expected UUIDv7")
        }
    }

    static func validatedName(_ input: String, max: Int) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !name.isEmpty, name.unicodeScalars.count <= max, !name.contains("\u{0}") else {
            throw PersistenceError.invalid("A name needs 1 to \(max) characters.")
        }
        return name
    }

    func required(_ sql: String, _ values: [SQLValue] = [], label: String) throws -> SQLRow {
        guard let row = try db.query(sql, values).first else { throw PersistenceError.missing(label) }
        return row
    }

    @discardableResult
    func register(_ data: Data, mediaType: String, role: String, at now: String) throws -> String {
        let digest = ContentDigest.sha256(data)
        try prepareBlobPublication(digest)
        _ = try store.put(data)
        try faultInjector?(.installedBlob)
        try db.execute("""
            INSERT OR IGNORE INTO blob_records(sha256,byte_length,media_type,role,created_at) VALUES(?,?,?,?,?)
            """, [.text(digest), .int(Int64(data.count)), .text(mediaType), .text(role), .text(now)])
        return digest
    }

    @discardableResult
    func registerJSON<T: Encodable>(_ object: T, role: String, at time: String) throws -> String {
        try register(CanonicalJSON.encode(object), mediaType: "application/json", role: role, at: time)
    }

    func edge(_ parent: String, _ child: String, role: String) throws {
        if parent == child { return }
        try db.execute("""
            INSERT OR IGNORE INTO blob_edges(parent_sha256,child_sha256,role) VALUES(?,?,?)
            """, [.text(parent), .text(child), .text(role)])
    }

    func jsonArtifact(_ digest: String) throws -> WireValue {
        try JSONDecoder().decode(WireValue.self, from: artifact(digest: digest))
    }

    public func artifact(digest: String) throws -> Data {
        try locked {
            let row = try required("SELECT byte_length FROM available_blob_records WHERE sha256=?", [.text(digest)], label: "Artifact \(digest)")
            let length = try row.int("byte_length")
            let bytes = try store.get(digest, maxBytes: length)
            guard bytes.count == length else { throw PersistenceError.corrupt("Artifact length mismatch") }
            return bytes
        }
    }

    /// Retains an immutable pre-validated artifact for binding to a subsequent command.
    @discardableResult
    public func putArtifact(_ data: Data, mediaType: String, role: String, dependencies: [String] = []) throws -> String {
        try locked {
            for child in dependencies { _ = try artifact(digest: child) }
            return try db.transaction {
                let digest = try register(data, mediaType: mediaType, role: role, at: Self.timestamp())
                try db.execute("INSERT OR IGNORE INTO independently_retained_blobs(sha256) VALUES(?)", [.text(digest)])
                for child in dependencies { try edge(digest, child, role: "dependency") }
                return digest
            }
        }
    }

    /// Authorizes a job derivative under a caller-owned staging root without following links.
    public func verifyJobArtifact(root: URL, relativePath: String, sha256: String, byteLength: Int64) throws -> Data {
        guard ContentStore.isDigest(sha256), byteLength >= 0, byteLength <= 512 * 1024 * 1024 else {
            throw PersistenceError.invalid("Invalid job artifact digest or byte length")
        }
        let bytes = try ContentStore.readAuthorizedJobFile(root: root, relativePath: relativePath, limit: byteLength)
        guard bytes.count == byteLength, ContentDigest.sha256(bytes) == sha256 else {
            throw PersistenceError.corrupt("Job artifact failed byte-length or digest verification")
        }
        return bytes
    }

    func mutation(commandID: UUID, type: String, projectID: UUID? = nil,
                  expectedRevision: Int64? = nil, themeID: UUID? = nil,
                  payload: [String: WireValue], cancellable: Bool = false,
                  body: (ProjectRecord?, String) throws -> Mutation) throws -> CommandReceipt {
        try Self.validateID(commandID)
        if let projectID { try Self.validateID(projectID) }
        if let themeID { try Self.validateID(themeID) }
        guard projectID == nil ? themeID != nil && expectedRevision == nil : (expectedRevision ?? -1) >= 0 else {
            throw PersistenceError.invalid("Missing command scope or expected revision")
        }
        let envelope: [String: WireValue] = [
            "schema_version": "1.0.0",
            "command_id": .uuid(commandID),
            "command_type": .string(type),
            "project_id": .uuid(projectID),
            "expected_project_revision": .text(expectedRevision.map(String.init)),
            "payload": .object(payload)
        ]
        let commandDigest = ContentDigest.sha256(try CanonicalJSON.encode(envelope))
        return try locked {
            try db.transaction {
                guard try db.query("SELECT 1 FROM managed_copy_retirements WHERE command_id=?", [.uuid(commandID)]).isEmpty else {
                    throw PersistenceError.conflict("IDEMPOTENCY_MISMATCH")
                }
                if let previous = try db.query("SELECT command_sha256,result_sha256 FROM command_results WHERE command_id=?",
                                               [.uuid(commandID)]).first {
                    guard try previous.text("command_sha256") == commandDigest else {
                        throw PersistenceError.conflict("IDEMPOTENCY_MISMATCH")
                    }
                    return try JSONDecoder().decode(CommandReceipt.self, from: artifact(digest: previous.text("result_sha256")))
                }
                let now = Self.timestamp()
                let existing = try projectID.flatMap { try findProject($0) }
                let beforeVersion = try themeID.flatMap { try findTheme($0)?.currentVersionID } ?? existing?.themeVersionID
                let beforeRevision = projectID == nil ? nil : existing?.revision ?? 0
                if let projectID, let expectedRevision {
                    guard expectedRevision == beforeRevision else {
                        throw PersistenceError.stale(expected: expectedRevision, actual: beforeRevision ?? 0)
                    }
                    guard (existing == nil && type == "CreateProject") || (existing != nil && type != "CreateProject") else {
                        throw PersistenceError.conflict("Project \(projectID) does not match the command")
                    }
                }
                let change = try body(existing, now)
                var afterRevision = beforeRevision
                if let projectID, let beforeRevision {
                    if change.semantic {
                        let next = beforeRevision.addingReportingOverflow(1)
                        guard !next.overflow else { throw PersistenceError.invalid("Revision exceeds Int64") }
                        afterRevision = next.partialValue
                        if existing != nil {
                            guard try db.execute("""
                                UPDATE projects SET project_revision=?,updated_at=? WHERE id=? AND project_revision=?
                                """, [.int(next.partialValue), .text(now), .uuid(projectID), .int(beforeRevision)]) == 1 else {
                                throw PersistenceError.conflict("Revision no longer matches")
                            }
                        }
                    }
                    guard let afterRevision, try findProject(projectID)?.revision == afterRevision else {
                        throw PersistenceError.corrupt("Command did not produce the promised project revision")
                    }
                }
                let resultThemeID = themeID ?? existing?.themeID ?? change.bindings["theme"]
                let afterVersion = try projectID.flatMap { try findProject($0)?.themeVersionID }
                    ?? resultThemeID.flatMap { try findTheme($0)?.currentVersionID }
                if change.removesProject {
                    guard let projectID, let afterRevision, change.semantic,
                          try db.execute("""
                              UPDATE projects SET deleted_at=? WHERE id=? AND project_revision=? AND deleted_at IS NULL
                              """, [.text(now), .uuid(projectID), .int(afterRevision)]) == 1 else {
                        throw PersistenceError.conflict("The project is no longer available for removal")
                    }
                    try markRemoved(.project, projectID, at: now)
                }
                let ids = Set(change.bindings.values).union(change.candidates.values)
                let receipt = CommandReceipt(commandID: commandID, commandDigest: commandDigest, projectID: projectID,
                                             beforeRevision: beforeRevision, afterRevision: afterRevision,
                                             affectedIDs: ids.sorted { $0.uuidString < $1.uuidString },
                                             committedAt: now, bindings: change.bindings, candidateBindings: change.candidates)
                let resultDigest = try registerJSON(receipt, role: "command_result", at: now)
                if let projectID, let afterRevision {
                    try db.execute("""
                        INSERT INTO project_events(id,project_id,project_revision,event_type,payload_sha256,created_at,semantic_change)
                        VALUES(?,?,?,?,?,?,?)
                        """, [.uuid(change.projectEvent?.id ?? Self.newID()), .uuid(projectID), .int(afterRevision), .text(type),
                              .text(change.projectEvent?.payloadDigest ?? resultDigest), .text(now), .int(change.semantic ? 1 : 0)])
                }
                try db.execute("""
                    INSERT INTO command_results(command_id,command_sha256,command_type,project_id,before_revision,after_revision,
                        theme_id,before_theme_version_id,after_theme_version_id,result_sha256,committed_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)
                    """, [.uuid(commandID), .text(commandDigest), .text(type), .uuid(projectID), .revision(beforeRevision),
                          .revision(afterRevision), .uuid(resultThemeID), .uuid(beforeVersion), .uuid(afterVersion),
                          .text(resultDigest), .text(now)])
                try faultInjector?(.beforeCommandCommit)
                if cancellable { try Task.checkCancellation() }
                return receipt
            }
        }
    }

    func decodeProject(_ row: SQLRow) throws -> ProjectRecord {
        try ProjectRecord(id: row.id("id"), name: row.text("name"), themeID: row.id("theme_id"),
                          themeVersionID: row.id("theme_version_id"),
                          activeReferenceSelectionID: row["active_reference_selection_version_id"].id,
                          revision: row.int("project_revision"))
    }

    func findProject(_ id: UUID) throws -> ProjectRecord? {
        try db.query("SELECT * FROM projects WHERE id=? AND deleted_at IS NULL", [.uuid(id)]).first.map(decodeProject)
    }

    public func project(id: UUID) throws -> ProjectRecord {
        try locked {
            guard let record = try findProject(id) else { throw PersistenceError.missing("Project \(id)") }
            return record
        }
    }

    public func projects() throws -> [ProjectRecord] {
        try locked { try db.query("SELECT * FROM projects WHERE deleted_at IS NULL ORDER BY updated_at DESC,id").map(decodeProject) }
    }

    /// Moves the project to Recently Deleted. Nothing in it changes until it is deleted for good.
    public func removeProject(projectID: UUID, expectedRevision: Int64,
                              commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try mutation(commandID: commandID, type: "RemoveProject", projectID: projectID, expectedRevision: expectedRevision,
                     payload: [:]) { _, _ in
            let activeJobs = try db.query("""
                SELECT 1 FROM jobs WHERE project_id=? AND state IN ('queued','running','cancel_requested') LIMIT 1
                """, [.uuid(projectID)])
            guard activeJobs.isEmpty else {
                throw PersistenceError.conflict("Finish or cancel this project’s running tasks before removing it.")
            }
            return Mutation(bindings: ["project": projectID], semantic: true, removesProject: true)
        }
    }

    /// Changes only the project's display name. Like RenameTheme, it is display metadata: the project
    /// revision, grades, references and theme pin stay as they are, so open previews remain valid.
    public func renameProject(projectID: UUID, expectedRevision: Int64, name: String,
                              commandID: UUID = UUIDv7.make()) throws -> ProjectRecord {
        let name = try Self.validatedName(name, max: 160)
        _ = try mutation(commandID: commandID, type: "RenameProject", projectID: projectID, expectedRevision: expectedRevision,
                         payload: ["name": .string(name)]) { _, now in
            guard try db.execute("""
                UPDATE projects SET name=?,updated_at=? WHERE id=? AND project_revision=? AND deleted_at IS NULL
                """, [.text(name), .text(now), .uuid(projectID), .int(expectedRevision)]) == 1 else {
                throw PersistenceError.conflict("The project is no longer available to rename")
            }
            return Mutation(bindings: ["project": projectID], semantic: false)
        }
        return try project(id: projectID)
    }

    func decodeTheme(_ row: SQLRow) throws -> ThemeRecord {
        try ThemeRecord(id: row.id("id"), name: row.text("name"), currentVersionID: row.id("current_version_id"),
                        metadataRevision: row.int("metadata_revision"), archived: row["archived_at"].string != nil)
    }

    func findTheme(_ id: UUID) throws -> ThemeRecord? {
        try db.query("SELECT * FROM themes WHERE id=?", [.uuid(id)]).first.map(decodeTheme)
    }

    public func theme(id: UUID) throws -> ThemeRecord {
        try locked {
            guard let record = try findTheme(id) else { throw PersistenceError.missing("Theme \(id)") }
            return record
        }
    }

    public func themes(includeArchived: Bool = false) throws -> [ThemeRecord] {
        try locked {
            let archive = includeArchived ? "" : "AND archived_at IS NULL"
            return try db.query("SELECT * FROM themes WHERE \(Self.notRemoved(.theme, "themes.id")) \(archive) ORDER BY name COLLATE NOCASE,id").map(decodeTheme)
        }
    }

    public func createProject(name: String, themeID: UUID, themeVersionID: UUID? = nil,
                              id: UUID? = nil, commandID: UUID = UUIDv7.make()) throws -> ProjectRecord {
        // The default derived ID keeps retrying this convenience method idempotent.
        let projectID = id ?? commandID
        let name = try Self.validatedName(name, max: 160)
        _ = try mutation(commandID: commandID, type: "CreateProject", projectID: projectID, expectedRevision: 0,
                         payload: ["name": .string(name), "theme_id": .uuid(themeID),
                                   "theme_version_id": .uuid(themeVersionID)]) { _, now in
            let theme = try self.theme(id: themeID)
            guard try !theme.archived && !isRemoved(.theme, themeID) else { throw PersistenceError.invalid("Choose a theme that isn’t archived for the new project.") }
            let target = themeVersionID ?? theme.currentVersionID
            _ = try requireThemeVersion(target, themeID: themeID)
            try db.execute("""
                INSERT INTO projects(id,name,theme_id,theme_version_id,project_revision,created_at,updated_at) VALUES(?,?,?,?,1,?,?)
                """, [.uuid(projectID), .text(name), .uuid(themeID), .uuid(target), .text(now), .text(now)])
            return Mutation(bindings: ["project": projectID, "theme": themeID, "theme_version": target], semantic: true)
        }
        return try project(id: projectID)
    }

    func requireThemeVersion(_ id: UUID, themeID: UUID) throws -> SQLRow {
        try required("SELECT * FROM theme_versions WHERE id=? AND theme_id=?", [.uuid(id), .uuid(themeID)], label: "Theme version")
    }

    public func verifyIntegrity() throws {
        try locked {
            try recoverManagedCopyRetirements()
            try db.verify()
            for row in try db.query("SELECT sha256,byte_length FROM available_blob_records ORDER BY sha256") {
                try store.verifyObject(row.text("sha256"), length: row.int("byte_length"))
            }
            for row in try db.query("SELECT id FROM grade_versions") {
                try verifyStoredAppearanceGrade(row.id("id"))
            }
            try verifyAcceptedGrades()
            try verifyExampleEvidence()
            try verifyStoredMasks()
            try verifyStoredFCPXMLImports()
        }
    }

    func verifyAcceptedGrades() throws {
    let invalidApprovals = try db.query("""
        SELECT c.id FROM clip_instances c LEFT JOIN feedback_events f ON f.id=c.accepted_feedback_id
        WHERE c.accepted_grade_version_id IS NOT NULL AND
           (f.id IS NULL OR f.kind<>'grade_approved' OR f.actor<>'user' OR f.explicit<>1 OR
            f.clip_instance_id IS NULL OR f.clip_instance_id<>c.id OR f.grade_version_id IS NULL
                OR f.grade_version_id<>c.accepted_grade_version_id)
        """)
    guard invalidApprovals.isEmpty else { throw PersistenceError.corrupt("Invalid accepted grade evidence") }
    }

    func verifyExampleEvidence() throws {
        let invalidExamples = try db.query("""
            SELECT e.id FROM approved_examples e
            JOIN feedback_events f ON f.id=e.approval_event_id
            JOIN grade_versions g ON g.id=e.grade_version_id
            WHERE f.kind<>'grade_approved' OR f.scope<>'theme' OR f.actor<>'user' OR f.explicit<>1
               OR f.grade_version_id IS NULL OR f.grade_version_id<>g.id
               OR f.clip_instance_id IS NULL OR f.clip_instance_id<>g.clip_instance_id
               OR f.theme_id<>e.theme_id OR g.theme_id<>e.theme_id OR g.source_asset_id<>e.source_asset_id
            """)
        guard invalidExamples.isEmpty else { throw PersistenceError.corrupt("Unsigned or cross-theme example evidence") }
    }

    /// Writes a complete copy of the library to a new folder. The library is only held for a moment, while a first copy is
    /// taken next to it. Checking that copy and moving it to another disk happens without holding anything up.
    public func makeBackup(to destination: URL) throws {
        guard destination.isFileURL, !FileManager.default.fileExists(atPath: destination.path) else {
            throw PersistenceError.invalid("A folder with that name is already there. Choose another name or folder on this Mac.")
        }
        let first = root.appending(path: LibraryBackup.firstCopyPrefix + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: first) }
        try locked {
            try recoverManagedCopyRetirements()
            try LibraryBackup.publish(from: db, store: store, to: first, checked: false)
        }
        try LibraryBackup.publish(from: SQLiteConnection(url: first.appending(path: LibraryMigration.databaseName), readOnly: true),
                                  store: ContentStore(root: first, create: false), to: destination)
    }

    /// Checks a backup and copies it next to the library at `root`. It replaces the library the next time ThemeGrade opens.
    public static func prepareRestoring(_ backup: URL, to root: URL) throws { try LibraryBackup.stage(backup, for: root) }

    public static func isRestoringPrepared(to root: URL) -> Bool {
        FileManager.default.fileExists(atPath: LibraryBackup.staged(for: root).path)
    }

    public static func cancelRestoring(to root: URL) throws {
        guard isRestoringPrepared(to: root) else { return }
        try FileManager.default.removeItem(at: LibraryBackup.staged(for: root))
    }

    /// Call before opening the library at `root`. The library that a backup replaces is moved to `aside`, not deleted.
    @discardableResult
    public static func finishRestoring(_ root: URL, aside: URL) throws -> Bool { try LibraryBackup.finishRestoring(root, aside: aside) }
}
