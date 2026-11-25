import Foundation
import ThemeGradeContracts

extension ProjectCoordinator {
    static let stillRange: WireValue = .object([
        "start": .object(["ticks": "0", "timescale": 1]),
        "end": .object(["ticks": "1", "timescale": 1])
    ])

    public func createTheme(name: String, id: UUID? = nil, commandID: UUID = UUIDv7.make()) throws -> ThemeRecord {
        let themeID = id ?? commandID
        let name = try Self.validatedName(name, max: 120)
        _ = try mutation(commandID: commandID, type: "CreateTheme", themeID: themeID,
                         payload: ["name": .string(name), "theme_id": .uuid(themeID),
                                   "expected_theme_version_id": .null, "initial_rules": .array([])]) { _, now in
            guard try findTheme(themeID) == nil else { throw PersistenceError.conflict("Theme identity already exists") }
            try db.execute("INSERT INTO themes(id,name,created_at) VALUES(?,?,?)", [.uuid(themeID), .text(name), .text(now)])
            let versionID = try insertThemeVersion(themeID: themeID, parentID: nil, evidence: [], examples: [], rules: [],
                                                  revocations: [], now: now)
            try db.execute("UPDATE themes SET current_version_id=? WHERE id=?", [.uuid(versionID), .uuid(themeID)])
            return Mutation(bindings: ["theme": themeID, "theme_version": versionID])
        }
        return try theme(id: themeID)
    }

    public func renameTheme(themeID: UUID, expectedMetadataRevision: Int64, name: String,
                            commandID: UUID = UUIDv7.make()) throws -> ThemeRecord {
        let name = try Self.validatedName(name, max: 120)
        _ = try mutation(commandID: commandID, type: "RenameTheme", themeID: themeID,
                         payload: ["theme_id": .uuid(themeID), "expected_theme_metadata_revision": .string(String(expectedMetadataRevision)),
                                   "name": .string(name)]) { _, _ in
            let prior = try theme(id: themeID)
            guard expectedMetadataRevision == prior.metadataRevision else {
                throw PersistenceError.stale(expected: expectedMetadataRevision, actual: prior.metadataRevision)
            }
            guard expectedMetadataRevision < Int64.max,
                  try db.execute("UPDATE themes SET name=?,metadata_revision=? WHERE id=? AND metadata_revision=?",
                                 [.text(name), .int(expectedMetadataRevision + 1), .uuid(themeID), .int(expectedMetadataRevision)]) == 1 else {
                throw PersistenceError.conflict("Theme metadata changed")
            }
            return Mutation(bindings: ["theme": themeID, "theme_version": prior.currentVersionID])
        }
        return try theme(id: themeID)
    }

    public func archiveTheme(themeID: UUID, expectedMetadataRevision: Int64, archived: Bool = true,
                             commandID: UUID = UUIDv7.make()) throws -> ThemeRecord {
        _ = try mutation(commandID: commandID, type: "ArchiveTheme", themeID: themeID,
                         payload: ["theme_id": .uuid(themeID), "expected_theme_metadata_revision": .string(String(expectedMetadataRevision)),
                                   "archived": .bool(archived)]) { _, now in
            let prior = try theme(id: themeID)
            guard expectedMetadataRevision == prior.metadataRevision else {
                throw PersistenceError.stale(expected: expectedMetadataRevision, actual: prior.metadataRevision)
            }
            guard expectedMetadataRevision < Int64.max,
                  try db.execute("UPDATE themes SET archived_at=?,metadata_revision=? WHERE id=? AND metadata_revision=?",
                                 [archived ? .text(now) : .null, .int(expectedMetadataRevision + 1),
                                  .uuid(themeID), .int(expectedMetadataRevision)]) == 1 else {
                throw PersistenceError.conflict("Theme metadata changed")
            }
            return Mutation(bindings: ["theme": themeID, "theme_version": prior.currentVersionID])
        }
        return try theme(id: themeID)
    }

    public func pinTheme(projectID: UUID, expectedRevision: Int64, themeID: UUID, themeVersionID: UUID,
                         commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try mutation(commandID: commandID, type: "PinProjectThemeVersion", projectID: projectID, expectedRevision: expectedRevision,
                     payload: ["theme_id": .uuid(themeID), "theme_version_id": .uuid(themeVersionID)]) { project, _ in
            guard let project else { throw PersistenceError.missing("Project") }
            _ = try requireThemeVersion(themeVersionID, themeID: themeID)
            if themeID != project.themeID, try theme(id: themeID).archived {
                throw PersistenceError.invalid("An archived theme is unavailable for a new project pin")
            }
            let changed = project.themeID != themeID || project.themeVersionID != themeVersionID
            if changed {
                try db.execute("UPDATE projects SET theme_id=?,theme_version_id=? WHERE id=?",
                               [.uuid(themeID), .uuid(themeVersionID), .uuid(projectID)])
            }
            return Mutation(bindings: ["theme": themeID, "theme_version": themeVersionID], semantic: changed)
        }
    }

    func themeMembers(themeID: UUID, versionID: UUID) throws -> (feedback: [UUID], examples: [UUID], rules: [UUID], revocations: [UUID]) {
        let version = try requireThemeVersion(versionID, themeID: themeID)
        let feedback = try db.query("""
            SELECT feedback_event_id FROM theme_feedback_members WHERE theme_id=? AND theme_version_id=? ORDER BY feedback_event_id
            """, [.uuid(themeID), .uuid(versionID)]).map { try $0.id("feedback_event_id") }
        let examples = try db.query("""
            SELECT approved_example_id FROM theme_example_members WHERE theme_id=? AND theme_version_id=? ORDER BY approved_example_id
            """, [.uuid(themeID), .uuid(versionID)]).map { try $0.id("approved_example_id") }
        let rules = try db.query("""
            SELECT rule_id FROM theme_rule_members WHERE theme_id=? AND theme_version_id=? ORDER BY rule_id
            """, [.uuid(themeID), .uuid(versionID)]).map { try $0.id("rule_id") }
        let revocations = try jsonArtifact(version.text("manifest_sha256")).objectValue?["revocation_ids"]?.arrayValue?
            .compactMap(\.uuidValue) ?? []
        return (feedback, examples, rules, revocations)
    }

    func insertThemeVersion(themeID: UUID, parentID: UUID?, evidence: [UUID], examples: [UUID], rules: [UUID],
                            revocations: [UUID], now: String, id: UUID = UUIDv7.make()) throws -> UUID {
        let ordinal = try required("SELECT COALESCE(MAX(ordinal),0)+1 AS next FROM theme_versions WHERE theme_id=?",
                                   [.uuid(themeID)], label: "Theme ordinal").int("next")
        func ids(_ values: [UUID]) -> [WireValue] {
            Set(values).sorted { $0.uuidString < $1.uuidString }.map(WireValue.uuid)
        }
        let manifest = try registerJSON([
            "schema_version": "1.0.0", "id": .uuid(id), "theme_id": .uuid(themeID), "parent_id": .uuid(parentID),
            "ordinal": .string(String(ordinal)), "included_feedback_ids": .array(ids(evidence)),
            "approved_example_ids": .array(ids(examples)), "active_rule_ids": .array(ids(rules)),
            "revocation_ids": .array(ids(revocations)), "descriptor_version": "tg-source-descriptor-1",
            "retrieval_version": "tg-retrieval-1", "ranker_artifact": .null, "created_at": .string(now)
        ] as [String: WireValue], role: "theme_version", at: now)
        try db.execute("""
            INSERT INTO theme_versions(id,theme_id,parent_id,ordinal,manifest_sha256,created_at) VALUES(?,?,?,?,?,?)
            """, [.uuid(id), .uuid(themeID), .uuid(parentID), .int(ordinal), .text(manifest), .text(now)])
        for item in Set(evidence) {
            let row = try required("""
                SELECT * FROM feedback_events WHERE id=? AND theme_id=? AND scope='theme'
                    AND actor='user' AND explicit=1 AND kind IN ('grade_approved','theme_rule_confirmed','pairwise_judgment','feedback_revoked')
                """, [.uuid(item), .uuid(themeID)], label: "Eligible theme evidence")
            try db.execute("INSERT INTO theme_feedback_members(theme_id,theme_version_id,feedback_event_id) VALUES(?,?,?)",
                           [.uuid(themeID), .uuid(id), .uuid(item)])
            try edge(manifest, row.text("payload_sha256"), role: "feedback")
        }
        for item in Set(examples) {
            let row = try required("""
                SELECT e.* FROM approved_examples e JOIN feedback_events f ON f.id=e.approval_event_id AND f.theme_id=e.theme_id
                WHERE e.id=? AND e.theme_id=? AND f.scope='theme' AND f.kind='grade_approved' AND f.actor='user' AND f.explicit=1
                """, [.uuid(item), .uuid(themeID)], label: "Eligible approved example")
            guard evidence.contains(try row.id("approval_event_id")) else {
                throw PersistenceError.invalid("Example approval event is not in the theme version")
            }
            try db.execute("INSERT INTO theme_example_members(theme_id,theme_version_id,approved_example_id) VALUES(?,?,?)",
                           [.uuid(themeID), .uuid(id), .uuid(item)])
            for key in ["source_preview_sha256", "result_preview_sha256", "descriptor_sha256"] {
                try edge(manifest, row.text(key), role: key)
            }
            try edge(manifest, grade(id: row.id("grade_version_id")).recipeDigest, role: "example_recipe")
        }
        for item in Set(rules) {
            let row = try required("SELECT * FROM theme_rules WHERE id=? AND theme_id=?", [.uuid(item), .uuid(themeID)], label: "Theme rule")
            guard evidence.contains(try row.id("confirmation_event_id")) else {
                throw PersistenceError.invalid("Rule confirmation is not in the theme version")
            }
            try db.execute("INSERT INTO theme_rule_members(theme_id,theme_version_id,rule_id) VALUES(?,?,?)",
                           [.uuid(themeID), .uuid(id), .uuid(item)])
            try edge(manifest, row.text("rule_sha256"), role: "rule")
        }
        return id
    }

    func insertFeedback(kind: String, scope: FeedbackScope, project: ProjectRecord?, clipID: UUID?, gradeID: UUID?,
                        payload: [String: WireValue], now: String, themeID: UUID? = nil, themeVersionID: UUID? = nil,
                        id: UUID = UUIDv7.make(), region: (id: UUID, range: RationalRange)? = nil) throws -> UUID {
        guard (scope == .region) == (region != nil), let themeID = project?.themeID ?? themeID,
              let version = project?.themeVersionID ?? themeVersionID else {
            throw PersistenceError.invalid("Feedback needs a supported scope and theme pin")
        }
        var shotID: UUID?
        if scope == .shot {
            guard let clipID else { throw PersistenceError.invalid("Shot feedback requires an occurrence") }
            let clip = try self.clip(id: clipID)
            shotID = try required("SELECT id FROM shots WHERE source_asset_id=? ORDER BY id LIMIT 1",
                                  [.uuid(clip.sourceAssetID)], label: "Imported still shot").id("id")
        }
        if let region {
            guard let clipID else { throw PersistenceError.invalid("Region feedback requires an occurrence") }
            _ = try required("SELECT id FROM regions WHERE id=? AND clip_instance_id=?",
                             [.uuid(region.id), .uuid(clipID)], label: "Feedback region")
        }
        let range = try clipID.map { id in try Self.indexedRange(region?.range ?? clipSourceRange(clipID: id)) }
        let payloadDigest = try registerJSON(payload, role: "feedback_payload", at: now)
        try db.execute("""
            INSERT INTO feedback_events(id,kind,actor,explicit,scope,project_id,theme_id,theme_version_id,clip_instance_id,
                shot_id,region_id,grade_version_id,start_ticks,end_ticks,timescale,payload_sha256,created_at)
            VALUES(?,?,'user',1,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.uuid(id), .text(kind), .text(scope.rawValue), .uuid(project?.id), .uuid(themeID), .uuid(version),
                  .uuid(clipID), .uuid(shotID), .uuid(region?.id), .uuid(gradeID), .revision(range?.start),
                  .revision(range?.end), .revision(range?.scale), .text(payloadDigest), .text(now)])
        return id
    }

    public func feedback(projectID: UUID) throws -> [FeedbackRecord] {
        try locked {
            try db.query("SELECT * FROM feedback_events WHERE project_id=? ORDER BY created_at,id",
                         [.uuid(projectID)]).map { row in
                guard let scope = FeedbackScope(rawValue: try row.text("scope")) else {
                    throw PersistenceError.corrupt("Unknown feedback scope")
                }
                return try FeedbackRecord(id: row.id("id"), kind: row.text("kind"), scope: scope,
                                          gradeID: row["grade_version_id"].id, themeID: row.id("theme_id"),
                                          themeVersionID: row.id("theme_version_id"), payloadDigest: row.text("payload_sha256"))
            }
        }
    }

    func approvedExample(_ row: SQLRow) throws -> ApprovedExampleRecord {
        try ApprovedExampleRecord(id: row.id("id"), themeID: row.id("theme_id"), gradeID: row.id("grade_version_id"),
                                  sourceAssetID: row.id("source_asset_id"), sourcePreviewDigest: row.text("source_preview_sha256"),
                                  resultPreviewDigest: row.text("result_preview_sha256"), descriptorDigest: row.text("descriptor_sha256"))
    }

    public func approvedExamples(projectID: UUID) throws -> [ApprovedExampleRecord] {
        try locked {
            let project = try self.project(id: projectID)
            return try approvedExamples(themeID: project.themeID, versionID: project.themeVersionID)
        }
    }

    public func approveGrade(projectID: UUID, expectedRevision: Int64, clipID: UUID, gradeID: UUID,
                             scope: FeedbackScope = .shot, label: String? = nil,
                             commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        guard scope == .shot || scope == .project else {
            throw PersistenceError.invalid("Use Remember for explicit theme-scoped approval and paired evidence")
        }
        return try approve(projectID: projectID, expectedRevision: expectedRevision, clipID: clipID, gradeID: gradeID,
                           scope: scope, label: label, example: nil, commandID: commandID)
    }

    func approve(projectID: UUID, expectedRevision: Int64, clipID: UUID, gradeID: UUID,
                 scope: FeedbackScope, label: String?, example: (source: String, result: String, descriptor: String)?,
                 commandID: UUID) throws -> CommandReceipt {
        let request: [String: WireValue] = ["schema_version": "1.0.0", "kind": "grade_approved",
            "grade_version_id": .uuid(gradeID), "label": .text(label)]
        return try mutation(commandID: commandID, type: "ApproveGradeVersion", projectID: projectID, expectedRevision: expectedRevision,
                            payload: ["clip_instance_id": .uuid(clipID), "scope": .string(scope.rawValue),
                                      "feedback": .object(request), "source_preview": .text(example?.source),
                                      "result_preview": .text(example?.result), "descriptor": .text(example?.descriptor)]) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            let clip = try requireClip(clipID, projectID: projectID)
            let grade = try self.grade(id: gradeID)
            guard grade.clipID == clipID, grade.mappingID == clip.mappingID, grade.sourceAssetID == clip.sourceAssetID else {
                throw PersistenceError.invalid("Approval targets an unrelated grade")
            }
            try verifyStoredAppearanceGrade(gradeID)
            let feedbackID = try insertFeedback(kind: "grade_approved", scope: scope, project: project,
                                                clipID: clipID, gradeID: gradeID, payload: request, now: now)
            let changed = clip.acceptedGradeID != gradeID
            if changed || clip.acceptedFeedbackID == nil {
                try db.execute("UPDATE clip_instances SET accepted_grade_version_id=?,accepted_feedback_id=? WHERE id=?",
                               [.uuid(gradeID), .uuid(feedbackID), .uuid(clipID)])
            }
            var bindings = ["feedback": feedbackID, "grade": gradeID, "clip": clipID]
            if let example {
                guard scope == .theme, grade.themeID == project.themeID else {
                    throw PersistenceError.invalid("Only same-theme grades can become learned examples")
                }
                for digest in [example.source, example.result, example.descriptor] { _ = try artifact(digest: digest) }
                let exampleID = Self.newID()
                try db.execute("""
                    INSERT INTO approved_examples(id,theme_id,approval_event_id,grade_version_id,source_asset_id,source_preview_sha256,
                        result_preview_sha256,descriptor_sha256,created_at) VALUES(?,?,?,?,?,?,?,?,?)
                    """, [.uuid(exampleID), .uuid(project.themeID), .uuid(feedbackID), .uuid(gradeID), .uuid(grade.sourceAssetID),
                          .text(example.source), .text(example.result), .text(example.descriptor), .text(now)])
                bindings["example"] = exampleID
            }
            return Mutation(bindings: bindings, semantic: changed)
        }
    }
}
