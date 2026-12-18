import Darwin
import Foundation
import ThemeGradeContracts

private let portableObjectLimit = 100_000

public enum BundleMediaPolicy: String, Sendable, CaseIterable {
    case linked
    case includeSources = "include_sources"
}

public struct PortableBundleResult: Equatable, Sendable {
    public let projectID: UUID?
    public let themeID: UUID
    public let themeVersionID: UUID
    public let linkedAssetIDs: [UUID]
}

private struct PortableOriginal: Equatable {
    let id: UUID
    let digest: String
    let length: Int64
    let displayName: String

    var fields: WireValue {
        .object(["asset_id": .uuid(id), "sha256": .string(digest),
                 "byte_length": .string(String(length)), "display_name": .string(displayName)])
    }

    init(asset: AssetRecord) {
        id = asset.id
        digest = asset.sha256
        length = asset.byteLength
        displayName = asset.name
    }

    init(wire: WireValue) throws {
        guard let object = wire.objectValue,
              Set(object.keys) == ["asset_id", "sha256", "byte_length", "display_name"],
              let id = object["asset_id"]?.uuidValue, UUIDv7.isValid(id),
              let hash = object["sha256"]?.stringValue, ContentDigest.isValid(hash),
              let countText = object["byte_length"]?.stringValue,
              let length = Int64(countText), length >= 0, String(length) == countText,
              let name = object["display_name"]?.stringValue, !name.isEmpty,
              !name.contains("/"), !name.contains("\u{0}"), name != ".", name != ".." else {
            throw PersistenceError.invalid("Invalid original-media entry in portable bundle")
        }
        self.id = id
        self.digest = hash
        self.length = length
        self.displayName = name
    }
}

extension ProjectCoordinator {
    public func exportProjectBundle(projectID: UUID, to destination: URL,
                                    mediaPolicy: BundleMediaPolicy = .linked) throws -> PortableBundleResult {
        try locked {
            let project = try self.project(id: projectID)
            return try exportBundle(projectID: projectID, themeID: project.themeID, versionID: project.themeVersionID,
                                    destination: destination, mediaPolicy: mediaPolicy)
        }
    }

    public func exportThemeBundle(themeID: UUID, versionID: UUID, to destination: URL,
                                  mediaPolicy: BundleMediaPolicy = .linked) throws -> PortableBundleResult {
        try locked {
            _ = try requireThemeVersion(versionID, themeID: themeID)
            return try exportBundle(projectID: nil, themeID: themeID, versionID: versionID,
                                    destination: destination, mediaPolicy: mediaPolicy)
        }
    }

    /// What a full theme bundle of this version would carry, for review before export. Reads only.
    public func themeBundleContents(themeID: UUID, versionID: UUID) throws -> ThemeBundleContents {
        try locked {
            let theme = try self.theme(id: themeID)
            let version = try requireThemeVersion(versionID, themeID: themeID)
            let members = try themeMembers(themeID: themeID, versionID: versionID)
            let (snapshot, _) = try bundleSnapshot(projectID: nil, themeID: themeID, versionID: versionID, mediaPolicy: .linked)
            let images = snapshot.rows("blob_records").filter { row in
                ThemeBundleContents.isImage(mediaType: row["media_type"]?.stringValue ?? "")
            }
            return ThemeBundleContents(themeName: theme.name, versionOrdinal: try version.int("ordinal"),
                                       isCurrentVersion: theme.currentVersionID == versionID,
                                       exampleCount: members.examples.count, ruleCount: members.rules.count,
                                       imageCount: images.count)
        }
    }

    private func exportBundle(projectID: UUID?, themeID: UUID, versionID: UUID, destination: URL,
                              mediaPolicy: BundleMediaPolicy) throws -> PortableBundleResult {
        guard destination.isFileURL, destination.pathExtension.lowercased() == "themegrade",
              !FileManager.default.fileExists(atPath: destination.path) else {
            throw PersistenceError.invalid("A file with that name is already there. Choose another name or folder on this Mac.")
        }
        try recoverManagedCopyRetirements()
        let (snapshot, originals) = try bundleSnapshot(projectID: projectID, themeID: themeID, versionID: versionID,
                                                       mediaPolicy: mediaPolicy)
        let artifacts = try snapshot.rows("blob_records").map { row -> (digest: String, length: Int64) in
            guard let digest = row["sha256"]?.stringValue, ContentDigest.isValid(digest),
                  let bytes = row["byte_length"]?.stringValue, let length = Int64(bytes), length >= 0 else {
                throw PersistenceError.corrupt("Missing length or digest for included artifact")
            }
            return (digest, length)
        }
        var objectDigests = Set(artifacts.map(\.digest))
        var externalCopies: [PortableOriginal] = []
        if mediaPolicy == .includeSources {
            let own = try projectID.map(projectAssets) ?? []
            for original in originals {
                // The original of a photo that a theme was taught from may have been deleted for good since.
                if try !own.contains(original.id) && sourceLocations(original.id).isEmpty { continue }
                if objectDigests.insert(original.digest).inserted { externalCopies.append(original) }
            }
        }
        try Self.validateBundleObjectCount(objectDigests.count)
        let staging = destination.deletingLastPathComponent().appending(path: ".bundle-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let packageStore = try ContentStore(root: staging)
        for artifact in artifacts { try store.copyObject(artifact.digest, length: artifact.length, to: packageStore) }
        for original in externalCopies {
            if try sourceLocations(original.id).isEmpty, try convertedOriginal(original.id) != nil {
                // Its copy was replaced by the original it was made from. The bundle still carries the copy.
                let copy = try rebuildConversion?(stillSource(assetID: original.id))
                guard let copy, try packageStore.put(copy) == original.digest else {
                    throw PersistenceError.conflict("macOS now converts \(try asset(id: original.id).name) differently, so its original can’t be included. Save the project with linked originals instead.")
                }
                continue
            }
            let url = try sourceURL(assetID: original.id)
            try packageStore.copyExternalFile(url, digest: original.digest, length: original.length)
        }
        let manifest: [String: WireValue] = [
            "schema_version": "1.0.0", "bundle_id": .uuid(Self.newID()), "created_at": .string(Self.timestamp()),
            "kind": projectID == nil ? "theme" : "project", "project_id": .uuid(projectID),
            "theme_id": .uuid(themeID), "theme_version_id": .uuid(versionID), "media_policy": .string(mediaPolicy.rawValue),
            "selected_clip_ids": .array(snapshot.rows("clip_instances").compactMap { row in
                row["project_id"]?.uuidValue == projectID && projectID != nil ? row["id"]?.stringValue : nil
            }.sorted().map(WireValue.string)),
            "required_engine_versions": .array([.string(RecipeV1.engineVersion)]),
            "object_digests": .array(objectDigests.sorted().map(WireValue.string)),
            "originals": .array(originals.map(\.fields))
        ]
        let entities: [String: WireValue] = ["schema_version": "1.0.0", "tables": .object(snapshot.wireTables())]
        let manifestBytes = try CanonicalJSON.encode(manifest)
        let entityBytes = try CanonicalJSON.encode(entities)
        guard manifestBytes.count <= 16 * 1024 * 1024, entityBytes.count <= 64 * 1024 * 1024 else {
            throw PersistenceError.invalid("Portable manifest or entities exceed the supported bound")
        }
        var checksums: [String: WireValue] = ["manifest.json": .string(ContentDigest.sha256(manifestBytes)),
                                              "entities.json": .string(ContentDigest.sha256(entityBytes))]
        for digest in objectDigests {
            checksums[Self.objectPath(digest)] = .string(digest)
        }
        try manifestBytes.write(to: staging.appending(path: "manifest.json"), options: .atomic)
        try entityBytes.write(to: staging.appending(path: "entities.json"), options: .atomic)
        try CanonicalJSON.encode(["schema_version": "1.0.0", "files": .object(checksums)] as [String: WireValue])
            .write(to: staging.appending(path: "checksums.json"), options: .atomic)
        try FileManager.default.moveItem(at: staging, to: destination)
        return PortableBundleResult(projectID: projectID, themeID: themeID, themeVersionID: versionID,
                                    linkedAssetIDs: mediaPolicy == .linked ? originals.map(\.id) : [])
    }

    /// Freezes the entity closure of one theme version, and of its project when given, in one read transaction.
    private func bundleSnapshot(projectID: UUID?, themeID: UUID, versionID: UUID,
                                mediaPolicy: BundleMediaPolicy) throws -> (rows: BundleRows, originals: [PortableOriginal]) {
        // All selections and pointers are frozen in one read transaction. Large objects are immutable.
        try db.script("BEGIN")
        do {
            var hidden: Set<UUID> = [], shown: Set<UUID> = []
            if let projectID {
                shown = Set(try clips(projectID: projectID).map(\.id))
                hidden = Set(try db.query("SELECT id FROM clip_instances WHERE project_id=?", [.uuid(projectID)]).map { try $0.id("id") }).subtracting(shown)
            }
            var rows = try BundleRows(db: db, mediaPolicy: mediaPolicy, projectID: projectID,
                                     supportingTheme: (themeID, versionID))
            if let projectID {
                try rows.start(table: "projects", sql: "SELECT * FROM projects WHERE id=? AND deleted_at IS NULL",
                               values: [.uuid(projectID)])
            }
            try rows.start(table: "theme_versions", sql: "SELECT * FROM theme_versions WHERE id=? AND theme_id=?",
                           values: [.uuid(versionID), .uuid(themeID)])
            try rows.complete(gradeDependencies: { id in
                let (recipe, unlockEvent) = try verifyStoredAppearanceGrade(id)
                let masks = Set(recipe.localLayers.map(\.maskRevisionDigest) + recipe.appearanceLocks.map(\.maskRevisionDigest))
                return (masks, unlockEvent)
            }, maskReviewEvent: { row in
                try maskBundle(row).samples.first?.provenance.reviewEventID
            }, parentVersion: { id in
                try joinedParent(of: id) { try isRemoved(.version, $0) }
            }, concernsRemoved: { event in
                try !hidden.isEmpty && concernsOnly(hidden, others: shown, digest: event.text("payload_sha256"))
            })
            let originals = try rows.rows("source_assets").map { item in
                guard let id = item["id"]?.uuidValue else { throw PersistenceError.corrupt("Invalid source row identity") }
                return try PortableOriginal(asset: asset(id: id))
            }.sorted { $0.id.uuidString < $1.id.uuidString }
            try db.script("COMMIT")
            return (rows, originals)
        } catch {
            try? db.script("ROLLBACK")
            throw error
        }
    }

    private func projectAssets(_ projectID: UUID) throws -> Set<UUID> {
        Set(try db.query("""
            SELECT source_asset_id FROM clip_instances WHERE project_id=?1 AND \(Self.notRemoved(.clip, "clip_instances.id"))
            UNION SELECT source_asset_id FROM reference_asset_members WHERE project_id=?1
            """, [.uuid(projectID)]).map { try $0.id("source_asset_id") })
    }

    private static func validateBundleObjectCount(_ count: Int) throws {
        guard count <= portableObjectLimit else {
            throw PersistenceError.invalid("Portable bundles support up to 100,000 objects")
        }
    }

    private static func objectPath(_ digest: String) -> String {
        "objects/sha256/\(digest.prefix(2))/\(digest.dropFirst(2).prefix(2))/\(digest)"
    }

    public func importBundle(from source: URL,
                             maxBytes: Int64 = 50 * 1024 * 1024 * 1024) throws -> PortableBundleResult {
        try locked {
            let result = try importPortableBundle(from: source, maxBytes: maxBytes, themeOnly: false)
            if result.projectID == nil { _ = try separateImportedThemeName(result.themeID) }
            return result
        }
    }

    /// Imports a theme bundle as a new theme. A project bundle, or a theme this library already holds, is refused
    /// before anything is copied. When another theme already uses the name, the new theme is renamed so both stay
    /// distinguishable; the existing theme is never changed.
    public func importThemeBundle(from source: URL,
                                  maxBytes: Int64 = 50 * 1024 * 1024 * 1024) throws -> ThemeImportResult {
        try locked {
            let result = try importPortableBundle(from: source, maxBytes: maxBytes, themeOnly: true)
            let renamedFrom = try separateImportedThemeName(result.themeID)
            let theme = try self.theme(id: result.themeID)
            return ThemeImportResult(theme: theme, renamedFrom: renamedFrom,
                                     exampleCount: try approvedExamples(themeID: theme.id, versionID: theme.currentVersionID).count,
                                     ruleCount: try themeMembers(themeID: theme.id, versionID: theme.currentVersionID).rules.count)
        }
    }

    /// Gives a newly imported theme a distinct name when another theme already uses its name. Returns the bundle's name.
    private func separateImportedThemeName(_ themeID: UUID) throws -> String? {
        let imported = try theme(id: themeID)
        let others = Set(try themes(includeArchived: true).filter { $0.id != themeID }.map { $0.name.lowercased() })
        guard others.contains(imported.name.lowercased()) else { return nil }
        var attempt = 1
        var name: String
        repeat {
            let suffix = attempt == 1 ? " (imported)" : " (imported \(attempt))"
            let base = String(String.UnicodeScalarView(imported.name.unicodeScalars.prefix(120 - suffix.unicodeScalars.count)))
            name = base.trimmingCharacters(in: .whitespaces) + suffix
            attempt += 1
        } while others.contains(name.lowercased())
        _ = try renameTheme(themeID: themeID, expectedMetadataRevision: imported.metadataRevision, name: name)
        return imported.name
    }

    private func importPortableBundle(from source: URL, maxBytes: Int64, themeOnly: Bool) throws -> PortableBundleResult {
        try locked {
            guard source.isFileURL, source.pathExtension.lowercased() == "themegrade", maxBytes > 0 else {
                throw PersistenceError.invalid("Choose a .themegrade file on this Mac.")
            }
            let selected = source.standardizedFileURL
            let scoped = selected.startAccessingSecurityScopedResource()
            defer { if scoped { selected.stopAccessingSecurityScopedResource() } }
            let rootFacts = try selected.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard rootFacts.isDirectory == true, rootFacts.isSymbolicLink != true else {
                throw PersistenceError.invalid("Only a verified .themegrade directory bundle is supported")
            }
            let directory = try ContentStore.openAuthorizedDirectory(selected)
            defer { close(directory) }
            // Directory enumeration uses normalized paths. Actual reads and copies
            // stay anchored to the selected directory descriptor.
            let resolved = selected.resolvingSymlinksInPath()
            var metadataBytesRemaining = maxBytes
            func read(_ path: String, limit: Int64) throws -> Data {
                let bytes = try ContentStore.readAuthorizedFile(
                    directory: directory, relativePath: path, limit: min(metadataBytesRemaining, limit))
                metadataBytesRemaining -= Int64(bytes.count)
                return bytes
            }
            func object(_ bytes: Data) throws -> [String: WireValue] {
                let canonical = try CanonicalJSON.canonicalize(bytes)
                guard canonical == bytes,
                      let dict = try JSONDecoder().decode(WireValue.self, from: canonical).objectValue,
                      dict["schema_version"]?.stringValue == "1.0.0" else {
                    throw PersistenceError.invalid("Malformed, noncanonical or unsupported bundle JSON")
                }
                return dict
            }
            let sumData = try read("checksums.json", limit: 32 * 1024 * 1024)
            let manifestData = try read("manifest.json", limit: 16 * 1024 * 1024)
            let entityData = try read("entities.json", limit: 64 * 1024 * 1024)
            let checksum = try object(sumData)
            guard Set(checksum.keys) == ["schema_version", "files"],
                  let checks = checksum["files"]?.objectValue,
                  checks["manifest.json"]?.stringValue == ContentDigest.sha256(manifestData),
                  checks["entities.json"]?.stringValue == ContentDigest.sha256(entityData) else {
                throw PersistenceError.corrupt("Bundle manifest or entity checksum mismatch")
            }
            let manifest = try object(manifestData)
            let keys: Set<String> = ["schema_version", "bundle_id", "created_at", "kind", "project_id", "theme_id",
                                     "theme_version_id", "media_policy", "selected_clip_ids", "required_engine_versions",
                                     "object_digests", "originals"]
            let projectID = manifest["project_id"]?.uuidValue
            guard Set(manifest.keys) == keys, let bundleID = manifest["bundle_id"]?.uuidValue, UUIDv7.isValid(bundleID),
                  let themeID = manifest["theme_id"]?.uuidValue, UUIDv7.isValid(themeID),
                  let versionID = manifest["theme_version_id"]?.uuidValue, UUIDv7.isValid(versionID),
                  let policyRaw = manifest["media_policy"]?.stringValue,
                  let policy = BundleMediaPolicy(rawValue: policyRaw),
                  let kind = manifest["kind"]?.stringValue,
                  (kind == "project" && projectID.map(UUIDv7.isValid) == true || kind == "theme" && projectID == nil),
                  let samples = manifest["originals"]?.arrayValue,
                  let objectValues = manifest["object_digests"]?.arrayValue else {
                throw PersistenceError.invalid("Bundle manifest fields or identity are invalid")
            }
            guard let engineValues = manifest["required_engine_versions"]?.arrayValue else {
                throw PersistenceError.invalid("Bundle engine requirements must be a nonempty list of unique names")
            }
            let engineNames = engineValues.compactMap(\.stringValue)
            guard !engineNames.isEmpty, engineNames.count == engineValues.count,
                  Set(engineNames).count == engineNames.count, engineNames.allSatisfy({ !$0.isEmpty }) else {
                throw PersistenceError.invalid("Bundle engine requirements must be a nonempty list of unique names")
            }
            guard engineNames == [RecipeV1.engineVersion] else {
                throw PersistenceError.invalid("This bundle requires a colour engine unavailable in this build")
            }
            if themeOnly, kind != "theme" { throw ThemeBundleIssue.notATheme }
            // Theme records are immutable history bound to their IDs, so a theme already here is never merged or remapped.
            if kind == "theme", let existing = try findTheme(themeID) {
                throw ThemeBundleIssue.alreadyInLibrary(name: existing.name)
            }
            try Self.validateBundleObjectCount(objectValues.count)
            let digests = objectValues.compactMap(\.stringValue)
            guard digests.count == objectValues.count, digests == Array(Set(digests)).sorted(),
                  digests.allSatisfy(ContentDigest.isValid) else {
                throw PersistenceError.invalid("Bundle object list is not a sorted list of unique digests")
            }
            let originals = try samples.map(PortableOriginal.init(wire:))
            guard Set(originals.map(\.id)).count == originals.count else {
                throw PersistenceError.invalid("Duplicate original source IDs")
            }
            let objectPaths = Set(digests.map(Self.objectPath))
            guard Set(checks.keys) == objectPaths.union(["manifest.json", "entities.json"]),
                  digests.allSatisfy({ checks[Self.objectPath($0)]?.stringValue == $0 }) else {
                throw PersistenceError.invalid("Bundle checksum catalogue is inconsistent")
            }
            let fileSizes = try bundleFiles(resolved, expectedFiles: objectPaths.union(["manifest.json", "entities.json", "checksums.json"]),
                                            maxBytes: maxBytes)
            guard fileSizes["checksums.json"] == Int64(sumData.count),
                  fileSizes["manifest.json"] == Int64(manifestData.count),
                  fileSizes["entities.json"] == Int64(entityData.count) else {
                throw PersistenceError.corrupt("Bundle metadata lengths changed while opening the bundle")
            }
            let entities = try object(entityData)
            guard Set(entities.keys) == ["schema_version", "tables"], let rawTables = entities["tables"]?.objectValue,
                  Set(rawTables.keys).isSubset(of: BundleRows.tables) else {
                throw PersistenceError.invalid("Unexpected portable entity types")
            }
            let importer = try BundleRows(db: db, mediaPolicy: policy, projectID: projectID)
            var records: [String: [[String: WireValue]]] = [:]
            var count = 0
            for (table, value) in rawTables {
                guard let rows = value.arrayValue else { throw PersistenceError.invalid("Invalid portable table rows") }
                count += rows.count
                guard count <= 250_000 else { throw PersistenceError.invalid("Bundle exceeds the portable row limit") }
                let schema = try importer.schema(for: table)
                records[table] = try rows.map { value in
                    guard let row = value.objectValue else { throw PersistenceError.invalid("Invalid portable entity") }
                    _ = try importer.bind(row, schema: schema)
                    return row
                }
            }
            try validateBundleClosure(records, originals: originals, projectID: projectID, themeID: themeID,
                                      versionID: versionID, manifest: manifest)
            var expectedObjects: [String: Int64] = [:]
            for item in records["blob_records", default: []] {
                guard let digest = item["sha256"]?.stringValue, ContentDigest.isValid(digest),
                      let length = item["byte_length"]?.stringValue.flatMap(Int64.init), length >= 0,
                      expectedObjects.updateValue(length, forKey: digest) == nil else {
                    throw PersistenceError.invalid("Invalid or duplicate blob record in bundle")
                }
            }
            let left = Set(records["removals", default: []].compactMap { $0["item_id"]?.uuidValue })
            let ownAssets = Set((records["clip_instances", default: []].filter { $0["id"]?.uuidValue.map(left.contains) != true } + records["reference_asset_members", default: []]).compactMap { row in
                row["project_id"]?.uuidValue == projectID && projectID != nil ? row["source_asset_id"]?.uuidValue : nil
            })
            let carried = originals.filter { ownAssets.contains($0.id) || digests.contains($0.digest) }
            if policy == .includeSources {
                for original in carried {
                    if let existing = expectedObjects[original.digest], existing != original.length {
                        throw PersistenceError.invalid("Included media length differs from the blob record")
                    }
                    expectedObjects[original.digest] = original.length
                }
            }
            guard Set(expectedObjects.keys) == Set(digests),
                  expectedObjects.allSatisfy({ fileSizes[Self.objectPath($0.key)] == $0.value }) else {
                throw PersistenceError.corrupt("Bundle object count or byte length differs from its entity closure")
            }
            for (digest, length) in expectedObjects {
                try requireNoPendingCopyRetirement(digest)
                try store.copyAuthorizedFile(directory: directory, relativePath: Self.objectPath(digest),
                                             digest: digest, length: length)
            }
            try db.transaction {
                try db.script("PRAGMA defer_foreign_keys=ON")
                for digest in expectedObjects.keys { try prepareBlobPublication(digest) }
                for table in records.keys.sorted() {
                    for row in records[table, default: []] { try importer.insert(row, into: table) }
                }
                if policy == .includeSources {
                    for item in carried {
                        let now = Self.timestamp()
                        try db.execute("""
                            INSERT OR IGNORE INTO blob_records(sha256,byte_length,media_type,role,created_at)
                            VALUES(?,?,'application/octet-stream','source',?)
                            """, [.text(item.digest), .int(item.length), .text(now)])
                        if try db.query("SELECT id FROM source_locations WHERE source_asset_id=? AND locator_kind='managed'",
                                        [.uuid(item.id)]).isEmpty {
                            try insertLocator(assetID: item.id, digest: item.digest, bookmark: nil, at: now)
                        }
                    }
                }
                for grade in records["grade_versions", default: []] {
                    guard let id = grade["id"]?.uuidValue else { throw PersistenceError.invalid("Invalid grade UUID") }
                    try verifyStoredAppearanceGrade(id)
                }
                for selection in records["reference_selection_versions", default: []] {
                    guard let id = selection["id"]?.uuidValue, let owner = selection["project_id"]?.uuidValue else {
                        throw PersistenceError.invalid("Invalid reference selection identity")
                    }
                    try verifyStoredReferenceSelection(versionID: id, projectID: owner)
                }
                try db.verify()
                try verifyAcceptedGrades()
                try verifyExampleEvidence()
                try verifyStoredMasks()
                try verifyStoredFCPXMLImports()
            }
            return PortableBundleResult(projectID: projectID, themeID: themeID, themeVersionID: versionID,
                                        linkedAssetIDs: policy == .linked ? originals.map(\.id) : [])
        }
    }

    private func bundleFiles(_ source: URL, expectedFiles: Set<String>, maxBytes: Int64) throws -> [String: Int64] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let entries = FileManager.default.enumerator(at: source, includingPropertiesForKeys: Array(keys)) else {
            throw PersistenceError.invalid("Cannot enumerate bundle entries")
        }
        var directories = Set<String>()
        for path in expectedFiles {
            let components = path.split(separator: "/")
            for count in 1..<components.count {
                directories.insert(components.prefix(count).joined(separator: "/"))
            }
        }
        // An empty project/theme can have no blobs other than its version. Allow the canonical empty object directory.
        directories.formUnion(["objects", "objects/sha256"])
        guard let sourcePath = realpath(source.path, nil) else { throw PersistenceError.invalid("Cannot resolve bundle directory") }
        defer { free(sourcePath) }
        let prefix = String(cString: sourcePath) + "/"
        var bytes: [String: Int64] = [:]
        var total: Int64 = 0
        for case let entry as URL in entries {
            let facts = try entry.resourceValues(forKeys: keys)
            guard facts.isSymbolicLink != true, let entryPath = realpath(entry.path, nil) else {
                throw PersistenceError.invalid("Unexpected symbolic link or inaccessible bundle entry")
            }
            defer { free(entryPath) }
            let normalized = String(cString: entryPath)
            guard normalized.hasPrefix(prefix) else { throw PersistenceError.invalid("Bundle entry escapes the selected directory") }
            let relative = String(normalized.dropFirst(prefix.count))
            if facts.isDirectory == true {
                guard directories.contains(relative) else { throw PersistenceError.invalid("Unexpected bundle directory") }
                continue
            }
            guard facts.isRegularFile == true, expectedFiles.contains(relative), let size = facts.fileSize, size >= 0,
                  bytes.updateValue(Int64(size), forKey: relative) == nil, Int64(size) <= maxBytes - total else {
                throw PersistenceError.invalid("Unexpected file, duplicate path or exceeded bundle size")
            }
            total += Int64(size)
        }
        guard Set(bytes.keys) == expectedFiles else { throw PersistenceError.missing("Required bundle file") }
        return bytes
    }

    private func validateBundleClosure(_ tables: [String: [[String: WireValue]]], originals: [PortableOriginal],
                                       projectID: UUID?, themeID: UUID, versionID: UUID,
                                       manifest: [String: WireValue]) throws {
        guard tables["themes", default: []].contains(where: { $0["id"]?.uuidValue == themeID }),
              tables["theme_versions", default: []].contains(where: {
                  $0["id"]?.uuidValue == versionID && $0["theme_id"]?.uuidValue == themeID
              }) else {
            throw PersistenceError.invalid("Bundle is missing its pinned theme version")
        }
        if let projectID {
            guard tables["projects", default: []].contains(where: {
                $0["id"]?.uuidValue == projectID && $0["theme_id"]?.uuidValue == themeID &&
                    $0["theme_version_id"]?.uuidValue == versionID && $0["deleted_at"]?.stringValue == nil
            }) else {
                throw PersistenceError.invalid("Bundle is missing its selected project or theme pin")
            }
        }
        for row in tables["projects", default: []] where row["id"]?.uuidValue != projectID {
            guard row["deleted_at"]?.stringValue != nil, row["active_reference_selection_version_id"]?.uuidValue == nil else {
                throw PersistenceError.invalid("Unexpected second editable project in bundle")
            }
        }
        let primaryClips = tables["clip_instances", default: []].compactMap { row in
            row["project_id"]?.uuidValue == projectID && projectID != nil ? row["id"]?.stringValue : nil
        }.sorted()
        guard manifest["selected_clip_ids"]?.arrayValue?.compactMap(\.stringValue) == primaryClips,
              originals.count == tables["source_assets", default: []].count else {
            throw PersistenceError.invalid("Bundle clip or original list does not match its entity closure")
        }
        let originalByID = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, $0) })
        for row in tables["source_assets", default: []] {
            guard let id = row["id"]?.uuidValue, let original = originalByID[id],
                  row["source_sha256"]?.stringValue == original.digest,
                  row["byte_length"]?.stringValue == String(original.length) else {
                throw PersistenceError.invalid("Original-media manifest disagrees with asset identity")
            }
        }
    }
}
