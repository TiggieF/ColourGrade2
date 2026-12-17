import Darwin
import Foundation

enum LibraryMigration {
    static let databaseName = "themegrade.sqlite3"

    static func open(root: URL, faultInjector: ((PersistenceCheckpoint) throws -> Void)?) throws -> SQLiteConnection {
        let url = root.appending(path: databaseName)
        if FileManager.default.fileExists(atPath: url.path) {
            let probe = try SQLiteConnection(url: url, readOnly: true)
            try requireSupportedVersion(probe.schemaVersion())
        }
        let db = try SQLiteConnection(url: url)
        try db.script("PRAGMA foreign_keys=ON; PRAGMA busy_timeout=2500; PRAGMA synchronous=FULL")
        let version = try db.schemaVersion()
        try requireSupportedVersion(version)
        try db.verify()
        guard try db.query("PRAGMA journal_mode=WAL").first?["journal_mode"].string == "wal" else {
            throw PersistenceError.database("SQLite WAL mode is required")
        }
        if version < PersistenceSchema.version {
            try db.transaction {
                let liveVersion = try db.schemaVersion()
                try requireSupportedVersion(liveVersion)
                switch liveVersion {
                case 0:
                    guard try db.query("SELECT name FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%' LIMIT 1").isEmpty else {
                        throw PersistenceError.corrupt("An unversioned database contains an existing schema")
                    }
                    try db.script(PersistenceSchema.migration1)
                    try db.script(PersistenceSchema.migration2)
                    try installManagedCopyRetirement(db, migrated: false)
                    try db.script(PersistenceSchema.migration4)
                    try db.script(PersistenceSchema.migration5)
                case 1...4:
                    let source = try SQLiteConnection(url: url, readOnly: true)
                    let backups = root.appending(path: ".migration-backups", directoryHint: .isDirectory)
                    if mkdir(backups.path, 0o700) != 0 && errno != EEXIST {
                        throw errno == ENOSPC ? PersistenceError.diskFull : .database("The migration backup directory is unavailable")
                    }
                    try LibraryBackup.syncDirectory(backups)
                    try LibraryBackup.syncDirectory(root)
                    let destination = backups.appending(path: "schema-\(liveVersion)-\(UUID().uuidString)", directoryHint: .isDirectory)
                    try LibraryBackup.publish(from: source, store: ContentStore(root: root, create: false), to: destination)
                    if liveVersion == 1 { try db.script(PersistenceSchema.migration2) }
                    if liveVersion < 3 { try installManagedCopyRetirement(db, migrated: true) }
                    if liveVersion < 4 { try db.script(PersistenceSchema.migration4) }
                    try db.script(PersistenceSchema.migration5)
                    try faultInjector?(.beforeMigrationCommit)
                default:
                    break
                }
                try db.verify()
                try db.verifyRecoveryTables()
            }
        } else {
            try db.verifyRecoveryTables()
        }
        return db
    }

    private static func installManagedCopyRetirement(_ db: SQLiteConnection, migrated: Bool) throws {
        try db.script(PersistenceSchema.migration3)
        try db.execute("INSERT INTO managed_copy_retirement_origin(id,origin) VALUES(1,?)",
                       [.text(migrated ? "migrated" : "fresh")])
        if migrated {
            // Older blob registration deduplicated by digest and kept no record of a second owner.
            try db.script("""
                INSERT INTO independently_retained_blobs(sha256,retained_by)
                SELECT sha256,'legacy_source' FROM blob_records WHERE role='source'
                UNION
                SELECT b.sha256,'legacy_source' FROM blob_records b
                JOIN source_locations l ON l.verified_sha256=b.sha256
                WHERE l.locator_kind='managed';
                """)
        }
    }

    private static func requireSupportedVersion(_ version: Int64) throws {
        guard (0...PersistenceSchema.version).contains(version) else { throw PersistenceError.version(version) }
    }
}

extension SQLiteConnection {
    func verifyRecoveryTables() throws {
        try script("""
            SELECT destination_token,job_id,bookmark,filename,parent_device,parent_inode FROM native_export_reservations LIMIT 0;
            SELECT attempt_id,stage_device,stage_inode,output_device,output_inode,output_sha256,receipt FROM native_export_stages LIMIT 0;
            SELECT job_id,attempt_id,parent_bookmark,output_name,stage_name,stage_device,stage_inode,manifest_sha256
                FROM fcpxml_return_publications LIMIT 0;
            SELECT command_id,project_id,source_asset_id,sha256,byte_length,external_location_id,device,inode,
                birth_seconds,birth_nanoseconds,state,failure FROM managed_copy_retirements LIMIT 0;
            SELECT sha256,retained_by FROM independently_retained_blobs LIMIT 0;
            SELECT sha256,byte_length FROM available_blob_records LIMIT 0;
            SELECT id,name,lut_sha256,thumbnail_sha256,details,created_at,removed_at FROM styles LIMIT 0;
            SELECT kind,item_id,removed_at,emptied_at FROM removals LIMIT 0;
            SELECT id FROM purge_permit LIMIT 0;
            SELECT sha256,byte_length FROM blob_sweeps LIMIT 0;
            SELECT source_asset_id,original_sha256,byte_length,pixels_sha256,file_extension,bookmark FROM converted_originals LIMIT 0;
            """)
        guard try query("SELECT origin FROM managed_copy_retirement_origin WHERE id=1").first?["origin"].string != nil else {
            throw PersistenceError.corrupt("The library's managed-copy retirement origin is missing")
        }
    }

    func schemaVersion() throws -> Int64 {
        try query("PRAGMA user_version").first?["user_version"].integer ?? -1
    }
}
