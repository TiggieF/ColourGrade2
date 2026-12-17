import Foundation
import ThemeGradeContracts
import UniformTypeIdentifiers

/// The file of an original photo, and how to read it (N23).
public struct StillSource: Sendable {
    public let data: Data
    public let fileExtension: String
    /// Set when the photo is converted to sRGB each time it is opened: the checksum its pixels had at import.
    public let convertedPixels: String?
}

/// What a search for moved originals found, by name.
public struct OriginalSearch: Equatable, Sendable {
    public var found: [String] = []
    public var missing: [String] = []
}

/// A large 16-bit copy that ThemeGrade 0.2 and earlier kept of each phone photo.
public struct StoredConversion: Identifiable, Equatable, Sendable {
    public var id: String { copySHA256 }
    public let name: String
    public let copySHA256: String
    public let copyBytes: Int64
    public let originalSHA256: String
    let assetIDs: [UUID]
}

extension ProjectCoordinator {
    func convertedOriginal(_ assetID: UUID) throws -> SQLRow? {
        try db.query("SELECT * FROM converted_originals WHERE source_asset_id=?", [.uuid(assetID)]).first
    }

    /// Records where a file is, after its content was checked.
    func link(_ assetID: UUID, toCheckedFile digest: String, bookmark: Data, isConverted: Bool, at now: String) throws {
        if isConverted {
            try db.execute("UPDATE converted_originals SET bookmark=? WHERE source_asset_id=?", [.blob(bookmark), .uuid(assetID)])
        } else {
            try insertLocator(assetID: assetID, digest: digest, bookmark: bookmark, at: now)
        }
    }

    // MARK: Moved originals

    private struct Wanted {
        let assetID: UUID, name: String, digest: String, length: Int64, isConverted: Bool
    }

    /// The originals that aren't where they were. This looks at each file's size, not its content, so it is quick.
    private func missingOriginals() throws -> [Wanted] {
        try locked {
            try db.query("""
                SELECT DISTINCT a.id FROM source_assets a WHERE EXISTS (
                    SELECT 1 FROM clip_instances c JOIN projects p ON p.id=c.project_id
                    WHERE c.source_asset_id=a.id AND p.deleted_at IS NULL AND \(Self.notRemoved(.clip, "c.id")))
                OR EXISTS (
                    SELECT 1 FROM reference_asset_members m JOIN projects p ON p.id=m.project_id WHERE m.source_asset_id=a.id AND p.deleted_at IS NULL)
                ORDER BY a.id
                """).compactMap { row in
                let original = try asset(id: row.id("id")), converted = try convertedOriginal(original.id)
                if let converted {
                    let length = try converted.int("byte_length")
                    guard !isThere(converted, length: length) else { return nil }
                    return try Wanted(assetID: original.id, name: original.name, digest: converted.text("original_sha256"), length: length, isConverted: true)
                }
                guard try !sourceLocations(original.id).contains(where: { isThere($0, length: original.byteLength) }) else { return nil }
                return Wanted(assetID: original.id, name: original.name, digest: original.sha256, length: original.byteLength, isConverted: false)
            }
        }
    }

    private func isThere(_ location: SQLRow, length: Int64) -> Bool {
        guard let url = try? sourceLocationURL(row: location) else { return false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) == length
    }

    /// The names of photos and videos whose original was moved, renamed or deleted.
    public func missingOriginalNames() throws -> [String] { try missingOriginals().map(\.name) }

    /// Looks through a folder for every original that is missing, and links the ones it finds. A file counts only when its
    /// whole content is the same, whatever it is called now.
    public func findOriginals(in folder: URL) throws -> OriginalSearch {
        let wanted = try missingOriginals(), lengths = Set(wanted.map(\.length))
        var open = Dictionary(grouping: wanted, by: \.digest), result = OriginalSearch()
        try search(folder, while: { !open.isEmpty }, where: { lengths.contains($1) }) { digest, url in
            guard let matches = open.removeValue(forKey: digest) else { return }
            let bookmark = try bookmarkForSource(url), now = Self.timestamp()
            try locked {
                try db.transaction {
                    for match in matches {
                        try link(match.assetID, toCheckedFile: digest, bookmark: bookmark, isConverted: match.isConverted, at: now)
                    }
                }
            }
            result.found += matches.map(\.name)
        }
        result.missing = wanted.filter { open[$0.digest] != nil }.map(\.name)
        return result
    }

    /// Calls `found` with the content digest of each file in a folder that passes `filter`. Photo libraries and other
    /// packages are left alone, and so is this library.
    private func search(_ folder: URL, while wanted: () -> Bool, where filter: (URL, Int64) -> Bool,
                        found: (String, URL) throws -> Void) throws {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw PersistenceError.missing("The folder “\(folder.lastPathComponent)” can’t be opened.")
        }
        for case let url as URL in files where wanted() {
            try Task.checkCancellation()
            guard let facts = try? url.resourceValues(forKeys: keys), facts.isRegularFile == true, let size = facts.fileSize,
                  filter(url, Int64(size)), let actual = try? fingerprintFile(url),
                  (try? store.containsLibraryFile(url)) == false else { continue }
            try found(actual.digest, url)
        }
    }

    // MARK: Copies of phone photos

    public func storedConversions() throws -> [StoredConversion] {
        try locked {
            let copies = try db.query("""
                SELECT DISTINCT a.id,a.source_sha256,b.byte_length FROM source_assets a JOIN blob_records b ON b.sha256=a.source_sha256
                JOIN source_locations l ON l.source_asset_id=a.id AND l.locator_kind='managed'
                WHERE a.media_kind='still' AND NOT EXISTS (SELECT 1 FROM managed_copy_retirements r WHERE r.sha256=b.sha256 AND r.state='retired')
                ORDER BY a.id
                """).compactMap { row -> StoredConversion? in
                let original = try asset(id: row.id("id"))
                guard let record = try jsonArtifact(original.probeDigest).objectValue?["camera_development"]?.objectValue,
                      record["transform"]?.objectValue?["route"]?.stringValue == "phonePhoto",
                      let source = record["originalSHA256"]?.stringValue, source != original.sha256 else { return nil }
                return try StoredConversion(name: original.name, copySHA256: original.sha256, copyBytes: row.int("byte_length"),
                                            originalSHA256: source, assetIDs: [original.id])
            }
            return Dictionary(grouping: copies, by: \.copySHA256).values.compactMap { same in
                same.first.map {
                    StoredConversion(name: $0.name, copySHA256: $0.copySHA256, copyBytes: $0.copyBytes, originalSHA256: $0.originalSHA256,
                                     assetIDs: same.flatMap(\.assetIDs))
                }
            }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        }
    }

    /// Looks through a folder for the originals of stored copies, and calls `found` for each.
    public func findOriginals(of copies: [StoredConversion], in folder: URL, found: (StoredConversion, URL) throws -> Void) throws {
        var open = Dictionary(grouping: copies, by: \.originalSHA256)
        try search(folder, while: { !open.isEmpty }, where: { url, _ in
            UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
        }) { digest, url in
            for copy in open.removeValue(forKey: digest) ?? [] { try found(copy, url) }
        }
    }

    /// Uses the original photo instead of the stored copy from now on, and removes the copy.
    /// `rebuilt` is the copy made once more from the original. Unless it is the very same file, the stored one stays.
    public func replace(_ copy: StoredConversion, withOriginal url: URL, rebuilt: Data, pixels: String) throws {
        guard ContentDigest.sha256(rebuilt) == copy.copySHA256 else {
            throw PersistenceError.conflict("macOS now converts \(copy.name) differently, so ThemeGrade kept its copy.")
        }
        let file = try fingerprintFile(url)
        guard file.digest == copy.originalSHA256 else { throw PersistenceError.conflict("That file isn’t the original of \(copy.name).") }
        let bookmark = try bookmarkForSource(url)
        try locked {
            try db.transaction {
                try db.execute("INSERT INTO purge_permit(id) VALUES(1)")
                for id in copy.assetIDs {
                    try db.execute("""
                        INSERT INTO converted_originals(source_asset_id,original_sha256,byte_length,pixels_sha256,file_extension,bookmark)
                        VALUES(?,?,?,?,?,?)
                        """, [.uuid(id), .text(file.digest), .int(file.length), .text(pixels), .text(url.pathExtension), .blob(bookmark)])
                    try db.execute("DELETE FROM source_locations WHERE source_asset_id=? AND locator_kind='managed'", [.uuid(id)])
                }
                try db.execute("DELETE FROM blob_edges WHERE child_sha256=? AND role='managed_original'", [.text(copy.copySHA256)])
                guard try db.query("SELECT 1 FROM blob_edges WHERE child_sha256=?1 OR parent_sha256=?1", [.text(copy.copySHA256)]).isEmpty else {
                    throw PersistenceError.conflict("Something else still uses the copy of \(copy.name), so it stays.")
                }
                try forget(copy.copySHA256, length: copy.copyBytes)
                try db.execute("DELETE FROM purge_permit")
            }
            try finishSweeps()
        }
    }
}
