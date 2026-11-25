import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeFCPXML

private struct FrozenFCPXMLReturn: Codable {
    let originalXMLSHA256: String
    let schemaSHA256: String
    let exportVersion: Int
    let bindings: [FCPXMLReplacementBinding]
    let dependencyDigests: [String]
}

extension ProjectCoordinator {
    func initializeFCPXMLReturnRecovery() throws {
        try db.script("""
            CREATE TABLE IF NOT EXISTS fcpxml_return_publications(
                job_id TEXT PRIMARY KEY REFERENCES jobs(id),
                attempt_id TEXT NOT NULL UNIQUE REFERENCES job_attempts(id),
                parent_bookmark BLOB NOT NULL,
                output_name TEXT NOT NULL,
                stage_name TEXT NOT NULL,
                stage_device INTEGER NOT NULL,
                stage_inode TEXT NOT NULL,
                manifest_sha256 TEXT REFERENCES blob_records(sha256)
            ) STRICT;
            """)
        let publications = try db.query("""
            SELECT p.*,j.project_id,j.state FROM fcpxml_return_publications p JOIN jobs j ON j.id=p.job_id
            WHERE j.state IN ('running','cancel_requested','interrupted') AND j.latest_attempt_id=p.attempt_id
            """)
        for publication in publications {
            // A disconnected volume cannot prevent opening the library.
            try? recoverFCPXMLReturn(publication)
        }
    }

    public func beginFCPXMLReturnExport(projectID: UUID, expectedRevision: Int64, plan: FCPXMLReturnPlan,
                                        stage: FCPXMLReturnBundleStage, dependencies: [String] = []) throws -> JobTicket {
        guard let imported = try importedFCPXMLTimeline(projectID: projectID) else {
            throw PersistenceError.invalid("Import a verified Final Cut timeline before returning a graded copy.")
        }
        let parent = stage.destination.deletingLastPathComponent()
        let (device, inode) = try Self.editorDirectoryIdentity(stage.directory)
        let bookmark = try (try? parent.bookmarkData(options: .withSecurityScope))
            ?? parent.bookmarkData(options: .minimalBookmark)
        let clipIDs = imported.items.compactMap(\.clipInstanceID)
        guard clipIDs == plan.bindings.map(\.clipInstanceID), plan.originalXMLSHA256 == imported.originalXMLSHA256 else {
            throw PersistenceError.conflict("The replacement plan differs from the imported Final Cut timeline.")
        }
        var roots = Set(dependencies)
        roots.insert(imported.originalXMLSHA256)
        for binding in plan.bindings {
            roots.insert(binding.recipeSHA256)
            let grade = try readRecipe(digest: binding.recipeSHA256)
            if !grade.appearanceLocks.isEmpty {
                let plan = try freezeLocalGrade(gradeID: binding.gradeID, sourceRange: binding.handles.exportRange)
                roots.formUnion(plan.dependencyDigests)
            }
        }
        let frozen = FrozenFCPXMLReturn(originalXMLSHA256: imported.originalXMLSHA256,
            schemaSHA256: imported.validatedDTDSHA256, exportVersion: plan.exportVersion,
            bindings: plan.bindings, dependencyDigests: roots.sorted())
        let bytes = try CanonicalJSON.encode(frozen)
        return try createJob(projectID: projectID, expectedRevision: expectedRevision, method: "export", input: bytes, start: true) { [self] ticket in
            let mappingsByClip = Dictionary(uniqueKeysWithValues: imported.items.compactMap { item in
                item.clipInstanceID.flatMap { clip in item.mappingVersionID.map { (clip, $0) } }
            })
            for binding in plan.bindings {
                let clip = try requireClip(binding.clipInstanceID, projectID: projectID)
                let grade = try grade(id: binding.gradeID)
                let media = try asset(id: grade.sourceAssetID)
                guard clip.workingGradeID == grade.id, grade.clipID == clip.id, grade.mappingID == clip.mappingID,
                      clip.mappingID == mappingsByClip[clip.id], grade.recipeDigest == binding.recipeSHA256,
                      clip.sourceAssetID == media.id, media.sha256 == binding.sourceSHA256,
                      try clipSourceRange(clipID: clip.id) == binding.handles.editedRange else {
                    throw PersistenceError.conflict("A Final Cut replacement grade, source or clip mapping changed.")
                }
            }
            for digest in frozen.dependencyDigests {
                try edge(ContentDigest.sha256(bytes), digest, role: "fcpxml_export_dependency")
            }
            try db.execute("""
                INSERT INTO fcpxml_return_publications(job_id,attempt_id,parent_bookmark,output_name,stage_name,stage_device,stage_inode)
                VALUES(?,?,?,?,?,?,?)
                """, [.uuid(ticket.jobID), .uuid(ticket.attemptID), .blob(bookmark), .text(stage.destination.lastPathComponent),
                      .text(stage.directory.lastPathComponent), .int(device), .text(inode)])
        }
    }

    public func completeFCPXMLReturnExport(_ ticket: JobTicket, bundle: FCPXMLPreparedReturnBundle) throws {
        try locked {
            try Task.checkCancellation()
            guard ticket.method == "export", try jobState(ticket) == .running else {
                throw PersistenceError.conflict("The Final Cut export attempt is no longer running.")
            }
            let row = try required("SELECT * FROM fcpxml_return_publications WHERE job_id=? AND attempt_id=?",
                                   [.uuid(ticket.jobID), .uuid(ticket.attemptID)], label: "Final Cut publication lease")
            let frozen = try CanonicalJSON.decode(FrozenFCPXMLReturn.self, from: jobInput(ticket))
            let manifest = try CanonicalJSON.decode(FCPXMLReturnManifest.self, from: bundle.manifest)
            try validateFCPXMLReceipt(manifest, against: frozen)
            let parent = try editorReturnParent(row)
            let destination = parent.appendingPathComponent(try row.text("output_name"), isDirectory: true)
            let staged = parent.appendingPathComponent(try row.text("stage_name"), isDirectory: true)
            guard destination.path == bundle.destination.path, staged.path == bundle.stagedDirectory.path,
                  try editorReturnMatches(staged, row: row) else {
                throw PersistenceError.conflict("The Final Cut output differs from its reserved location.")
            }
            // Retain the receipt before the rename so a crash between publication and
            // job completion can be reconciled against the exact files and inode.
            let receipt = try db.transaction {
                let digest = try register(bundle.manifest, mediaType: "application/json", role: "fcpxml_export_receipt", at: Self.timestamp())
                try db.execute("UPDATE fcpxml_return_publications SET manifest_sha256=? WHERE job_id=? AND attempt_id=?",
                               [.text(digest), .uuid(ticket.jobID), .uuid(ticket.attemptID)])
                return digest
            }
            try bundle.publish()
            try faultInjector?(.afterEditorPublication)
            try db.transaction {
                try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .succeeded,
                              now: Self.timestamp(), output: receipt)
            }
        }
    }

    public func finishFailedFCPXMLReturnExport(_ ticket: JobTicket, reason: String) throws -> JobState {
        try locked {
            let state = try jobState(ticket)
            guard state == .running || state == .cancelRequested else { return state }
            let row = try required("""
                SELECT p.*,j.state FROM fcpxml_return_publications p JOIN jobs j ON j.id=p.job_id
                WHERE p.job_id=? AND p.attempt_id=?
                """, [.uuid(ticket.jobID), .uuid(ticket.attemptID)], label: "Final Cut publication lease")
            if state == .running, row["manifest_sha256"].string != nil {
                let parent = try editorReturnParent(row)
                let published = parent.appendingPathComponent(try row.text("output_name"), isDirectory: true)
                if try editorReturnMatches(published, row: row) {
                    try recoverFCPXMLReturn(row)
                    return try jobState(ticket)
                }
            }
            return try finishJob(ticket, error: reason)
        }
    }

    private func recoverFCPXMLReturn(_ row: SQLRow) throws {
        let parent = try editorReturnParent(row)
        let scoped = parent.startAccessingSecurityScopedResource()
        defer { if scoped { parent.stopAccessingSecurityScopedResource() } }
        let destination = parent.appendingPathComponent(try row.text("output_name"), isDirectory: true)
        let stage = parent.appendingPathComponent(try row.text("stage_name"), isDirectory: true)
        if try editorReturnMatches(destination, row: row), let digest = row["manifest_sha256"].string,
           try row.text("state") != JobState.cancelRequested.rawValue {
            let bytes = try artifact(digest: digest)
            let manifest = try CanonicalJSON.decode(FCPXMLReturnManifest.self, from: bytes)
            try verifyPublishedFCPXMLFiles(destination, receiptSHA256: digest, manifest: manifest)
            try db.transaction {
                try updateJob(jobID: row.id("job_id"), attemptID: row.id("attempt_id"), state: .succeeded,
                              now: Self.timestamp(), output: digest)
            }
        } else if try editorReturnMatches(stage, row: row) {
            try FileManager.default.removeItem(at: stage)
        }
    }

    private func validateFCPXMLReceipt(_ manifest: FCPXMLReturnManifest, against frozen: FrozenFCPXMLReturn) throws {
        guard manifest.profile == FCPXMLPreflight.profile, manifest.dtdSHA256 == frozen.schemaSHA256,
              manifest.originalXMLSHA256 == frozen.originalXMLSHA256, manifest.exportVersion == frozen.exportVersion,
              manifest.occurrences.map(\.binding) == frozen.bindings else {
            throw PersistenceError.conflict("The Final Cut receipt differs from the frozen export.")
        }
    }

    private func verifyPublishedFCPXMLFiles(_ directory: URL, receiptSHA256: String,
                                            manifest: FCPXMLReturnManifest) throws {
        let media = directory.appendingPathComponent("Media", isDirectory: true)
        let resources = [("Info.fcpxml", manifest.outputXMLSHA256), ("ThemeGrade-Manifest.json", receiptSHA256)]
        for (name, digest) in resources {
            guard try fingerprintFile(directory.appendingPathComponent(name)).digest == digest else {
                throw PersistenceError.conflict("A published Final Cut document differs from its receipt.")
            }
        }
        for occurrence in manifest.occurrences {
            let relative = occurrence.replacementMediaURL
            let file = media.appendingPathComponent(relative.lastPathComponent)
            guard relative.scheme == nil, relative.pathComponents == ["Media", relative.lastPathComponent],
                  try fingerprintFile(file).digest == occurrence.replacementSHA256 else {
                throw PersistenceError.conflict("A published Final Cut replacement differs from its receipt.")
            }
        }
    }

    private func editorReturnParent(_ row: SQLRow) throws -> URL {
        guard let bookmark = row["parent_bookmark"].data else { throw PersistenceError.corrupt("Missing export location") }
        var stale = false
        let resolved = try (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                 relativeTo: nil, bookmarkDataIsStale: &stale))
            ?? URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        return resolved.resolvingSymlinksInPath().standardizedFileURL
    }

    private func editorReturnMatches(_ directory: URL, row: SQLRow) throws -> Bool {
        guard let (device, inode) = try? Self.editorDirectoryIdentity(directory) else { return false }
        return try device == row.int("stage_device") && inode == row.text("stage_inode")
    }

    private static func editorDirectoryIdentity(_ directory: URL) throws -> (Int64, String) {
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw PersistenceError.invalid("The editor export staging directory is unavailable.")
        }
        return (Int64(info.st_dev), String(info.st_ino))
    }
}
