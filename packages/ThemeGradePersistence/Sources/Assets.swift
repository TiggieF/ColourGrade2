import CryptoKit
import Darwin
import Foundation
import ThemeGradeContracts

// The probe, verified bytes and bookmark are inseparable. Only persistence
// can create this value, off the main actor and before opening a transaction.
package struct PreparedStillImport: Sendable {
    package let asset: StillAssetInput
    fileprivate let digest: String
    fileprivate let bytes: Data
    fileprivate let bookmark: Data?
}

extension ProjectCoordinator {
    func readFile(_ url: URL, maximumBytes: Int64 = 1_073_741_824) throws -> Data {
        guard url.isFileURL else { throw PersistenceError.invalid("Source must be a local file") }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw PersistenceError.missing("Original media \(url.lastPathComponent)") }
        defer { close(fd) }
        return try ContentStore.readRegular(fd, limit: maximumBytes)
    }

    /// `row` is a source location, or the original of a photo whose stored copy was replaced.
    func sourceLocationURL(row: SQLRow) throws -> URL {
        if row["locator_kind"].string == "managed" {
            guard let path = row["managed_relative_path"].string,
                  let digest = path.split(separator: "/").last.map(String.init),
                  path == "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)" else {
                throw PersistenceError.corrupt("Invalid managed source locator")
            }
            return try store.objectURL(digest)
        }
        guard let bookmark = row["bookmark"].data else { throw PersistenceError.corrupt("Missing source bookmark") }
        var stale = false
        if let scoped = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale), !stale {
            return scoped
        }
        let normal = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw PersistenceError.missing("Source bookmark needs relinking") }
        return normal
    }

    func bookmarkForSource(_ url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let scoped = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                              includingResourceValuesForKeys: nil, relativeTo: nil) {
            return scoped
        }
        return try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    public func asset(id: UUID) throws -> AssetRecord {
        try locked { try decodeAsset(required("SELECT * FROM source_assets WHERE id=?", [.uuid(id)], label: "Source asset")) }
    }

    /// Every asset a project's items use, in one read, by id (N24).
    public func assets(projectID: UUID) throws -> [UUID: AssetRecord] {
        try locked {
            let rows = try db.query("""
                SELECT * FROM source_assets WHERE id IN (SELECT source_asset_id FROM clip_instances WHERE project_id=?)
                """, [.uuid(projectID)])
            return try Dictionary(uniqueKeysWithValues: rows.map { row in let asset = try decodeAsset(row); return (asset.id, asset) })
        }
    }

    private func decodeAsset(_ row: SQLRow) throws -> AssetRecord {
        let id = try row.id("id")
        let digest = try row.text("probe_sha256")
        let probe: WireValue
        if let known = probeManifests[digest] {
            probe = known
        } else {
            probe = try jsonArtifact(digest)
            probeManifests[digest] = probe
        }
        guard let manifest = probe.objectValue,
              let filename = manifest["name"]?.stringValue,
              let profileRaw = manifest["source_profile_id"]?.stringValue,
              let profile = ColorProfile(rawValue: profileRaw),
              let width = manifest["width"]?.intValue,
              let height = manifest["height"]?.intValue,
              let orientation = manifest["orientation"]?.intValue,
              let mediaKind = MediaKind(rawValue: try row.text("media_kind")) else {
            throw PersistenceError.corrupt("Invalid asset probe manifest")
        }
        let index = manifest["frame_index_sha256"]?.stringValue
        let range: RationalRange?
        if mediaKind == .video {
            guard let value = manifest["source_range"], index != nil else {
                throw PersistenceError.corrupt("Video probe is missing its exact time range or frame index")
            }
            range = try CanonicalJSON.decode(RationalRange.self, from: CanonicalJSON.encode(value))
        } else {
            range = nil
        }
        let recognised = manifest["color_format"]?.stringValue ?? AssetRecord.ordinaryColorFormat
        let chosen = mediaKind == .video ? try chosenVideoColorFormat(assetID: id) : nil
        let development = manifest["camera_development"]?.objectValue
        let converts = try development?["originalSHA256"]?.stringValue == row.text("source_sha256")
        return try AssetRecord(id: id, sha256: row.text("source_sha256"), byteLength: row.int("byte_length"),
                               probeDigest: digest, name: filename, profile: profile, width: Int(width),
                               height: Int(height), orientation: Int(orientation), mediaKind: mediaKind,
                               frameIndexDigest: index, sourceRange: range,
                               colorFormat: chosen ?? recognised, recognisedColorFormat: recognised,
                               hasChosenColorFormat: chosen != nil,
                               convertedPixels: converts ? development?["outputSHA256"]?.stringValue : nil)
    }

    public func sourceURL(assetID: UUID) throws -> URL {
        let (original, locations, converted) = try sourceSnapshot(assetID)
        for location in locations {
            try Task.checkCancellation()
            guard let url = try? sourceLocationURL(row: location) else { continue }
            if location["locator_kind"].string == "managed" {
                guard url.lastPathComponent == original.sha256,
                      (try? store.verifyObject(original.sha256, length: original.byteLength)) != nil else { continue }
            } else {
                guard let actual = try? fingerprintFile(url),
                      actual.length == original.byteLength, actual.digest == original.sha256 else { continue }
            }
            return url
        }
        if let converted, let url = try? sourceLocationURL(row: converted), let actual = try? fingerprintFile(url),
           try actual.length == converted.int("byte_length") && actual.digest == converted.text("original_sha256") { return url }
        try Task.checkCancellation()
        throw PersistenceError.missing("Can’t find the original of \(original.name), or it has changed. Use Locate Original… to choose the same file.")
    }

    // Only the metadata snapshot needs the library lock. A slow volume must not
    // block another selection. Each candidate still has to match the frozen bytes.
    private func sourceSnapshot(_ assetID: UUID) throws -> (AssetRecord, [SQLRow], converted: SQLRow?) {
        try locked { (try asset(id: assetID), try sourceLocations(assetID), try convertedOriginal(assetID)) }
    }

    func sourceLocations(_ assetID: UUID) throws -> [SQLRow] {
        try db.query("""
            SELECT l.* FROM source_locations l
            WHERE l.source_asset_id=? AND (l.locator_kind<>'managed' OR NOT EXISTS (
                SELECT 1 FROM managed_copy_retirements r WHERE r.sha256=l.verified_sha256 AND r.state='retired'
            ))
            ORDER BY l.last_verified_at DESC,l.id DESC
            """, [.uuid(assetID)])
    }

    func fingerprintFile(_ url: URL) throws -> (digest: String, length: Int64) {
        guard url.isFileURL else { throw PersistenceError.invalid("Expected a local source file") }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw PersistenceError.missing("Source file \(url.lastPathComponent)") }
        defer { close(fd) }
        return try Self.fingerprintOpenFile(fd)
    }

    static func fingerprintOpenFile(_ fd: Int32) throws -> (digest: String, length: Int64) {
        var before = stat()
        guard fstat(fd, &before) == 0, (before.st_mode & S_IFMT) == S_IFREG else {
            throw PersistenceError.invalid("Expected a regular source file")
        }
        var hasher = SHA256()
        var count: Int64 = 0
        var buffer = Data(count: 1_048_576)
        while true {
            try Task.checkCancellation()
            let length = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if length < 0, errno == EINTR { continue }
            guard length >= 0 else { throw PersistenceError.corrupt("Cannot read source while hashing") }
            if length == 0 { break }
            hasher.update(data: buffer.prefix(length))
            count += Int64(length)
        }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_size == count, before.st_size == count,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw PersistenceError.conflict("Source changed while it was being verified")
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), count)
    }

    public func sourceData(assetID: UUID) throws -> Data { try stillSource(assetID: assetID).data }

    /// The checked file of a photo, and how to read it.
    public func stillSource(assetID: UUID) throws -> StillSource {
        let (original, locations, converted) = try sourceSnapshot(assetID)
        for location in locations {
            try Task.checkCancellation()
            guard let url = try? sourceLocationURL(row: location) else { continue }
            let bytes: Data?
            if location["locator_kind"].string == "managed" {
                bytes = try? store.get(original.sha256, maxBytes: original.byteLength)
            } else {
                bytes = try? readFile(url, maximumBytes: original.byteLength)
            }
            try Task.checkCancellation()
            if let bytes, bytes.count == original.byteLength, ContentDigest.sha256(bytes) == original.sha256 {
                return StillSource(data: bytes, fileExtension: (original.name as NSString).pathExtension, convertedPixels: original.convertedPixels)
            }
        }
        if let converted, let url = try? sourceLocationURL(row: converted),
           let bytes = try? readFile(url, maximumBytes: converted.int("byte_length")),
           try ContentDigest.sha256(bytes) == converted.text("original_sha256") {
            return try StillSource(data: bytes, fileExtension: converted.text("file_extension"), convertedPixels: converted.text("pixels_sha256"))
        }
        try Task.checkCancellation()
        throw PersistenceError.missing("Can’t find the original of \(original.name), or it has changed. Use Locate Original… to choose the same file.")
    }

    package func prepareStillImport(_ asset: StillAssetInput) throws -> PreparedStillImport {
        try Self.validateID(asset.id)
        let (pixels, overflow) = asset.width.multipliedReportingOverflow(by: asset.height)
        guard (1...32_768).contains(asset.width), (1...32_768).contains(asset.height),
              !overflow, pixels <= 100_000_000, (1...8).contains(asset.orientation) else {
            throw PersistenceError.invalid("Still dimensions or orientation exceed supported limits")
        }
        if let depth = asset.bitDepth, ![8, 16].contains(depth) {
            throw PersistenceError.invalid("Only 8- and 16-bit still images are supported")
        }
        if let digest = asset.iccDigest, !ContentStore.isDigest(digest) {
            throw PersistenceError.invalid("Invalid ICC profile digest")
        }
        let bytes = try readFile(asset.url)
        guard !bytes.isEmpty, bytes.count <= 1_073_741_824 else { throw PersistenceError.invalid("Empty or oversized still file") }
        let digest = ContentDigest.sha256(bytes)
        guard asset.expectedSourceDigest.map({ $0 == digest }) ?? true else {
            throw PersistenceError.conflict("Still image changed since its native media probe")
        }
        let bookmark = asset.managed ? nil : try bookmarkForSource(asset.url)
        return PreparedStillImport(asset: asset, digest: digest, bytes: bytes, bookmark: bookmark)
    }

    // The approved camera interpretation travels with this asset's immutable
    // import manifest. Two originals can produce identical SDR bytes.
    static func bindDevelopment(_ data: Data?, to manifest: inout [String: WireValue]) throws {
        guard let data else { return }
        guard data.count <= 64 * 1024 else { throw PersistenceError.invalid("Oversized camera record") }
        let value = try CanonicalJSON.decode(WireValue.self, from: data)
        let video = manifest["media_kind"]?.stringValue == "video"
        // A camera's file was developed into the source. A phone photo is the source, and its record describes the pixels
        // it is converted to when it is opened.
        guard let record = value.objectValue, record["version"]?.intValue == 1,
              let output = record["outputSHA256"]?.stringValue, ContentStore.isDigest(output),
              manifest["source_sha256"]?.stringValue == (record["transform"]?.objectValue?["route"]?.stringValue == "phonePhoto"
                  ? record["originalSHA256"]?.stringValue : output),
              record["width"]?.intValue == manifest["width"]?.intValue,
              record["height"]?.intValue == manifest["height"]?.intValue,
              record["frameIndexSHA256"]?.stringValue == manifest["frame_index_sha256"]?.stringValue,
              let original = record["originalSHA256"]?.stringValue, ContentStore.isDigest(original),
              let transform = record["transform"], let route = transform.objectValue?["route"]?.stringValue,
              (video ? ["logVideo", "rawVideo", "sdrVideo"] : ["logPhoto", "rawPhoto", "sdrPhoto", "phonePhoto"]).contains(route),
              record["transformSHA256"]?.stringValue == ContentDigest.sha256(try CanonicalJSON.encode(transform)) else {
            throw PersistenceError.invalid("The camera record does not match this rendition. Develop it again.")
        }
        let fields = transform.objectValue
        if route == "phonePhoto" {
            guard fields?["recovery"] == nil, fields?["sensor"] == nil, fields?["cubeSHA256"] == nil,
                  fields?["fps"] == nil, record["audioChannels"] == nil, record["frames"]?.intValue == 1 else {
                throw PersistenceError.invalid("The phone photo record must describe a single SDR still.")
            }
        }
        let sdr = route == "sdrVideo" || route == "sdrPhoto"
        if sdr || fields?["recovery"] != nil {
            guard let settings = fields?["recovery"]?.objectValue, settings.count == 3,
                  settings["version"]?.intValue == 1,
                  let highlights = settings["highlights"]?.intValue, (0...100).contains(highlights),
                  let shadows = settings["shadows"]?.intValue, (0...100).contains(shadows),
                  highlights > 0 || shadows > 0,
                  !sdr || (fields?["sensor"] == nil && fields?["cubeSHA256"] == nil && fields?["fps"] == nil) else {
                throw PersistenceError.invalid("The camera tone settings are missing or invalid.")
            }
        }
        manifest["camera_development"] = value
    }

    private func probe(_ asset: StillAssetInput, digest: String, length: Int) throws -> [String: WireValue] {
        var manifest: [String: WireValue] = [
            "schema_version": "1.0.0",
            "source_sha256": .string(digest),
            "byte_length": .string(String(length)),
            "media_kind": "still",
            "name": .string(asset.url.lastPathComponent),
            "container": .text(asset.typeIdentifier),
            "bit_depth": asset.bitDepth.map { .int(Int64($0)) } ?? .null,
            "icc_profile_sha256": .text(asset.iccDigest),
            "width": .int(Int64(asset.width)),
            "height": .int(Int64(asset.height)),
            "orientation": .int(Int64(asset.orientation)),
            "source_profile_id": .string(asset.profile.rawValue),
            "profile_provenance": asset.declaredProfile ? "user_declared" : "verified_media",
            "frame_index_sha256": .null,
            "audio": .null
        ]
        try Self.bindDevelopment(asset.development, to: &manifest)
        return manifest
    }

    private func insertAsset(_ asset: StillAssetInput, probe: [String: WireValue], bytes: Data, digest: String,
                             bookmark: Data?, now: String) throws {
        let probeDigest = try registerJSON(probe, role: "import_manifest", at: now)
        if let row = try db.query("SELECT source_sha256,byte_length,probe_sha256 FROM source_assets WHERE id=?", [.uuid(asset.id)]).first {
            guard try row.text("source_sha256") == digest, try row.int("byte_length") == bytes.count,
                  try row.text("probe_sha256") == probeDigest else {
                throw PersistenceError.conflict("Source ID already belongs to different source facts")
            }
        } else {
            try db.execute("""
                INSERT INTO source_assets(id,source_sha256,media_kind,byte_length,probe_sha256,created_at)
                VALUES(?,?,'still',?,?,?)
                """, [.uuid(asset.id), .text(digest), .int(Int64(bytes.count)), .text(probeDigest), .text(now)])
        }
        if asset.managed {
            guard try register(bytes, mediaType: "application/octet-stream", role: "source", at: now) == digest else {
                throw PersistenceError.corrupt("Managed source changed before publication")
            }
            try edge(probeDigest, digest, role: "managed_original")
        }
        try insertLocator(assetID: asset.id, digest: digest, bookmark: bookmark, at: now)
    }

    func insertLocator(assetID: UUID, digest: String, bookmark: Data?, at time: String) throws {
        let path = "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)"
        try db.execute("""
            INSERT INTO source_locations(id,source_asset_id,locator_kind,bookmark,managed_relative_path,verified_sha256,last_verified_at)
            VALUES(?,?,?,?,?,?,?)
            """, [.uuid(Self.newID()), .uuid(assetID), .text(bookmark == nil ? "managed" : "external_bookmark"),
                  bookmark.map(SQLValue.blob) ?? .null, bookmark == nil ? .text(path) : .null, .text(digest), .text(time)])
    }

    public func importStill(projectID: UUID, expectedRevision: Int64, asset: StillAssetInput, recipe: RecipeV1,
                            commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try importStill(projectID: projectID, expectedRevision: expectedRevision, prepared: prepareStillImport(asset),
                        recipe: recipe, commandID: commandID)
    }

    package func importStill(projectID: UUID, expectedRevision: Int64, prepared admitted: PreparedStillImport,
                             recipe: RecipeV1, commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let asset = admitted.asset
        try Self.validateID(asset.clipID)
        _ = try recipe.validated()
        guard recipe.sourceAssetID == asset.id, recipe.clipInstanceID == asset.clipID,
              recipe.inputProfileID == asset.profile, recipe.globalOps == .identity, recipe.globalLUT == nil else {
            throw PersistenceError.invalid("Import must bind an identity recipe to the probed source and occurrence")
        }
        let manifest = try probe(asset, digest: admitted.digest, length: admitted.bytes.count)
        return try mutation(commandID: commandID, type: "ImportAsset", projectID: projectID, expectedRevision: expectedRevision,
                            payload: ["source_asset_id": .uuid(asset.id), "clip_instance_id": .uuid(asset.clipID),
                                      "import_manifest": .object(manifest), "locator": asset.managed ? "managed" : "external_bookmark",
                                      "location": .string(asset.url.absoluteString), "recipe": WireValue.encode(recipe)]) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            try insertAsset(asset, probe: manifest, bytes: admitted.bytes, digest: admitted.digest,
                            bookmark: admitted.bookmark, now: now)
            let mappingID = Self.newID()
            let shotID = Self.newID()
            let gradeID = Self.newID()
            let range: WireValue = .object(["start": .object(["ticks": "0", "timescale": 1]),
                                            "end": .object(["ticks": "1", "timescale": 1])])
            let mapping = try registerJSON(["schema_version": "1.0.0", "kind": "still", "source_range": range],
                                           role: "clip_mapping", at: now)
            let segmentation = try registerJSON(["schema_version": "1.0.0", "kind": "still", "source_range": range],
                                                role: "shot_segmentation", at: now)
            try db.execute("INSERT INTO clip_instances(id,project_id,source_asset_id,created_at) VALUES(?,?,?,?)",
                           [.uuid(asset.clipID), .uuid(projectID), .uuid(asset.id), .text(now)])
            try db.execute("""
                INSERT INTO clip_mapping_versions(id,clip_instance_id,source_start_ticks,source_end_ticks,source_timescale,mapping_sha256,created_at)
                VALUES(?,?,0,1,1,?,?)
                """, [.uuid(mappingID), .uuid(asset.clipID), .text(mapping), .text(now)])
            try db.execute("INSERT INTO shots(id,source_asset_id,start_ticks,end_ticks,timescale,segmentation_sha256) VALUES(?,?,0,1,1,?)",
                           [.uuid(shotID), .uuid(asset.id), .text(segmentation)])
            try insertGrade(id: gradeID, parentID: nil, mappingID: mappingID, project: project, recipe: recipe,
                            provenance: "import_identity", label: "Original", now: now)
            try db.execute("UPDATE clip_instances SET current_mapping_version_id=?,working_grade_version_id=? WHERE id=?",
                           [.uuid(mappingID), .uuid(gradeID), .uuid(asset.clipID)])
            return Mutation(bindings: ["clip": asset.clipID, "source_asset": asset.id, "grade": gradeID], semantic: true)
        }
    }

    public func importReference(projectID: UUID, expectedRevision: Int64, asset: StillAssetInput,
                                commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try importReference(projectID: projectID, expectedRevision: expectedRevision,
                            prepared: prepareStillImport(asset), commandID: commandID)
    }

    package func importReference(projectID: UUID, expectedRevision: Int64, prepared admitted: PreparedStillImport,
                                 commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let asset = admitted.asset
        let manifest = try probe(asset, digest: admitted.digest, length: admitted.bytes.count)
        return try mutation(commandID: commandID, type: "ImportReferenceAsset", projectID: projectID,
                            expectedRevision: expectedRevision, payload: ["source_asset_id": .uuid(asset.id),
                                "import_manifest": .object(manifest), "location": .string(asset.url.absoluteString),
                                "managed": .bool(asset.managed)]) { _, now in
            try insertAsset(asset, probe: manifest, bytes: admitted.bytes, digest: admitted.digest,
                            bookmark: admitted.bookmark, now: now)
            try db.execute("INSERT OR IGNORE INTO reference_asset_members(project_id,source_asset_id,imported_at) VALUES(?,?,?)",
                           [.uuid(projectID), .uuid(asset.id), .text(now)])
            return Mutation(bindings: ["source_asset": asset.id])
        }
    }

    public func referenceAssets(projectID: UUID) throws -> [AssetRecord] {
        try locked {
            _ = try project(id: projectID)
            return try db.query("SELECT source_asset_id FROM reference_asset_members WHERE project_id=? ORDER BY imported_at,source_asset_id",
                                [.uuid(projectID)]).map { try asset(id: $0.id("source_asset_id")) }
        }
    }

    /// Whether a photo or video, also one in Recently Deleted, came from a file with this content.
    public func hasSource(digest: String) throws -> Bool {
        try locked { try !db.query("SELECT 1 FROM source_assets WHERE source_sha256=? LIMIT 1", [.text(digest)]).isEmpty }
    }

    /// Links a byte-identical still original outside the library, including while managed bytes are available.
    public func linkExternalStillOriginal(projectID: UUID, expectedRevision: Int64, assetID: UUID,
                                          url: URL) throws -> CommandReceipt {
        try locked {
            guard try asset(id: assetID).mediaKind == .still, url.isFileURL else {
                throw PersistenceError.invalid("Choose the photo’s original file on this Mac.")
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard try !store.containsLibraryFile(url) else {
                throw PersistenceError.conflict("That file is inside the ThemeGrade library. Choose the original file outside it.")
            }
            return try relinkAsset(projectID: projectID, expectedRevision: expectedRevision, assetID: assetID, url: url)
        }
    }

    public func relinkAsset(projectID: UUID, expectedRevision: Int64, assetID: UUID, url: URL,
                            commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let (original, converted) = try locked { (try asset(id: assetID), try convertedOriginal(assetID)) }
        let checked = try fingerprintFile(url)
        let digest = checked.digest
        let isConverted = try converted.map { try checked.length == $0.int("byte_length") && digest == $0.text("original_sha256") } ?? false
        guard isConverted || (checked.length == original.byteLength && digest == original.sha256) else {
            throw PersistenceError.conflict("That file isn’t the same as the original. Choose the original, unedited file.")
        }
        let bookmark = try bookmarkForSource(url)
        return try mutation(commandID: commandID, type: "RelinkAsset", projectID: projectID, expectedRevision: expectedRevision,
                            payload: ["source_asset_id": .uuid(assetID), "sha256": .string(digest),
                                      "location": .string(url.absoluteString)]) { _, now in
            _ = try required("""
                SELECT source_asset_id FROM clip_instances WHERE project_id=? AND source_asset_id=?
                UNION SELECT source_asset_id FROM reference_asset_members WHERE project_id=? AND source_asset_id=?
                """, [.uuid(projectID), .uuid(assetID), .uuid(projectID), .uuid(assetID)], label: "Source in this project")
            try link(assetID, toCheckedFile: digest, bookmark: bookmark, isConverted: isConverted, at: now)
            return Mutation(bindings: ["source_asset": assetID])
        }
    }
}
