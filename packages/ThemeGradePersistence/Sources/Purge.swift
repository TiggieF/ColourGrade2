import Foundation
import ThemeGradeContracts

/// What deleting for good did, or would do.
public struct PurgeResult: Equatable, Sendable {
    public var freedBytes: Int64 = 0
    /// Things that are gone.
    public var deleted: Set<RemovedItem.ID> = []
    /// Things that left Recently Deleted while something else still needs a part of them, such as a theme taught from a photo.
    public var partlyKept: Set<RemovedItem.ID> = []
}

public enum PurgeSelection: Equatable, Sendable {
    case everything
    case removed(before: Date)
    case items([RemovedItem.ID])
    /// The records of finished exports. The exported files stay.
    case exportRecords

    /// Emptying also tidies up what is no longer reachable. Deleting one thing doesn't.
    fileprivate var tidies: Bool {
        switch self {
        case .everything, .removed: true
        case .items, .exportRecords: false
        }
    }
}

extension ProjectCoordinator {
    /// Deletes removed things for good, with every stored file that nothing uses any more.
    ///
    /// Only the links listed in `LibraryPurge.owned` pass deletion on. Any other link protects what it points to, so a
    /// link that this code doesn't know about keeps something too long instead of losing it. `keeping` holds files that
    /// are used outside the database, such as by an unsaved draft. Leftovers that nothing uses go once they are older than
    /// `rest`, so that something just being made is left alone.
    @discardableResult
    public func purge(_ selection: PurgeSelection, keeping: Set<String> = [], rest: TimeInterval = 86_400) throws -> PurgeResult {
        try locked {
            let result = try runPurge(selection, keeping: keeping, rest: rest, commit: true)
            try faultInjector?(.afterPurgeCommit)
            try finishSweeps()
            try compact()
            return result
        }
    }

    /// What `purge` would free, without changing anything.
    public func purgeEstimate(_ selection: PurgeSelection, keeping: Set<String> = [], rest: TimeInterval = 86_400) throws -> PurgeResult {
        try locked { try runPurge(selection, keeping: keeping, rest: rest, commit: false) }
    }

    /// An export whose file was still being put in place when the app stopped isn't finished, so it stays.
    fileprivate static let finishedExport = """
        j.method='export' AND j.state IN ('succeeded','failed','cancelled','interrupted','stale')
        AND NOT EXISTS (SELECT 1 FROM job_attempts a JOIN native_export_stages s ON s.attempt_id=a.id WHERE a.job_id=j.id)
        AND (j.state='succeeded' OR NOT EXISTS (SELECT 1 FROM fcpxml_return_publications f WHERE f.job_id=j.id))
        """

    public func exportRecordCount() throws -> Int {
        try locked { try Int(db.query("SELECT COUNT(*) AS n FROM jobs j WHERE \(Self.finishedExport)").first?["n"].integer ?? 0) }
    }

    /// The size of the library's records and stored files.
    public func librarySpace() throws -> Int64 {
        try locked {
            let files = try db.query("SELECT COALESCE(SUM(byte_length),0) AS n FROM available_blob_records").first?["n"].integer ?? 0
            let pages = try db.query("PRAGMA page_count").first?["page_count"].integer ?? 0
            let size = try db.query("PRAGMA page_size").first?["page_size"].integer ?? 0
            return files + pages * size
        }
    }

    private struct Estimated: Error {}

    /// What a project takes up: the space that deleting it for good would free. Parts that another project, a style or a
    /// theme also uses don't count.
    public func space(ofProject id: UUID, keeping: Set<String> = []) throws -> Int64 {
        try locked {
            let nothing = try runPurge(.items([]), keeping: keeping, rest: 86_400, commit: false)
            return try runPurge(.items([]), without: id, keeping: keeping, rest: 86_400, commit: false).freedBytes - nothing.freedBytes
        }
    }

    private func runPurge(_ selection: PurgeSelection, without project: UUID? = nil, keeping: Set<String>, rest: TimeInterval,
                          commit: Bool) throws -> PurgeResult {
        try recoverManagedCopyRetirements()
        guard try db.query("SELECT 1 FROM jobs WHERE state IN ('queued','running','cancel_requested') LIMIT 1").isEmpty else {
            throw PersistenceError.conflict("Something is still being analysed or exported. Try again when it has finished.")
        }
        // Rows are deleted as one set and checked afterwards, so the order doesn't matter. The setting has no effect inside a transaction.
        try db.script("PRAGMA foreign_keys=OFF")
        defer { try? db.script("PRAGMA foreign_keys=ON; DROP TABLE IF EXISTS temp.doomed; DROP TABLE IF EXISTS temp.condemned") }
        var result = PurgeResult(), finished = false
        let plan = LibraryPurge(self, unusedSince: Self.timestamp(Date().addingTimeInterval(-rest)))
        defer { if !finished { plan.discardWritten() } }
        do {
            try db.transaction {
                try db.execute("INSERT INTO purge_permit(id) VALUES(1)")
                result = try plan.run(selection, without: project, keeping: keeping)
                try db.execute("DELETE FROM purge_permit")
                guard try db.query("PRAGMA foreign_key_check").isEmpty else {
                    throw PersistenceError.corrupt("Something still in use would have been deleted, so nothing was")
                }
                if !commit { throw Estimated() }
                try faultInjector?(.beforePurgeCommit)
            }
            finished = true
        } catch is Estimated {}
        return result
    }

    /// Removes the files that a purge let go of. A crash leaves them listed, and the next opening finishes the work.
    func finishSweeps() throws {
        let waiting = try db.query("SELECT sha256 FROM blob_sweeps ORDER BY sha256").map { try $0.text("sha256") }
        guard !waiting.isEmpty else { return }
        for digest in waiting {
            if try db.query("SELECT 1 FROM blob_records WHERE sha256=?", [.text(digest)]).isEmpty {
                try store.discardObject(digest)
                try faultInjector?(.afterSweptFile)
            }
        }
        try db.execute("DELETE FROM blob_sweeps")
    }

    /// Takes a file out of the records, and lists it to be removed from the disk.
    func forget(_ digest: String, length: Int64) throws {
        for sql in ["DELETE FROM managed_copy_retirements WHERE sha256=?", "DELETE FROM independently_retained_blobs WHERE sha256=?",
                    "DELETE FROM blob_edges WHERE parent_sha256=?", "DELETE FROM blob_edges WHERE child_sha256=?",
                    "DELETE FROM blob_records WHERE sha256=?"] {
            try db.execute(sql, [.text(digest)])
        }
        try db.execute("INSERT OR REPLACE INTO blob_sweeps(sha256,byte_length) VALUES(?,?)", [.text(digest), .int(length)])
    }

    /// Gives the space of deleted rows back to the disk.
    private func compact() throws {
        let free = try db.query("PRAGMA freelist_count").first?["freelist_count"].integer ?? 0
        let page = try db.query("PRAGMA page_size").first?["page_size"].integer ?? 0
        guard free * page > 256 * 1024 else { return }
        // Another open copy of the library, or a nearly full disk, only means the file shrinks another time.
        try? db.script("VACUUM; PRAGMA wal_checkpoint(TRUNCATE)")
    }

    /// Whether a saved command or task is about these photos and no other.
    func concernsOnly(_ clips: Set<UUID>, others: Set<UUID>, digest: String) throws -> Bool {
        let ids = LibraryText.ids(in: try artifact(digest: digest))
        return !ids.isDisjoint(with: clips) && ids.isDisjoint(with: others)
    }

    /// The version to undo to once some are gone. A version with protected colours stays tied to the one it was made from.
    func joinedParent(of id: UUID, gone: (UUID) throws -> Bool) throws -> UUID? {
        let version = try grade(id: id), locks = try readRecipe(digest: version.recipeDigest).appearanceLocks
        guard locks.isEmpty, version.provenance != "appearance_unlock" else { return version.parentID }
        var next = version.parentID
        while let candidate = next {
            let parent = try grade(id: candidate)
            if try !gone(candidate) && readRecipe(digest: parent.recipeDigest).appearanceLocks.isEmpty { return candidate }
            next = parent.parentID
        }
        return nil
    }

    /// Removes leftovers that were never recorded, such as a file written just before the app was stopped.
    @discardableResult
    public func removeStrayFiles(olderThan age: TimeInterval = 86_400) throws -> Int64 {
        try locked {
            let known = Set(try db.query("SELECT sha256 FROM blob_records").map { try $0.text("sha256") })
            let date = Date().addingTimeInterval(-age)
            // A backup that a crash stopped halfway.
            for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])
            where url.lastPathComponent.hasPrefix(LibraryBackup.firstCopyPrefix) {
                if let made = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate, made < date { try? FileManager.default.removeItem(at: url) }
            }
            return try store.discardStrays(known: known, before: date)
        }
    }
}

/// One purge, inside its transaction. `doomed` holds the rows to delete; `condemned` what the purge first reached.
private final class LibraryPurge {
    private let coordinator: ProjectCoordinator
    private let db: SQLiteConnection
    private let now = ProjectCoordinator.timestamp()
    private let unusedSince: String
    /// Files written for this purge. They go again if it doesn't happen.
    private var written: [String] = []

    init(_ coordinator: ProjectCoordinator, unusedSince: String) {
        self.coordinator = coordinator
        self.unusedSince = unusedSince
        db = coordinator.db
    }

    private struct Link {
        let child: String, column: String, parent: String, key: String, condition: String

        init(_ child: String, _ column: String, _ parent: String, _ key: String = "id", where condition: String = "1") {
            (self.child, self.column, self.parent, self.key, self.condition) = (child, column, parent, key, condition)
        }
    }

    /// Deleting the parent deletes the child. Everything else that points at a row protects it.
    private static let owned: [Link] = [
        // A project, and what is in it
        Link("reference_asset_members", "project_id", "projects"), Link("reference_selection_versions", "project_id", "projects"),
        Link("reference_selection_members", "selection_version_id", "reference_selection_versions"),
        Link("clip_instances", "project_id", "projects"), Link("feedback_events", "project_id", "projects"),
        Link("planner_contexts", "project_id", "projects"), Link("grade_proposals", "project_id", "projects"),
        Link("jobs", "project_id", "projects"), Link("command_results", "project_id", "projects"),
        Link("project_events", "project_id", "projects"), Link("workflow_macros", "project_id", "projects"),
        Link("managed_copy_retirements", "project_id", "projects"),
        // A photo or video
        Link("clip_mapping_versions", "clip_instance_id", "clip_instances"), Link("grade_versions", "clip_instance_id", "clip_instances"),
        Link("regions", "clip_instance_id", "clip_instances"), Link("feedback_events", "clip_instance_id", "clip_instances"),
        Link("source_assets", "id", "clip_instances", "source_asset_id"), Link("source_assets", "id", "reference_asset_members", "source_asset_id"),
        Link("shots", "source_asset_id", "source_assets"), Link("source_locations", "source_asset_id", "source_assets"),
        Link("converted_originals", "source_asset_id", "source_assets"),
        Link("managed_copy_retirements", "source_asset_id", "source_assets"), Link("mask_tracks", "source_asset_id", "source_assets"),
        Link("mask_tracks", "id", "regions", "mask_track_id"), Link("mask_revisions", "mask_track_id", "mask_tracks"),
        Link("feedback_events", "region_id", "regions"),
        // A version
        Link("feedback_events", "grade_version_id", "grade_versions"), Link("comparisons", "left_grade_version_id", "grade_versions"),
        Link("comparisons", "right_grade_version_id", "grade_versions"), Link("feedback_events", "id", "comparisons", "feedback_event_id"),
        Link("comparisons", "feedback_event_id", "feedback_events"), Link("feedback_revocations", "target_event_id", "feedback_events"),
        Link("feedback_revocations", "revocation_event_id", "feedback_events"),
        Link("planner_contexts", "base_grade_version_id", "grade_versions"), Link("proposal_candidates", "grade_version_id", "grade_versions"),
        Link("grade_proposals", "context_id", "planner_contexts"), Link("proposal_candidates", "proposal_id", "grade_proposals"),
        Link("workflow_macros", "source_grade_version_id", "grade_versions"), Link("workflow_macro_steps", "macro_id", "workflow_macros"),
        Link("approved_examples", "grade_version_id", "grade_versions",
             where: "NOT EXISTS (SELECT 1 FROM theme_example_members m WHERE m.approved_example_id=c.id)"),
        // A task
        Link("jobs", "context_id", "planner_contexts"), Link("job_attempts", "job_id", "jobs"), Link("job_events", "job_id", "jobs"),
        Link("native_export_reservations", "job_id", "jobs"), Link("native_export_stages", "attempt_id", "job_attempts"),
        Link("fcpxml_return_publications", "job_id", "jobs"),
        // A theme
        Link("theme_versions", "theme_id", "themes"), Link("theme_example_members", "theme_id", "themes"),
        Link("theme_feedback_members", "theme_id", "themes"), Link("theme_rules", "theme_id", "themes"),
        Link("theme_rule_members", "theme_id", "themes"), Link("approved_examples", "theme_id", "themes"),
        Link("preference_models", "theme_id", "themes"), Link("feedback_events", "theme_id", "themes", where: "c.scope='theme'"),
        Link("workflow_macros", "theme_id", "themes"), Link("command_results", "theme_id", "themes", where: "c.project_id IS NULL")
    ]

    private struct Reference {
        let child: String, parent: String, pairs: [(from: String, to: String)]
    }

    private struct Chosen {
        var items: [RemovedItem.ID] = []
        var rows: [(table: String, id: UUID)] = []
        var versions: Set<UUID> = []
        var clips: Set<UUID> = []
        var lessons: [UUID] = []
    }

    // MARK: The steps

    func run(_ selection: PurgeSelection, without project: UUID?, keeping: Set<String>) throws -> PurgeResult {
        try db.script("""
            CREATE TEMP TABLE IF NOT EXISTS doomed(tbl TEXT, rid INTEGER, PRIMARY KEY(tbl,rid)) WITHOUT ROWID;
            CREATE TEMP TABLE IF NOT EXISTS condemned(tbl TEXT, rid INTEGER, PRIMARY KEY(tbl,rid)) WITHOUT ROWID;
            DELETE FROM temp.doomed; DELETE FROM temp.condemned;
            """)
        var chosen = try choose(selection)
        if let project { chosen.rows.append(("projects", project)) }
        try keepTriedPreviews(chosen)
        for row in chosen.rows { try doom(row.table, "SELECT rowid FROM \(row.table) WHERE id=?", [.uuid(row.id)]) }
        try doomLessons(chosen.lessons)
        try cascade()
        if selection.tidies {
            try dropOldReferences()
            try doomUnusedAreas(keeping: keeping)
            try cascade()
        }
        try doomRecords(of: try removedClips())
        try cascade()
        try doomEmptyProposals()
        try db.script("INSERT INTO temp.condemned SELECT tbl,rid FROM temp.doomed")
        // What stays of a removed photo or project only serves as evidence, so it no longer has a current version.
        try db.script("""
            UPDATE clip_instances SET working_grade_version_id=NULL,accepted_grade_version_id=NULL,accepted_feedback_id=NULL
                WHERE rowid IN (SELECT rid FROM temp.condemned WHERE tbl='clip_instances');
            UPDATE clip_instances SET accepted_grade_version_id=NULL,accepted_feedback_id=NULL WHERE accepted_grade_version_id IN (
                SELECT g.id FROM grade_versions g JOIN temp.condemned d ON d.tbl='grade_versions' AND d.rid=g.rowid);
            UPDATE projects SET active_reference_selection_version_id=NULL
                WHERE rowid IN (SELECT rid FROM temp.condemned WHERE tbl='projects');
            """)
        try protect()
        try joinVersions()

        let loose = try looseFiles()
        let cut = try cutLinks(chosen), forgotten = try forgottenFiles()
        let records = try db.query("SELECT sha256,byte_length,media_type,role,created_at FROM blob_records")
        for table in try tables() {
            try db.execute("DELETE FROM \(table) WHERE rowid IN (SELECT rid FROM temp.doomed WHERE tbl=?)", [.text(table)])
        }
        var result = try finish(chosen)
        result.freedBytes = try dropFiles(records, loose: loose, cut: cut, forgotten: forgotten, keeping: keeping)
        return result
    }

    private func choose(_ selection: PurgeSelection) throws -> Chosen {
        var rows = try db.query("SELECT kind,item_id,removed_at,emptied_at FROM removals")
        switch selection {
        case .everything: break
        case .removed(let date):
            rows = try rows.filter { try $0["emptied_at"].string != nil || ProjectCoordinator.date($0.text("removed_at")).map { $0 < date } == true }
        case .items(let ids):
            let wanted = Set(ids)
            rows = try rows.filter { row in
                try row["emptied_at"].string != nil || wanted.contains(RemovedItem.ID(kind(row), row.id("item_id")))
            }
        case .exportRecords: rows = rows.filter { $0["emptied_at"].string != nil }
        }
        var chosen = Chosen()
        if selection == .exportRecords {
            for row in try db.query("SELECT id FROM jobs j WHERE \(ProjectCoordinator.finishedExport)") {
                try chosen.rows.append(("jobs", row.id("id")))
            }
        }
        for row in rows {
            let id = try RemovedItem.ID(kind(row), row.id("item_id"))
            chosen.items.append(id)
            switch id.kind {
            case .project: chosen.rows.append(("projects", id.item))
            case .clip:
                chosen.rows.append(("clip_instances", id.item))
                chosen.clips.insert(id.item)
            case .version:
                chosen.rows.append(("grade_versions", id.item))
                chosen.versions.insert(id.item)
            case .style: chosen.rows.append(("styles", id.item))
            case .theme: chosen.rows.append(("themes", id.item))
            case .lesson: chosen.lessons.append(id.item)
            }
        }
        // Projects that a shared theme brought along as evidence are hidden from the start. They go once nothing needs them.
        for row in try db.query("SELECT id FROM projects WHERE deleted_at IS NOT NULL AND id NOT IN (SELECT item_id FROM removals WHERE kind='project')") {
            try chosen.rows.append(("projects", row.id("id")))
        }
        return chosen
    }

    private func kind(_ row: SQLRow) throws -> RemovedItem.Kind {
        guard let kind = try RemovedItem.Kind(rawValue: row.text("kind")) else { throw PersistenceError.corrupt("Invalid removal record") }
        return kind
    }

    private func doom(_ table: String, _ rows: String, _ values: [SQLValue] = []) throws {
        try db.execute("INSERT OR IGNORE INTO temp.doomed SELECT '\(table)',rowid FROM \(table) WHERE rowid IN (\(rows))", values)
    }

    private func spare(_ table: String, _ rows: String, _ values: [SQLValue] = []) throws -> Bool {
        try db.execute("DELETE FROM temp.doomed WHERE tbl='\(table)' AND rid IN (\(rows))", values) > 0
    }

    private static func doomed(_ table: String, _ row: String) -> String {
        "EXISTS (SELECT 1 FROM temp.doomed x WHERE x.tbl='\(table)' AND x.rid=\(row).rowid)"
    }

    private func count() throws -> Int64 {
        try db.query("SELECT COUNT(*) AS n FROM temp.doomed").first?["n"].integer ?? 0
    }

    private func cascade() throws {
        var before = Int64(-1)
        while try count() != before {
            before = try count()
            for link in Self.owned {
                try db.execute("""
                    INSERT OR IGNORE INTO temp.doomed SELECT '\(link.child)',c.rowid FROM temp.doomed d
                    JOIN \(link.parent) p ON p.rowid=d.rid JOIN \(link.child) c ON c.\(link.column)=p.\(link.key)
                    WHERE d.tbl='\(link.parent)' AND \(link.condition)
                    """)
            }
        }
    }

    /// Previews that were tried from a version stay listed under “Tried” after that version is gone.
    private func keepTriedPreviews(_ chosen: Chosen) throws {
        for id in chosen.versions {
            for context in try db.query("SELECT id FROM planner_contexts WHERE base_grade_version_id=?", [.uuid(id)]) {
                let candidates = try db.query("""
                    SELECT c.grade_version_id FROM proposal_candidates c JOIN grade_proposals p ON p.id=c.proposal_id WHERE p.context_id=?
                    """, [.uuid(context.id("id"))]).map { try $0.id("grade_version_id") }
                guard candidates.contains(where: { !chosen.versions.contains($0) }) else { continue }
                var base = try parent(of: id)
                while let next = base, chosen.versions.contains(next) { base = try parent(of: next) }
                guard let base else { continue }
                try db.execute("UPDATE planner_contexts SET base_grade_version_id=? WHERE id=?", [.uuid(base), .uuid(context.id("id"))])
            }
        }
    }

    private func doomEmptyProposals() throws {
        try doom("grade_proposals", """
            SELECT p.rowid FROM grade_proposals p JOIN proposal_candidates c ON c.proposal_id=p.id GROUP BY p.rowid
            HAVING MIN(\(Self.doomed("proposal_candidates", "c")))=1
            """)
        try doom("planner_contexts", """
            SELECT k.rowid FROM planner_contexts k JOIN grade_proposals p ON p.context_id=k.id GROUP BY k.rowid
            HAVING MIN(\(Self.doomed("grade_proposals", "p")))=1
            """)
        try cascade()
    }

    /// An example or rule goes from every version of its theme, unless the current version has it again.
    /// The photo it was taught from stays approved.
    private func doomLessons(_ lessons: [UUID]) throws {
        for id in lessons {
            let key = [SQLValue.uuid(id)]
            guard try db.query("""
                SELECT 1 FROM theme_feedback_members m JOIN themes t ON t.current_version_id=m.theme_version_id WHERE m.feedback_event_id=?
                """, key).isEmpty else { continue }
            let events = "SELECT ?1 UNION SELECT revocation_event_id FROM feedback_revocations WHERE target_event_id=?1"
            try doom("feedback_events", "SELECT rowid FROM feedback_events WHERE id IN (\(events))", key)
            try doom("theme_feedback_members", "SELECT rowid FROM theme_feedback_members WHERE feedback_event_id IN (\(events))", key)
            try doom("approved_examples", "SELECT rowid FROM approved_examples WHERE approval_event_id=?", key)
            try doom("theme_example_members", """
                SELECT m.rowid FROM theme_example_members m JOIN approved_examples e ON e.id=m.approved_example_id WHERE e.approval_event_id=?
                """, key)
            try doom("theme_rules", "SELECT rowid FROM theme_rules WHERE confirmation_event_id=?", key)
            try doom("theme_rule_members", """
                SELECT m.rowid FROM theme_rule_members m JOIN theme_rules r ON r.id=m.rule_id WHERE r.confirmation_event_id=?
                """, key)
            // The record of teaching it also holds the pictures.
            try doom("workflow_macros", """
                SELECT w.rowid FROM workflow_macros w JOIN approved_examples e ON e.grade_version_id=w.source_grade_version_id AND e.theme_id=w.theme_id
                WHERE w.state='succeeded' AND e.approval_event_id=?
                """, key)
        }
    }

    /// Earlier choices of references can't be reached any more. The current one is written again without them, because
    /// each choice names the one before it.
    private func dropOldReferences() throws {
        for row in try db.query("""
            SELECT p.id AS project,v.id,v.manifest_sha256,v.created_at FROM projects p
            JOIN reference_selection_versions v ON v.project_id=p.id AND v.id=p.active_reference_selection_version_id
            WHERE v.parent_id IS NOT NULL AND v.created_at<? AND NOT \(Self.doomed("projects", "p"))
            """, [.text(unusedSince)]) {
            let project = try row.id("project"), old = try row.id("id"), manifest = try row.text("manifest_sha256")
            let id = ProjectCoordinator.newID(), created = try row.text("created_at")
            guard var facts = try coordinator.jsonArtifact(manifest).objectValue else { throw PersistenceError.corrupt("Invalid reference selection manifest") }
            facts["id"] = .uuid(id)
            facts["parent_id"] = .null
            let digest = try coordinator.registerJSON(facts, role: "reference_selection", at: created)
            written.append(digest)
            for edge in try db.query("SELECT child_sha256,role FROM blob_edges WHERE parent_sha256=?", [.text(manifest)]) {
                try coordinator.edge(digest, edge.text("child_sha256"), role: edge.text("role"))
            }
            try db.execute("INSERT INTO reference_selection_versions(id,project_id,parent_id,manifest_sha256,created_at) VALUES(?,?,NULL,?,?)",
                           [.uuid(id), .uuid(project), .text(digest), .text(created)])
            try db.execute("""
                INSERT INTO reference_selection_members(selection_version_id,project_id,reference_id,source_asset_id)
                SELECT ?,project_id,reference_id,source_asset_id FROM reference_selection_members WHERE selection_version_id=?
                """, [.uuid(id), .uuid(old)])
            try db.execute("UPDATE projects SET active_reference_selection_version_id=? WHERE id=?", [.uuid(id), .uuid(project)])
            try doom("reference_selection_versions", "SELECT rowid FROM reference_selection_versions WHERE project_id=? AND id<>?",
                     [.uuid(project), .uuid(id)])
        }
        try cascade()
        try doom("reference_asset_members", """
            SELECT a.rowid FROM reference_asset_members a WHERE a.imported_at<? AND NOT EXISTS (
                SELECT 1 FROM reference_selection_members m WHERE m.project_id=a.project_id AND m.source_asset_id=a.source_asset_id
                AND NOT \(Self.doomed("reference_selection_members", "m")))
            """, [.text(unusedSince)])
    }

    func discardWritten() {
        for digest in written {
            guard (try? db.query("SELECT 1 FROM blob_records WHERE sha256=?", [.text(digest)]).isEmpty) == true else { continue }
            try? coordinator.store.discardObject(digest)
        }
    }

    /// Areas of a photo that none of its versions has, such as the earlier places of a line that was dragged.
    /// The areas of a video are a list of their own, so they stay.
    private func doomUnusedAreas(keeping: Set<String>) throws {
        var gone: Set<UUID> = []
        for clip in try db.query("""
            SELECT DISTINCT g.clip_instance_id AS id FROM regions g JOIN clip_instances c ON c.id=g.clip_instance_id
            JOIN source_assets a ON a.id=c.source_asset_id WHERE a.media_kind='still' AND NOT \(Self.doomed("regions", "g"))
            """) {
            let key = [SQLValue.uuid(try clip.id("id"))]
            var used = keeping
            for version in try db.query("""
                SELECT DISTINCT g.recipe_sha256 FROM grade_versions g WHERE g.clip_instance_id=? AND NOT \(Self.doomed("grade_versions", "g"))
                """, key) {
                let recipe = try coordinator.readRecipe(digest: version.text("recipe_sha256"))
                used.formUnion(recipe.localLayers.map(\.maskRevisionDigest) + recipe.appearanceLocks.map(\.maskRevisionDigest))
            }
            var areas: [UUID: (digests: Set<String>, latest: String)] = [:]
            for row in try db.query("""
                SELECT g.id,r.manifest_sha256,r.created_at FROM regions g JOIN mask_revisions r ON r.mask_track_id=g.mask_track_id
                WHERE g.clip_instance_id=?
                """, key) {
                let id = try row.id("id"), created = try row.text("created_at"), known = areas[id]
                areas[id] = try ((known?.digests ?? []).union([row.text("manifest_sha256")]), max(known?.latest ?? "", created))
            }
            for (id, area) in areas where area.latest < unusedSince && area.digests.isDisjoint(with: used) {
                try doom("regions", "SELECT rowid FROM regions WHERE id=?", [.uuid(id)])
                gone.insert(id)
            }
        }
        guard !gone.isEmpty else { return }
        // A saved area and the record of choosing it belong together.
        for event in try db.query("SELECT id,payload_sha256 FROM project_events WHERE event_type='MaskRevisionReviewed'") {
            if let region = try coordinator.jsonArtifact(event.text("payload_sha256")).objectValue?["region_id"]?.uuidValue, gone.contains(region) {
                try doom("project_events", "SELECT rowid FROM project_events WHERE id=?", [.uuid(event.id("id"))])
            }
        }
    }

    private func removedClips() throws -> Set<UUID> {
        Set(try db.query("""
            SELECT c.id FROM clip_instances c JOIN projects p ON p.id=c.project_id
            WHERE \(Self.doomed("clip_instances", "c")) AND NOT \(Self.doomed("projects", "p"))
            """).map { try $0.id("id") })
    }

    /// The project's records that only concern the removed photos: their commands, and tasks such as exports.
    private func doomRecords(of clips: Set<UUID>) throws {
        guard !clips.isEmpty else { return }
        let projects = try Set(clips.map { try coordinator.retainedClipBinding($0).projectID })
        for project in projects {
            let key = [SQLValue.uuid(project)]
            let others = Set(try db.query("SELECT id FROM clip_instances WHERE project_id=?", key).map { try $0.id("id") }).subtracting(clips)
            for (table, column) in [("project_events", "payload_sha256"), ("command_results", "result_sha256")] {
                for row in try db.query("SELECT rowid AS rid,\(column) AS digest FROM \(table) WHERE project_id=?", key) {
                    if try coordinator.concernsOnly(clips, others: others, digest: row.text("digest")) {
                        try db.execute("INSERT OR IGNORE INTO temp.doomed VALUES(?,?)", [.text(table), .int(row.int("rid"))])
                    }
                }
            }
            for row in try db.query("SELECT rowid AS rid,input_sha256 FROM jobs WHERE project_id=?", key) {
                let input = try row.text("input_sha256")
                let payload = try coordinator.jsonArtifact(input).objectValue?["payload_sha256"]?.stringValue
                if try coordinator.concernsOnly(clips, others: others, digest: payload ?? input) {
                    try db.execute("INSERT OR IGNORE INTO temp.doomed VALUES('jobs',?)", [.int(row.int("rid"))])
                }
            }
        }
    }

    // MARK: What has to stay

    private func protect() throws {
        let references = try references()
        var read: Set<UUID> = [], changed = true
        while changed {
            changed = false
            for link in references {
                let join = link.pairs.map { "c.\"\($0.from)\"=p.\"\($0.to)\"" }.joined(separator: " AND ")
                changed = try spare(link.parent, """
                    SELECT p.rowid FROM temp.doomed x JOIN \(link.parent) p ON p.rowid=x.rid JOIN \(link.child) c ON \(join)
                    WHERE x.tbl='\(link.parent)' AND NOT \(Self.doomed(link.child, "c"))
                    """) || changed
            }
            // A judgement that stays needs both sides of its comparison.
            changed = try spare("comparisons", """
                SELECT c.rowid FROM comparisons c JOIN feedback_events f ON f.id=c.feedback_event_id WHERE NOT \(Self.doomed("feedback_events", "f"))
                """) || changed
            for row in try db.query("""
                SELECT g.id FROM grade_versions g WHERE NOT \(Self.doomed("grade_versions", "g")) AND g.clip_instance_id IN (
                    SELECT q.clip_instance_id FROM grade_versions q JOIN temp.condemned k ON k.tbl='grade_versions' AND k.rid=q.rowid)
                """) {
                let id = try row.id("id")
                if read.insert(id).inserted { changed = try spareNeeds(of: id) || changed }
            }
        }
    }

    /// A version needs the areas in its recipe. With protected colours it also needs the versions they are measured against.
    private func spareNeeds(of id: UUID) throws -> Bool {
        let grade = try coordinator.grade(id: id)
        let recipe = try coordinator.readRecipe(digest: grade.recipeDigest)
        var changed = false
        for digest in Set(recipe.localLayers.map(\.maskRevisionDigest) + recipe.appearanceLocks.map(\.maskRevisionDigest)) {
            let tracks = """
                SELECT r.mask_track_id FROM mask_revisions r JOIN regions g ON g.mask_track_id=r.mask_track_id
                WHERE r.manifest_sha256=?1 AND g.clip_instance_id=?2
                """
            let key = [SQLValue.text(digest), .uuid(grade.clipID)]
            changed = try spare("regions", "SELECT rowid FROM regions WHERE clip_instance_id=?2 AND mask_track_id IN (\(tracks))", key) || changed
            changed = try spare("mask_revisions", "SELECT rowid FROM mask_revisions WHERE mask_track_id IN (\(tracks))", key) || changed
            for row in try db.query("SELECT * FROM mask_revisions WHERE mask_track_id IN (\(tracks))", key) {
                guard let review = try coordinator.maskBundle(row).samples.first?.provenance.reviewEventID else { continue }
                changed = try spare("project_events", "SELECT rowid FROM project_events WHERE id=?", [.uuid(review)]) || changed
            }
        }
        if grade.provenance == "appearance_unlock" {
            changed = try spare("project_events", """
                SELECT rowid FROM project_events WHERE event_type='UnlockAppearance' AND created_at=?
                """, [.text(grade.createdAt)]) || changed
        }
        if let parent = grade.parentID, grade.provenance == "appearance_unlock" || !recipe.appearanceLocks.isEmpty {
            changed = try spare("grade_versions", "SELECT rowid FROM grade_versions WHERE id=?", [.uuid(parent)]) || changed
        }
        return changed
    }

    private func tables() throws -> [String] {
        try db.query("SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name").map { try $0.text("name") }
    }

    /// Every foreign key, except the links between versions, which are joined up again instead.
    private func references() throws -> [Reference] {
        try tables().flatMap { table -> [Reference] in
            var keys: [Int64: (String, [(from: String, to: String)])] = [:]
            for row in try db.query("PRAGMA foreign_key_list(\(table))") {
                let parent = try row.text("table")
                try keys[row.int("id"), default: (parent, [])].1.append((row.text("from"), row.text("to")))
            }
            return keys.values.compactMap { parent, pairs in
                if parent == "blob_records" || (table == "grade_versions" && pairs.contains { $0.from == "parent_id" }) { return nil }
                return Reference(child: table, parent: parent, pairs: pairs)
            }
        }
    }

    private func parent(of id: UUID) throws -> UUID? {
        try db.query("SELECT parent_id FROM grade_versions WHERE id=?", [.uuid(id)]).first?["parent_id"].id
    }

    /// A version whose parent goes is joined to the nearest one that stays.
    private func joinVersions() throws {
        for row in try db.query("""
            SELECT g.id FROM grade_versions g JOIN grade_versions p ON p.id=g.parent_id
            WHERE NOT \(Self.doomed("grade_versions", "g")) AND \(Self.doomed("grade_versions", "p"))
            """) {
            let id = try row.id("id")
            let parent = try coordinator.joinedParent(of: id) {
                try !self.db.query("SELECT 1 FROM grade_versions p WHERE p.id=? AND \(Self.doomed("grade_versions", "p"))", [.uuid($0)]).isEmpty
            }
            try db.execute("UPDATE grade_versions SET parent_id=? WHERE id=?", [.uuid(parent), .uuid(id)])
        }
    }

    // MARK: Files

    private func fileColumns() throws -> [(table: String, column: String)] {
        try tables().filter { !["blob_edges", "independently_retained_blobs", "managed_copy_retirements"].contains($0) }.flatMap { table in
            try db.query("PRAGMA foreign_key_list(\(table))").filter { $0["table"].string == "blob_records" }.map { (table, try $0.text("from")) }
        }
    }

    /// Files that the deleted rows used. They may go at once; other unused files wait a day, in case they are just being added.
    private func looseFiles() throws -> Set<String> {
        var found: Set<String> = []
        for (table, column) in try fileColumns() {
            for row in try db.query("SELECT \(column) AS digest FROM \(table) t JOIN temp.condemned d ON d.tbl='\(table)' AND d.rid=t.rowid") {
                if let digest = row["digest"].string { found.insert(digest) }
            }
        }
        return found
    }

    /// The pictures and measurements of deleted examples. Old commands still name them, but nothing reads them there.
    private func forgottenFiles() throws -> Set<String> {
        Set(try db.query("""
            SELECT e.source_preview_sha256 AS a,e.result_preview_sha256 AS b,e.descriptor_sha256 AS c FROM approved_examples e
            WHERE \(Self.doomed("approved_examples", "e"))
            """).flatMap { row in try ["a", "b", "c"].map { try row.text($0) } })
    }

    private struct Edge: Hashable {
        let parent: String, child: String, role: String
    }

    /// Links between files that end although both files' owners stay: the originals of removed photos, and what a theme was taught.
    private func cutLinks(_ chosen: Chosen) throws -> Set<Edge> {
        var cut: Set<Edge> = []
        func live(_ asset: String) -> String {
            """
            (EXISTS (SELECT 1 FROM clip_instances c JOIN projects p ON p.id=c.project_id WHERE c.source_asset_id=\(asset).id
                AND (NOT EXISTS (SELECT 1 FROM temp.condemned k WHERE k.tbl='clip_instances' AND k.rid=c.rowid)
                    OR (p.deleted_at IS NOT NULL AND \(ProjectCoordinator.notRemoved(.project, "p.id")))))
             OR EXISTS (SELECT 1 FROM reference_asset_members m WHERE m.source_asset_id=\(asset).id
                AND NOT EXISTS (SELECT 1 FROM temp.condemned k WHERE k.tbl='reference_asset_members' AND k.rid=m.rowid)))
            """
        }
        for row in try db.query("""
            SELECT a.id,a.probe_sha256,a.source_sha256,EXISTS (SELECT 1 FROM source_assets b WHERE b.probe_sha256=a.probe_sha256 AND \(live("b"))) AS shared
            FROM source_assets a JOIN temp.condemned k ON k.tbl='source_assets' AND k.rid=a.rowid WHERE NOT \(live("a"))
            """) {
            for table in ["source_locations", "converted_originals"] {
                try db.execute("DELETE FROM \(table) WHERE source_asset_id=?", [.uuid(row.id("id"))])
            }
            if try row.int("shared") == 0 {
                try cut.insert(Edge(parent: row.text("probe_sha256"), child: row.text("source_sha256"), role: "managed_original"))
            }
        }
        for row in try db.query("""
            SELECT v.id,v.theme_id,v.manifest_sha256 FROM theme_versions v WHERE NOT \(Self.doomed("theme_versions", "v")) AND (
                EXISTS (SELECT 1 FROM theme_feedback_members m WHERE m.theme_version_id=v.id AND \(Self.doomed("theme_feedback_members", "m")))
                OR EXISTS (SELECT 1 FROM theme_example_members m WHERE m.theme_version_id=v.id AND \(Self.doomed("theme_example_members", "m")))
                OR EXISTS (SELECT 1 FROM theme_rule_members m WHERE m.theme_version_id=v.id AND \(Self.doomed("theme_rule_members", "m"))))
            """) {
            let version = [SQLValue.uuid(try row.id("id"))], manifest = try row.text("manifest_sha256")
            var kept: Set<String> = []
            for (sql, keys) in [
                ("""
                 SELECT f.payload_sha256 AS a FROM theme_feedback_members m JOIN feedback_events f ON f.id=m.feedback_event_id
                 WHERE m.theme_version_id=? AND NOT \(Self.doomed("theme_feedback_members", "m"))
                 """, ["a"]),
                ("""
                 SELECT e.source_preview_sha256 AS a,e.result_preview_sha256 AS b,e.descriptor_sha256 AS c,g.recipe_sha256 AS d
                 FROM theme_example_members m JOIN approved_examples e ON e.id=m.approved_example_id JOIN grade_versions g ON g.id=e.grade_version_id
                 WHERE m.theme_version_id=? AND NOT \(Self.doomed("theme_example_members", "m"))
                 """, ["a", "b", "c", "d"]),
                ("""
                 SELECT r.rule_sha256 AS a FROM theme_rule_members m JOIN theme_rules r ON r.id=m.rule_id
                 WHERE m.theme_version_id=? AND NOT \(Self.doomed("theme_rule_members", "m"))
                 """, ["a"])
            ] {
                for member in try db.query(sql, version) { for key in keys { kept.insert(try member.text(key)) } }
            }
            for edge in try db.query("""
                SELECT child_sha256,role FROM blob_edges WHERE parent_sha256=? AND role IN
                    ('feedback','source_preview_sha256','result_preview_sha256','descriptor_sha256','example_recipe','rule')
                """, [.text(manifest)]) where try !kept.contains(edge.text("child_sha256")) {
                try cut.insert(Edge(parent: manifest, child: edge.text("child_sha256"), role: edge.text("role")))
            }
        }
        return cut
    }

    /// Follows every link from what is left. Whatever it doesn't reach goes.
    private func dropFiles(_ records: [SQLRow], loose: Set<String>, cut: Set<Edge>, forgotten: Set<String>,
                           keeping: Set<String>) throws -> Int64 {
        struct Record { let length: Int64, json: Bool, original: Bool, createdAt: String }
        var files: [String: Record] = [:]
        for row in records {
            files[try row.text("sha256")] = try Record(length: row.int("byte_length"), json: row.text("media_type") == "application/json",
                                                       original: row.text("role") == "source", createdAt: row.text("created_at"))
        }
        for edge in cut {
            try db.execute("DELETE FROM blob_edges WHERE parent_sha256=? AND child_sha256=? AND role=?",
                           [.text(edge.parent), .text(edge.child), .text(edge.role)])
        }
        var children: [String: [String]] = [:]
        for row in try db.query("SELECT parent_sha256,child_sha256 FROM blob_edges") {
            children[try row.text("parent_sha256"), default: []].append(try row.text("child_sha256"))
        }
        func reach(_ start: Set<String>, reading: Bool) throws -> Set<String> {
            var reached = start.filter { files[$0] != nil }, queue = Array(reached)
            while let digest = queue.popLast() {
                var next = children[digest] ?? []
                // A digest written inside a kept record counts as a link too. Originals have their own rule above.
                if reading, files[digest]?.json == true {
                    next += LibraryText.digests(in: try coordinator.artifact(digest: digest)).filter { files[$0]?.original == false && !forgotten.contains($0) }
                }
                for item in next where files[item] != nil && reached.insert(item).inserted { queue.append(item) }
            }
            return reached
        }
        var start = keeping
        for (table, column) in try fileColumns() {
            for row in try db.query("SELECT DISTINCT \(column) AS digest FROM \(table) WHERE \(column) IS NOT NULL") { start.insert(try row.text("digest")) }
        }
        for row in try db.query("SELECT details FROM styles") { start.formUnion(LibraryText.digests(in: Data(try row.text("details").utf8))) }
        let used = try reach(start, reading: true)
        let released = try reach(loose.union(cut.map(\.child)), reading: false)
        var freed: Int64 = 0
        for (digest, file) in files where !used.contains(digest) && (released.contains(digest) || file.createdAt < unusedSince) {
            try coordinator.forget(digest, length: file.length)
            freed += file.length
        }
        return freed
    }

    // MARK: The list

    private func finish(_ chosen: Chosen) throws -> PurgeResult {
        var result = PurgeResult()
        // The approval that an example came from can stay behind as the photo's own.
        let taught = """
            (SELECT approval_event_id AS id FROM approved_examples UNION SELECT confirmation_event_id FROM theme_rules
             UNION SELECT feedback_event_id FROM theme_feedback_members)
            """
        let tables: [RemovedItem.Kind: String] = [.project: "projects", .clip: "clip_instances", .version: "grade_versions",
                                                  .style: "styles", .theme: "themes", .lesson: taught]
        for id in chosen.items {
            guard let table = tables[id.kind] else { continue }
            if try db.query("SELECT 1 FROM \(table) WHERE id=?", [.uuid(id.item)]).isEmpty {
                result.deleted.insert(id)
            } else {
                result.partlyKept.insert(id)
                try db.execute("UPDATE removals SET emptied_at=COALESCE(emptied_at,?) WHERE kind=? AND item_id=?",
                               [.text(now), .text(id.kind.rawValue), .uuid(id.item)])
            }
        }
        // This also covers a photo or version that was removed on its own before its project went.
        for (kind, table) in tables {
            try db.execute("DELETE FROM removals WHERE kind=? AND item_id NOT IN (SELECT id FROM \(table))", [.text(kind.rawValue)])
        }
        return result
    }
}

/// Finds identifiers and file digests in saved text without decoding it.
enum LibraryText {
    static func digests(in data: Data) -> Set<String> {
        var found: Set<String> = []
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var start = 0
            for index in 0...bytes.count {
                if index < bytes.count, isHex(bytes[index]) { continue }
                if index - start == 64 { found.insert(String(decoding: bytes[start..<index], as: UTF8.self)) }
                start = index + 1
            }
        }
        return found
    }

    static func ids(in data: Data) -> Set<UUID> {
        var found: Set<UUID> = []
        let dashes: Set<Int> = [8, 13, 18, 23]
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var index = 0
            while index + 36 <= bytes.count {
                guard let wrong = (0..<36).first(where: { dashes.contains($0) ? bytes[index + $0] != 45 : !isAnyHex(bytes[index + $0]) }) else {
                    if let id = UUID(uuidString: String(decoding: bytes[index..<index + 36], as: UTF8.self)) { found.insert(id) }
                    index += 36
                    continue
                }
                // A wrong first character moves on by one; a longer run can still hold an identifier that starts later.
                index += max(1, wrong < 8 ? wrong + 1 : 1)
            }
        }
        return found
    }

    private static func isHex(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (97...102).contains(byte) }
    private static func isAnyHex(_ byte: UInt8) -> Bool { isHex(byte) || (65...70).contains(byte) }
}
