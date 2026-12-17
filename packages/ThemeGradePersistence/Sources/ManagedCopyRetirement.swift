import Foundation
import ThemeGradeContracts

public struct ManagedCopyRetirementCandidate: Equatable, Sendable {
    public let assetID: UUID
    public let displayName: String
    public let sourceSHA256: String
    public let byteLength: Int64
    public let blockReason: String?
    let externalLocationID: UUID?
    let identity: ContentStore.ObjectIdentity?
}

extension ProjectCoordinator {
    /// Lists projects available for managed-copy review while keeping them out of the live library.
    public func removedProjects() throws -> [ProjectRecord] {
        try locked {
            try db.query("SELECT * FROM projects WHERE deleted_at IS NOT NULL ORDER BY deleted_at DESC,id")
                .map(decodeProject)
        }
    }

    /// Reviews still-source copies after the project has left the live library.
    public func managedCopiesForRetirement(projectID: UUID) throws -> [ManagedCopyRetirementCandidate] {
        try locked {
            try requireRemovedProject(projectID)
            let candidates = try db.query("""
                SELECT DISTINCT a.id FROM source_assets a
                JOIN source_locations l ON l.source_asset_id=a.id AND l.locator_kind='managed'
                WHERE a.id IN (
                    SELECT source_asset_id FROM clip_instances WHERE project_id=?
                    UNION SELECT source_asset_id FROM reference_asset_members WHERE project_id=?
                ) AND NOT EXISTS (
                    SELECT 1 FROM managed_copy_retirements r WHERE r.sha256=a.source_sha256 AND r.state='retired'
                )
                ORDER BY a.id
                """, [.uuid(projectID), .uuid(projectID)])
            return try candidates.map { try reviewManagedCopy(projectID: projectID, assetID: $0.id("id")) }
        }
    }

    /// Executes one separately confirmed copy retirement. Reusing the command ID acknowledges its saved outcome.
    public func retireManagedCopy(projectID: UUID, confirmed: ManagedCopyRetirementCandidate,
                                  commandID: UUID = UUIDv7.make()) throws {
        try Self.validateID(commandID)
        try locked {
            guard let external = confirmed.externalLocationID, let identity = confirmed.identity, confirmed.blockReason == nil else {
                throw PersistenceError.conflict(confirmed.blockReason ?? "Review the managed source before confirming removal")
            }
            if let existing = try retirement(commandID) {
                guard try existing.id("project_id") == projectID,
                      try existing.id("source_asset_id") == confirmed.assetID,
                      try existing.text("sha256") == confirmed.sourceSHA256,
                      try existing.int("byte_length") == confirmed.byteLength,
                      try existing.id("external_location_id") == external,
                      try Self.retirementIdentity(existing) == identity else {
                    throw PersistenceError.conflict("IDEMPOTENCY_MISMATCH")
                }
            } else {
                guard try db.query("SELECT 1 FROM command_results WHERE command_id=?", [.uuid(commandID)]).isEmpty else {
                    throw PersistenceError.conflict("IDEMPOTENCY_MISMATCH")
                }
                try requireRemovedProject(projectID)
                let current = try reviewManagedCopy(projectID: projectID, assetID: confirmed.assetID)
                guard current == confirmed else {
                    throw PersistenceError.conflict(current.blockReason ?? "The managed source review changed. Review it again to confirm removal")
                }
                try db.transaction {
                    _ = try db.execute("""
                        INSERT INTO managed_copy_retirements(command_id,project_id,source_asset_id,sha256,byte_length,
                            external_location_id,device,inode,birth_seconds,birth_nanoseconds,state)
                        VALUES(?,?,?,?,?,?,?,?,?,?,'pending')
                        """, [.uuid(commandID), .uuid(projectID), .uuid(confirmed.assetID), .text(confirmed.sourceSHA256),
                              .int(confirmed.byteLength), .uuid(external), .int(identity.device), .int(identity.inode),
                              .int(identity.birthSeconds), .int(identity.birthNanoseconds)])
                }
                try faultInjector?(.afterManagedCopyRetirementIntent)
            }
            let saved = try required("SELECT * FROM managed_copy_retirements WHERE command_id=?", [.uuid(commandID)],
                                     label: "Managed source retirement")
            try finishManagedCopyRetirement(saved)
            if let failure = try retirement(commandID)?["failure"].string {
                throw PersistenceError.conflict(failure)
            }
        }
    }

    private func retirement(_ commandID: UUID) throws -> SQLRow? {
        try db.query("SELECT * FROM managed_copy_retirements WHERE command_id=?", [.uuid(commandID)]).first
    }

    func recoverManagedCopyRetirements() throws {
        for row in try db.query("SELECT * FROM managed_copy_retirements WHERE state='pending' ORDER BY command_id") {
            try finishManagedCopyRetirement(row)
        }
    }

    func requireNoPendingCopyRetirement(_ digest: String) throws {
        let pending = try db.query("SELECT 1 FROM managed_copy_retirements WHERE sha256=? AND state='pending'", [.text(digest)])
        guard pending.isEmpty else {
            throw PersistenceError.conflict("A confirmed managed-copy retirement must finish before publishing the same content")
        }
    }

    /// Called by each publication path in the transaction that makes the verified bytes available.
    func prepareBlobPublication(_ digest: String) throws {
        try requireNoPendingCopyRetirement(digest)
        try db.execute("UPDATE managed_copy_retirements SET state='reactivated' WHERE sha256=? AND state='retired'", [.text(digest)])
        try db.execute("DELETE FROM blob_sweeps WHERE sha256=?", [.text(digest)])
    }

    private func requireRemovedProject(_ projectID: UUID) throws {
        let row = try required("SELECT deleted_at FROM projects WHERE id=?", [.uuid(projectID)], label: "Project")
        guard row["deleted_at"].string != nil else {
            throw PersistenceError.conflict("Remove the project from the live library before retiring a managed copy")
        }
    }

    private func reviewManagedCopy(projectID: UUID, assetID: UUID) throws -> ManagedCopyRetirementCandidate {
        let original = try asset(id: assetID)
        var reason: String?
        var external: UUID?
        var identity: ContentStore.ObjectIdentity?
        do {
            try requireNoPendingCopyRetirement(original.sha256)
            try checkManagedCopyDependencies(projectID: projectID, asset: original)
            external = try verifiedExternalReplacement(original)
            identity = try store.objectIdentity(original.sha256, length: original.byteLength)
        } catch let error as PersistenceError {
            reason = Self.retirementFailureReason(error)
        }
        return ManagedCopyRetirementCandidate(assetID: assetID, displayName: original.name, sourceSHA256: original.sha256,
                                              byteLength: original.byteLength, blockReason: reason,
                                              externalLocationID: external, identity: identity)
    }

    private func checkManagedCopyDependencies(projectID: UUID, asset: AssetRecord) throws {
        let digest = SQLValue.text(asset.sha256)
        let assetID = SQLValue.uuid(asset.id)
        let project = SQLValue.uuid(projectID)
        guard asset.mediaKind == .still else {
            throw PersistenceError.conflict("This version can review still originals for managed-copy retirement")
        }
        let blob = try required("SELECT role,byte_length FROM blob_records WHERE sha256=?", [digest], label: "Managed source object")
        guard try blob.text("role") == "source", try blob.int("byte_length") == asset.byteLength else {
            throw PersistenceError.conflict("The object is registered for a purpose beyond the managed source")
        }
        guard try db.query("SELECT 1 FROM reference_asset_members WHERE source_asset_id=? LIMIT 1", [assetID]).isEmpty else {
            throw PersistenceError.conflict("Retained reference membership uses this source")
        }
        if let hold = try db.query("SELECT retained_by FROM independently_retained_blobs WHERE sha256=?", [digest]).first {
            if hold["retained_by"].string == "legacy_source" {
                throw PersistenceError.conflict("This source predates managed-copy ownership tracking and must stay in the library")
            }
            throw PersistenceError.conflict("The same content is used by another retained artifact")
        }
        // Older open clients can use managed paths and stage bytes outside the SQLite writer transaction.
        let origin = try required("SELECT origin FROM managed_copy_retirement_origin WHERE id=1",
                                  label: "Managed-copy retirement origin")
        guard origin["origin"].string == "fresh" else {
            throw PersistenceError.conflict("Physical retirement is unavailable in a migrated library because older clients may still access managed copies")
        }
        let canonical = "objects/sha256/\(asset.sha256.prefix(2))/\(asset.sha256.dropFirst(2).prefix(2))/\(asset.sha256)"
        let locators = try db.query("""
            SELECT source_asset_id,verified_sha256,managed_relative_path FROM source_locations
            WHERE locator_kind='managed' AND (managed_relative_path=? OR verified_sha256=? OR source_asset_id=?)
            """, [.text(canonical), digest, assetID])
        guard !locators.isEmpty, locators.allSatisfy({
            $0["source_asset_id"].id == asset.id && $0["verified_sha256"].string == asset.sha256 &&
            $0["managed_relative_path"].string == canonical
        }) else {
            throw PersistenceError.conflict("The managed copy has shared or inconsistent source locators")
        }
        guard try db.query("SELECT 1 FROM source_assets WHERE source_sha256=? AND id<>? LIMIT 1", [digest, assetID]).isEmpty,
              try db.query("SELECT 1 FROM clip_instances WHERE source_asset_id=? AND project_id<>? LIMIT 1", [assetID, project]).isEmpty,
              try db.query("SELECT 1 FROM clip_instances WHERE source_asset_id=? AND project_id=? LIMIT 1", [assetID, project]).count == 1 else {
            throw PersistenceError.conflict("Another project, source asset, or reference uses the same original")
        }
        guard try db.query("""
            SELECT 1 FROM approved_examples WHERE source_asset_id=?
            UNION ALL SELECT 1 FROM clip_instances WHERE source_asset_id=? AND accepted_grade_version_id IS NOT NULL
            UNION ALL SELECT 1 FROM feedback_events f JOIN grade_versions g ON g.id=f.grade_version_id
                WHERE g.source_asset_id=? AND f.kind='grade_approved'
            UNION ALL SELECT 1 FROM grade_versions g JOIN clip_instances c ON c.id=g.clip_instance_id
                WHERE g.source_asset_id=? AND (c.project_id<>? OR c.source_asset_id<>?)
            LIMIT 1
            """, [assetID, assetID, assetID, assetID, project, assetID]).isEmpty else {
            throw PersistenceError.conflict("Approved or shared historical grade evidence uses this source")
        }
        // A different coordinator may record an interruption while the original worker still uses the source.
        // A successful retry changes the latest job state without establishing the older attempt has exited.
        guard try db.query("""
            SELECT 1 FROM job_attempts a JOIN jobs j ON j.id=a.job_id
            WHERE (j.project_id=? OR j.project_id IS NULL) AND a.state='interrupted' LIMIT 1
            """, [project]).isEmpty else {
            throw PersistenceError.conflict("An interrupted job may still hold the managed source")
        }
        guard try db.query("""
            SELECT 1 FROM jobs j LEFT JOIN projects p ON p.id=j.project_id
            WHERE j.state NOT IN ('succeeded','failed','cancelled','interrupted','stale')
               OR (j.state<>'succeeded' AND p.deleted_at IS NULL)
            UNION ALL SELECT 1 FROM workflow_macros WHERE state<>'succeeded'
            LIMIT 1
            """).isEmpty else {
            throw PersistenceError.conflict("An active, retryable, or opaque workflow may still use the managed copy")
        }
        guard try db.query("""
            SELECT 1 FROM blob_edges WHERE parent_sha256=? OR
                (child_sha256=? AND (role<>'managed_original' OR parent_sha256<>?)) LIMIT 1
            """, [digest, digest, .text(asset.probeDigest)]).isEmpty else {
            throw PersistenceError.conflict("Another retained artifact depends on the managed copy")
        }
        try requireNoAdditionalForeignKeys(to: "blob_records", identity: digest,
                                         excluding: ["blob_edges", "managed_copy_retirements"])
        try requireNoAdditionalForeignKeys(to: "source_assets", identity: assetID,
                                         excluding: ["source_locations", "clip_instances", "reference_asset_members",
                                                     "shots", "grade_versions", "approved_examples",
                                                     "managed_copy_retirements"])
        // Untyped artifact inputs can have dependencies outside the SQLite graph. Only schemas with known
        // relationships or plain data are in scope for this initial still-source maintenance operation.
        guard try db.query("""
            SELECT 1 FROM blob_records WHERE role NOT IN (
                'source','theme_version','command_result','import_manifest','clip_mapping',
                'shot_segmentation','recipe','grade_provenance','frame_index','job_input',
                'job_event','job_error','feedback_payload'
            ) LIMIT 1
            """).isEmpty,
              try db.query("SELECT 1 FROM independently_retained_blobs LIMIT 1").isEmpty else {
            throw PersistenceError.conflict("The library contains an opaque artifact whose source dependencies cannot be proven")
        }
    }

    private func requireNoAdditionalForeignKeys(to destination: String, identity: SQLValue, excluding: Set<String>) throws {
        let relations = try db.query("""
            SELECT t.name AS table_name, f."from" AS column_name
            FROM sqlite_schema t, pragma_foreign_key_list(t.name) f
            WHERE t.type='table' AND f."table"=?
            """, [.text(destination)])
        for relation in relations {
            let table = try relation.text("table_name")
            if excluding.contains(table) { continue }
            let column = try relation.text("column_name")
            let encodedTable = table.replacingOccurrences(of: "\"", with: "\"\"")
            let encodedColumn = column.replacingOccurrences(of: "\"", with: "\"\"")
            guard try db.query("SELECT 1 FROM \"\(encodedTable)\" WHERE \"\(encodedColumn)\"=? LIMIT 1", [identity]).isEmpty else {
                throw PersistenceError.conflict("A retained \(table) record uses the managed source")
            }
        }
    }

    private func verifiedExternalReplacement(_ asset: AssetRecord, locationID: UUID? = nil) throws -> UUID {
        let rows = try db.query("""
            SELECT * FROM source_locations WHERE source_asset_id=? AND locator_kind='external_bookmark'
                AND verified_sha256=? ORDER BY last_verified_at DESC,id DESC
            """, [.uuid(asset.id), .text(asset.sha256)])
        for row in rows {
            let id = try row.id("id")
            guard locationID == nil || locationID == id,
                  let url = try? sourceLocationURL(row: row) else { continue }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                guard try !store.containsLibraryFile(url) else { continue }
                let fingerprint = try fingerprintFile(url)
                if fingerprint.digest == asset.sha256, fingerprint.length == asset.byteLength { return id }
            } catch is PersistenceError {
                continue
            }
        }
        throw PersistenceError.conflict("Relink the source to a verified, byte-identical external file first")
    }

    private static func retirementFailureReason(_ error: PersistenceError) -> String {
        if case let .conflict(reason) = error { return reason }
        return error.localizedDescription
    }

    private static func retirementIdentity(_ row: SQLRow) throws -> ContentStore.ObjectIdentity {
        try .init(device: row.int("device"), inode: row.int("inode"), birthSeconds: row.int("birth_seconds"),
                  birthNanoseconds: row.int("birth_nanoseconds"))
    }

    private struct ReplacementChanged: Error {
        let cause: PersistenceError
    }

    private func finishManagedCopyRetirement(_ row: SQLRow) throws {
        guard try row.text("state") == "pending" else { return }
        let command = try row.id("command_id")
        let digest = try row.text("sha256")
        let length = try row.int("byte_length")
        let expected = try Self.retirementIdentity(row)
        let original: AssetRecord
        do {
            let object = try store.objectIdentity(digest, length: length)
            guard object == expected else {
                throw PersistenceError.conflict("The managed copy was replaced after confirmation")
            }
            original = try asset(id: row.id("source_asset_id"))
            let projectID = try row.id("project_id")
            try requireRemovedProject(projectID)
            try checkManagedCopyDependencies(projectID: projectID, asset: original)
        } catch let error as PersistenceError {
            switch error {
            case .missing(let detail) where detail == "Artifact \(digest)":
                // The only path after a successful unlink and an interrupted acknowledgement.
                try store.syncBucket(digest)
                try db.execute("UPDATE managed_copy_retirements SET state='retired' WHERE command_id=?", [.uuid(command)])
            case .conflict, .invalid, .corrupt, .missing:
                try db.execute("UPDATE managed_copy_retirements SET state='cancelled',failure=? WHERE command_id=?",
                               [.text(Self.retirementFailureReason(error)), .uuid(command)])
            default:
                throw error
            }
            return
        }
        do {
            try store.unlinkObject(digest, length: length, expected: expected) {
                do {
                    _ = try verifiedExternalReplacement(original, locationID: row.id("external_location_id"))
                } catch let error as PersistenceError {
                    throw ReplacementChanged(cause: error)
                }
            }
        } catch let unavailable as ReplacementChanged {
            try db.execute("UPDATE managed_copy_retirements SET state='cancelled',failure=? WHERE command_id=?",
                           [.text(Self.retirementFailureReason(unavailable.cause)), .uuid(command)])
            return
        }
        try faultInjector?(.afterManagedCopyUnlink)
        try db.execute("UPDATE managed_copy_retirements SET state='retired' WHERE command_id=?", [.uuid(command)])
    }
}
