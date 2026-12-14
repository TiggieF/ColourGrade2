import Darwin
import Foundation
import ThemeGradeContracts

enum LibraryBackup {
    static let manifestName = "backup-manifest.json"

    private struct Object: Encodable {
        let sha256: String
        let byteLength: Int64
    }

    private static let format = "themegrade-library-backup-1"

    private struct Manifest: Encodable {
        let format = LibraryBackup.format
        let databaseSchemaVersion: Int64
        let databaseSHA256: String
        let objects: [Object]
        let exportAttempts: [UUID]
    }

    private struct RecoveryPins: Decodable {
        let format: String
        let exportAttempts: [UUID]
    }

    static func detachedExportAttempts(at root: URL) throws -> Set<UUID> {
        let url = root.appending(path: manifestName)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let pins = try JSONDecoder().decode(RecoveryPins.self, from: Data(contentsOf: url, options: .mappedIfSafe))
        guard pins.format == format else { throw PersistenceError.corrupt("Unknown library backup manifest format") }
        return Set(pins.exportAttempts)
    }

    static func publish(from source: SQLiteConnection, store: ContentStore, to destination: URL) throws {
        guard destination.isFileURL, !FileManager.default.fileExists(atPath: destination.path) else {
            throw PersistenceError.invalid("A folder with that name is already there. Choose another name or folder on this Mac.")
        }
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        let parentFD = open(parent.path, O_DIRECTORY | O_NOFOLLOW | O_RDONLY | O_CLOEXEC)
        guard parentFD >= 0 else { throw fileError("The backup directory is unavailable") }
        defer { close(parentFD) }
        let staging = parent.appending(path: ".themegrade-backup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        try requireSpace(for: source, at: staging)
        let database = staging.appending(path: LibraryMigration.databaseName)
        let manifest = try CanonicalJSON.encode(copySnapshot(source, store: store, to: staging, database: database))
        let manifestURL = staging.appending(path: manifestName)
        try manifest.write(to: manifestURL)
        try sync(manifestURL, directory: false)
        try syncDirectory(staging.appending(path: "objects/sha256"))
        try syncDirectory(staging.appending(path: "objects"))
        try syncDirectory(staging)
        guard renameatx_np(parentFD, staging.lastPathComponent, parentFD, destination.lastPathComponent,
                           UInt32(RENAME_EXCL)) == 0 else { throw fileError("The backup could not be published") }
        guard fsync(parentFD) == 0 else { throw fileError("The backup directory could not be synchronized") }
    }

    private static func blobCatalogue(_ database: SQLiteConnection) throws -> String {
        try database.schemaVersion() >= 3 ? "available_blob_records" : "blob_records"
    }

    private static func requireSpace(for source: SQLiteConnection, at destination: URL) throws {
        let pages = try source.query("PRAGMA page_count").first?["page_count"].integer ?? 0
        let pageSize = try source.query("PRAGMA page_size").first?["page_size"].integer ?? 0
        let bytes = try source.query("SELECT COALESCE(SUM(byte_length),0) AS total FROM \(blobCatalogue(source))").first?["total"].integer ?? 0
        let (databaseBytes, sizeOverflow) = pages.multipliedReportingOverflow(by: pageSize)
        let (required, totalOverflow) = databaseBytes.addingReportingOverflow(bytes)
        let values = try destination.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        guard !sizeOverflow, !totalOverflow, let available = values.volumeAvailableCapacity, required <= available else {
            throw PersistenceError.diskFull
        }
    }

    private static func copySnapshot(_ source: SQLiteConnection, store: ContentStore, to destination: URL,
                                     database: URL) throws -> Manifest {
        let snapshot = try SQLiteConnection(url: database)
        try source.backup(to: snapshot)
        guard try snapshot.query("PRAGMA journal_mode=DELETE").first?["journal_mode"].string == "delete" else {
            throw PersistenceError.database("Could not finalize the standalone backup database")
        }
        let destinationStore = try ContentStore(root: destination)
        let rows = try snapshot.query("SELECT sha256,byte_length FROM \(blobCatalogue(snapshot)) ORDER BY sha256")
        let objects = try rows.map { row in
            let digest = try row.text("sha256")
            let length = try row.int("byte_length")
            try store.copyObject(digest, length: length, to: destinationStore)
            return Object(sha256: digest, byteLength: length)
        }
        let attempts = try snapshot.query("""
            SELECT a.id FROM job_attempts a JOIN jobs j ON a.job_id=j.id WHERE j.method='export' ORDER BY a.id
            """).map { try $0.id("id") }
        let databaseHash = ContentDigest.sha256(try Data(contentsOf: database, options: .alwaysMapped))
        return try Manifest(databaseSchemaVersion: snapshot.schemaVersion(), databaseSHA256: databaseHash,
                            objects: objects, exportAttempts: attempts)
    }

    static func syncDirectory(_ url: URL) throws {
        try sync(url, directory: true)
    }

    private static func sync(_ url: URL, directory: Bool) throws {
        let flags = O_NOFOLLOW | O_RDONLY | O_CLOEXEC | (directory ? O_DIRECTORY : 0)
        let descriptor = open(url.path, flags)
        guard descriptor >= 0 else { throw fileError("A backup entry is unavailable") }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else { throw fileError("A backup entry could not be synchronized") }
    }

    private static func fileError(_ detail: String) -> PersistenceError {
        errno == ENOSPC ? .diskFull : .database(detail)
    }
}
