import Foundation
import ThemeGradeContracts

extension ProjectCoordinator {
    func decodeClip(_ row: SQLRow) throws -> ClipRecord {
        let approved = row["accepted_grade_version_id"].id
        let accepted = try approved.flatMap { try isRemoved(.version, $0) ? nil : $0 }
        return try ClipRecord(id: row.id("id"), projectID: row.id("project_id"), sourceAssetID: row.id("source_asset_id"),
                       mappingID: row.id("current_mapping_version_id"), workingGradeID: row.id("working_grade_version_id"),
                       acceptedGradeID: accepted, acceptedFeedbackID: accepted == nil ? nil : row["accepted_feedback_id"].id)
    }

    public func clip(id: UUID) throws -> ClipRecord {
        try locked {
            try decodeClip(required("""
                SELECT c.* FROM clip_instances c JOIN projects p ON p.id=c.project_id
                WHERE c.id=? AND p.deleted_at IS NULL AND \(Self.notRemoved(.clip, "c.id"))
                """, [.uuid(id)], label: "Clip occurrence"))
        }
    }

    public func clips(projectID: UUID) throws -> [ClipRecord] {
        try locked {
            try db.query("""
                SELECT c.* FROM clip_instances c JOIN projects p ON p.id=c.project_id
                WHERE p.id=? AND p.deleted_at IS NULL AND \(Self.notRemoved(.clip, "c.id")) ORDER BY c.created_at,c.id
                """, [.uuid(projectID)]).map(decodeClip)
        }
    }

    /// The items whose current version is still the one they were added with (N24).
    public func ungradedClips(projectID: UUID) throws -> Set<UUID> {
        try locked {
            Set(try db.query("""
                SELECT c.id FROM clip_instances c JOIN grade_versions g ON g.id=c.working_grade_version_id
                WHERE c.project_id=? AND g.parent_id IS NULL
                """, [.uuid(projectID)]).map { try $0.id("id") })
        }
    }

    func retainedClipBinding(_ id: UUID) throws -> (projectID: UUID, sourceAssetID: UUID) {
        let row = try required("SELECT project_id,source_asset_id FROM clip_instances WHERE id=?",
                               [.uuid(id)], label: "Retained clip occurrence")
        return try (row.id("project_id"), row.id("source_asset_id"))
    }

    func requireClip(_ clipID: UUID, projectID: UUID, baseGradeID: UUID? = nil) throws -> ClipRecord {
        let clip = try self.clip(id: clipID)
        guard clip.projectID == projectID else { throw PersistenceError.invalid("Occurrence does not belong to the project") }
        if let baseGradeID, clip.workingGradeID != baseGradeID {
            throw PersistenceError.conflict("The working grade changed")
        }
        return clip
    }

    func decodeGrade(_ row: SQLRow) throws -> GradeRecord {
        let digest = try row.text("provenance_sha256")
        guard let manifest = try jsonArtifact(digest).objectValue,
              let label = manifest["label"]?.stringValue,
              let provenance = manifest["provenance"]?.stringValue else {
            throw PersistenceError.corrupt("Invalid grade provenance")
        }
        let facets = try manifest["reference_facets"].map { value -> Set<ReferenceFacet> in
            guard let items = value.arrayValue, !items.isEmpty else {
                throw PersistenceError.corrupt("Invalid selected reference facets")
            }
            let facets = Set(items.compactMap { $0.stringValue.flatMap(ReferenceFacet.init(rawValue:)) })
            guard facets.count == items.count else { throw PersistenceError.corrupt("Invalid selected reference facets") }
            return facets
        }
        return try GradeRecord(id: row.id("id"), clipID: row.id("clip_instance_id"), sourceAssetID: row.id("source_asset_id"),
                               mappingID: row.id("clip_mapping_version_id"), parentID: row["parent_id"].id,
                               themeID: row.id("theme_id"), themeVersionID: row.id("theme_version_id"),
                               recipeDigest: row.text("recipe_sha256"), technicalFingerprint: row.text("technical_fingerprint"),
                               label: label, provenance: provenance, referenceFacets: facets, createdAt: row.text("created_at"))
    }

    public func grade(id: UUID) throws -> GradeRecord {
        try locked { try decodeGrade(required("SELECT * FROM grade_versions WHERE id=?", [.uuid(id)], label: "Grade version")) }
    }

    public func grades(clipID: UUID) throws -> [GradeRecord] {
        try locked {
            try db.query("""
                SELECT * FROM grade_versions WHERE clip_instance_id=? AND \(Self.notRemoved(.version, "grade_versions.id"))
                ORDER BY created_at DESC,id DESC
                """, [.uuid(clipID)])
                .map(decodeGrade)
        }
    }

    public func recipe(gradeID: UUID) throws -> RecipeV1 {
        try locked {
            let grade = try grade(id: gradeID)
            let recipe = try readRecipe(digest: grade.recipeDigest)
            let asset = try asset(id: grade.sourceAssetID)
            guard recipe.sourceAssetID == grade.sourceAssetID, recipe.clipInstanceID == grade.clipID,
                  recipe.inputProfileID == asset.profile else {
                throw PersistenceError.corrupt("Saved recipe no longer matches its bound source/profile")
            }
            _ = try verifiedGradeClosure(grade, recipe: recipe, asset: asset)
            return recipe
        }
    }

    func readRecipe(digest: String) throws -> RecipeV1 {
        let bytes = try artifact(digest: digest)
        let recipe = try CanonicalJSON.decode(RecipeV1.self, from: bytes)
        guard try CanonicalJSON.encode(recipe) == bytes else {
            throw PersistenceError.corrupt("Saved recipe is not canonical")
        }
        return recipe
    }

    func verifiedGradeClosure(_ grade: GradeRecord, recipe: RecipeV1, asset: AssetRecord) throws -> GradeRecipeClosure {
        let closure = try gradeRecipeClosure(rootID: grade.id, parentID: grade.parentID, mappingID: grade.mappingID,
                                             rootRecipe: recipe, recipeDigest: grade.recipeDigest, asset: asset)
        try verifyGradeArtifactBudget(closure)
        for (digest, node) in closure.nodes {
            _ = try verifyLUT(node.recipe)
            try validateLocalMaskBindings(node.recipe, asset: asset, mappingID: grade.mappingID)
            try requireGradeEdge(digest, asset.probeDigest, role: "source_interpretation")
            for layer in node.recipe.localLayers {
                try requireGradeEdge(digest, layer.maskRevisionDigest, role: "local_mask_revision")
            }
            if let lut = node.recipe.globalLUT {
                try requireGradeEdge(digest, lut.sha256, role: "global_lut")
            }
            for lock in node.recipe.appearanceLocks {
                try requireGradeEdge(digest, lock.maskRevisionDigest, role: "appearance_lock_mask_revision")
                try requireGradeEdge(digest, lock.baselineRecipeDigest, role: "appearance_lock_baseline_recipe")
            }
        }
        return closure
    }

    func verifyLUT(_ recipe: RecipeV1) throws -> (manifest: String, vertices: String)? {
        guard let lut = recipe.globalLUT else { return nil }
        guard let manifest = try jsonArtifact(lut.sha256).objectValue,
              manifest["artifact_type"]?.stringValue == "lut3d",
              manifest["size"]?.intValue == Int64(lut.size),
              let vertices = manifest["vertex_blob_sha256"]?.stringValue else {
            throw PersistenceError.invalid("Missing or incompatible LUT manifest")
        }
        let vertexLength = lut.size * lut.size * lut.size * 12
        let vertex = try required("SELECT byte_length FROM blob_records WHERE sha256=?", [.text(vertices)], label: "LUT vertices")
        guard try vertex.int("byte_length") == vertexLength, try artifact(digest: vertices).count == vertexLength else {
            throw PersistenceError.invalid("LUT vertex buffer does not match manifest dimensions")
        }
        let binding = try db.query("SELECT child_sha256 FROM blob_edges WHERE parent_sha256=? AND child_sha256=?",
                                   [.text(lut.sha256), .text(vertices)])
        guard !binding.isEmpty else { throw PersistenceError.invalid("LUT vertex blob is not retained by its manifest") }
        return (lut.sha256, vertices)
    }

    func insertGrade(id: UUID, parentID: UUID?, mappingID: UUID, project: ProjectRecord, recipe: RecipeV1,
                     provenance: String, label: String, now: String, unlocking: Set<UUID> = [],
                     referenceFacets: Set<ReferenceFacet>? = nil) throws {
        try recipe.validated()
        let source = try asset(id: recipe.sourceAssetID)
        guard source.profile == recipe.inputProfileID else {
            throw PersistenceError.invalid("Recipe input profile differs from the source interpretation")
        }
        let previous = try parentID.map { try readRecipe(digest: grade(id: $0).recipeDigest) }
        if let previous { try validateLockTransition(recipe, previous: previous, unlocking: unlocking) }
        let bytes = try CanonicalJSON.encode(recipe)
        let recipeDigest = ContentDigest.sha256(bytes)
        let closure = try gradeRecipeClosure(rootID: id, parentID: parentID, mappingID: mappingID, rootRecipe: recipe,
                                             recipeDigest: recipeDigest, asset: source)
        try verifyGradeArtifactBudget(closure)
        _ = try verifyLUT(recipe)
        try validateLocalMaskBindings(recipe, asset: source, mappingID: mappingID)
        if !recipe.appearanceLocks.isEmpty {
            try validateAppearanceAdmission(closure, previous: previous, clipID: recipe.clipInstanceID,
                                            mappingID: mappingID, asset: source)
        }
        try register(bytes, mediaType: "application/json", role: "recipe", at: now)
        for layer in recipe.localLayers { try edge(recipeDigest, layer.maskRevisionDigest, role: "local_mask_revision") }
        if let lut = recipe.globalLUT { try edge(recipeDigest, lut.sha256, role: "global_lut") }
        for lock in recipe.appearanceLocks {
            try edge(recipeDigest, lock.maskRevisionDigest, role: "appearance_lock_mask_revision")
            try edge(recipeDigest, lock.baselineRecipeDigest, role: "appearance_lock_baseline_recipe")
        }
        try edge(recipeDigest, source.probeDigest, role: "source_interpretation")
        let technical: WireValue = .object([
            "schema_version": "1.0.0", "input_profile_id": .string(recipe.inputProfileID.rawValue),
            "clip_mapping_version_id": .uuid(mappingID), "values": .object([
                "/global_ops/0/params/ev": .number(recipe.globalOps.exposureEV),
                "/global_ops/1/params/tint": .number(recipe.globalOps.tint),
                "/global_ops/1/params/warmth": .number(recipe.globalOps.warmth)
            ])
        ])
        let technicalDigest = ContentDigest.sha256(try CanonicalJSON.encode(technical))
        var gradeProvenance: [String: WireValue] = [
            "schema_version": "1.0.0", "provenance": .string(provenance), "label": .string(label),
            "theme_version_id": .uuid(project.themeVersionID), "technical_fingerprint": .string(technicalDigest)
        ]
        if let referenceFacets {
            gradeProvenance["reference_facets"] = .array(referenceFacets.map(\.rawValue).sorted().map(WireValue.string))
        }
        let provenanceDigest = try registerJSON(gradeProvenance, role: "grade_provenance", at: now)
        try db.execute("""
            INSERT INTO grade_versions(id,clip_instance_id,source_asset_id,clip_mapping_version_id,parent_id,theme_id,
                theme_version_id,recipe_sha256,provenance_sha256,technical_fingerprint,engine_version,created_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,'tg-color-1',?)
            """, [.uuid(id), .uuid(recipe.clipInstanceID), .uuid(recipe.sourceAssetID), .uuid(mappingID), .uuid(parentID),
                  .uuid(project.themeID), .uuid(project.themeVersionID), .text(recipeDigest), .text(provenanceDigest),
                  .text(technicalDigest), .text(now)])
    }

    func requireSourceBinding(_ recipe: RecipeV1, clip: ClipRecord) throws {
        guard recipe.clipInstanceID == clip.id, recipe.sourceAssetID == clip.sourceAssetID else {
            throw PersistenceError.invalid("Recipe targets another source or occurrence")
        }
    }

    public func commitManualGrade(projectID: UUID, expectedRevision: Int64, clipID: UUID,
                                  baseGradeID: UUID, recipe: RecipeV1, label: String = "Manual adjustment",
                                  commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let label = try Self.validatedName(label, max: 120)
        return try mutation(commandID: commandID, type: "CommitManualGrade", projectID: projectID,
                            expectedRevision: expectedRevision, payload: ["clip_instance_id": .uuid(clipID),
                                "base_grade_version_id": .uuid(baseGradeID), "recipe": WireValue.encode(recipe),
                                "label": .string(label)]) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            let clip = try requireClip(clipID, projectID: projectID, baseGradeID: baseGradeID)
            try requireSourceBinding(recipe, clip: clip)
            let newID = Self.newID()
            try insertGrade(id: newID, parentID: baseGradeID, mappingID: clip.mappingID, project: project, recipe: recipe,
                            provenance: "manual", label: label, now: now)
            try setWorking(newID, clip: clip)
            return Mutation(bindings: ["clip": clipID, "grade": newID, "previous_grade": baseGradeID], semantic: true)
        }
    }

    func setWorking(_ id: UUID, clip: ClipRecord) throws {
        let target = try grade(id: id)
        guard target.clipID == clip.id, target.sourceAssetID == clip.sourceAssetID, target.mappingID == clip.mappingID else {
            throw PersistenceError.invalid("Grade does not belong to this source occurrence and mapping")
        }
        _ = try recipe(gradeID: id)
        try db.execute("UPDATE clip_instances SET working_grade_version_id=? WHERE id=?", [.uuid(id), .uuid(clip.id)])
    }

    public func selectGrade(projectID: UUID, expectedRevision: Int64, clipID: UUID, gradeID: UUID,
                            commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try navigateGrade(projectID: projectID, expectedRevision: expectedRevision, clipID: clipID, explicit: gradeID,
                          reason: "restore", commandID: commandID)
    }

    public func undoGrade(projectID: UUID, expectedRevision: Int64, clipID: UUID,
                          commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try navigateGrade(projectID: projectID, expectedRevision: expectedRevision, clipID: clipID, explicit: nil,
                          reason: "undo", commandID: commandID)
    }

    public func redoGrade(projectID: UUID, expectedRevision: Int64, clipID: UUID,
                          commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try navigateGrade(projectID: projectID, expectedRevision: expectedRevision, clipID: clipID, explicit: nil,
                          reason: "redo", commandID: commandID)
    }

    private func redoTrail(_ clip: ClipRecord) throws -> [UUID] {
        var history: [UUID] = []
        for row in try db.query("""
            SELECT event_type,payload_sha256 FROM project_events WHERE project_id=? AND semantic_change=1 AND
                event_type IN ('SelectGradeVersion','CommitManualGrade','ApplyGradeProposal','PinAppearance','UnlockAppearance')
            ORDER BY project_revision
            """, [.uuid(clip.projectID)]) {
            let receipt = try JSONDecoder().decode(CommandReceipt.self, from: artifact(digest: row.text("payload_sha256")))
            guard receipt.clipID == clip.id else { continue }
            if receipt.bindings["undo"] != nil, let previous = receipt.bindings["previous_grade"] {
                history.append(previous)
            } else if receipt.bindings["redo"] != nil, receipt.gradeID == history.last {
                _ = history.popLast()
            } else {
                history.removeAll()
            }
        }
        return try history.filter(isInHistory)
    }

    /// Deleted versions are skipped by Undo and Redo.
    private func isInHistory(_ id: UUID) throws -> Bool {
        try !db.query("SELECT 1 FROM grade_versions WHERE id=? AND \(Self.notRemoved(.version, "grade_versions.id"))", [.uuid(id)]).isEmpty
    }

    private func parentInHistory(_ id: UUID) throws -> UUID? {
        var parent = try grade(id: id).parentID
        while let next = parent, try !isInHistory(next) { parent = try grade(id: next).parentID }
        return parent
    }

    /// Proposal candidates of a clip that were never its current version: previews that were looked at and
    /// not kept. A candidate counts as used if it is current, if another version was made from it, or if an
    /// ApplyGradeProposal or SelectGradeVersion command ever chose it. Nothing is deleted; the History panel
    /// only groups these under "Tried" (N11).
    public func neverCurrentCandidates(clipID: UUID) throws -> Set<UUID> {
        try locked {
            let clip = try clip(id: clipID)
            var candidates = Set(try db.query("""
                SELECT c.grade_version_id FROM proposal_candidates c JOIN grade_versions g ON g.id=c.grade_version_id
                WHERE g.clip_instance_id=?
                """, [.uuid(clipID)]).map { try $0.id("grade_version_id") })
            guard !candidates.isEmpty else { return [] }
            candidates.remove(clip.workingGradeID)
            for row in try db.query("SELECT parent_id FROM grade_versions WHERE clip_instance_id=? AND parent_id IS NOT NULL",
                                    [.uuid(clipID)]) {
                candidates.remove(try row.id("parent_id"))
            }
            for row in try db.query("""
                SELECT payload_sha256 FROM project_events WHERE project_id=? AND semantic_change=1 AND
                    event_type IN ('ApplyGradeProposal','SelectGradeVersion')
                """, [.uuid(clip.projectID)]) where !candidates.isEmpty {
                let receipt = try JSONDecoder().decode(CommandReceipt.self, from: artifact(digest: row.text("payload_sha256")))
                if receipt.clipID == clipID, let chosen = receipt.gradeID { candidates.remove(chosen) }
            }
            return candidates
        }
    }

    public func canRedoGrade(clipID: UUID) throws -> Bool {
        try locked { try !redoTrail(clip(id: clipID)).isEmpty }
    }

    private func navigateGrade(projectID: UUID, expectedRevision: Int64, clipID: UUID, explicit: UUID?,
                               reason: String, commandID: UUID) throws -> CommandReceipt {
        try mutation(commandID: commandID, type: "SelectGradeVersion", projectID: projectID,
                     expectedRevision: expectedRevision, payload: ["clip_instance_id": .uuid(clipID),
                         "target_grade_version_id": .uuid(explicit), "reason": .string(reason)]) { _, _ in
            let clip = try requireClip(clipID, projectID: projectID)
            let chosen: UUID?
            switch reason {
            case "undo": chosen = try parentInHistory(clip.workingGradeID)
            case "redo": chosen = try redoTrail(clip).last
            default: chosen = try explicit.flatMap { try isInHistory($0) ? $0 : nil }
            }
            guard let chosen else { throw PersistenceError.missing("There is no \(reason) version") }
            let changed = chosen != clip.workingGradeID
            if changed { try setWorking(chosen, clip: clip) }
            return Mutation(bindings: ["clip": clipID, "grade": chosen, "previous_grade": clip.workingGradeID,
                                        reason: chosen], semantic: changed)
        }
    }

    public func materializeCandidates(projectID: UUID, expectedRevision: Int64, clipID: UUID, baseGradeID: UUID,
                                      candidates: [ProposedGrade], provenance: String = "recorded_mock_v1",
                                      referenceFacetsByCandidate: [UUID: Set<ReferenceFacet>] = [:],
                                      commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let candidateIDs = Set(candidates.map(\.id))
        guard (1...3).contains(candidates.count), candidateIDs.count == candidates.count else {
            throw PersistenceError.invalid("A proposal needs one to three unique candidate IDs")
        }
        guard referenceFacetsByCandidate.isEmpty ||
                (["deterministic_reference_fit_v1", "deterministic_reference_fit_v2", "deterministic_reference_fit_v3"]
                    .contains(provenance) &&
                 Set(referenceFacetsByCandidate.keys).isSubset(of: candidateIDs) &&
                 referenceFacetsByCandidate.values.allSatisfy({
                     !$0.isEmpty && (provenance != "deterministic_reference_fit_v1" || !$0.contains(.shadowColour))
                 })) else {
            throw PersistenceError.invalid("Reference facets must identify a fitted candidate")
        }
        let values = try proposalCandidateValues(candidates, referenceFacetsByCandidate: referenceFacetsByCandidate)
        return try publishCandidates(projectID: projectID, expectedRevision: expectedRevision, clipID: clipID,
            baseGradeID: baseGradeID, commandID: commandID, provenance: provenance, candidatePayload: values,
            referenceFacetsByCandidate: referenceFacetsByCandidate) { _, base in
                guard candidates.allSatisfy({
                    $0.recipe.localLayers == base.localLayers && $0.recipe.appearanceLocks == base.appearanceLocks
                }) else {
                    throw PersistenceError.invalid("Spatial candidate edits require an authorized reviewed region.")
                }
                return candidates
            }
    }

    private func proposalCandidateValues(_ candidates: [ProposedGrade],
                                         referenceFacetsByCandidate: [UUID: Set<ReferenceFacet>]) throws -> [WireValue] {
        try candidates.map { candidate in
            try Self.validateID(candidate.id)
            var fields: [String: WireValue] = try ["id": .uuid(candidate.id), "recipe": WireValue.encode(candidate.recipe),
                                                   "label": .string(Self.validatedName(candidate.label, max: 120))]
            if let facets = referenceFacetsByCandidate[candidate.id] {
                fields["reference_facets"] = .array(facets.map(\.rawValue).sorted().map(WireValue.string))
            }
            return .object(fields)
        }
    }

    func publishCandidates(projectID: UUID, expectedRevision: Int64, clipID: UUID, baseGradeID: UUID,
                           commandID: UUID, provenance: String, candidatePayload: [WireValue],
                           contextID pinnedContextID: UUID? = nil, contextFields: [String: WireValue] = [:],
                           referenceFacetsByCandidate: [UUID: Set<ReferenceFacet>] = [:],
                           compile: (ClipRecord, RecipeV1) throws -> [ProposedGrade]) throws -> CommandReceipt {
        let provenance = try Self.validatedName(provenance, max: 120)
        var payload: [String: WireValue] = ["clip_instance_id": .uuid(clipID), "base_grade_version_id": .uuid(baseGradeID),
                                            "planner": .string(provenance), "candidates": .array(candidatePayload)]
        if let pinnedContextID {
            payload["context_id"] = .uuid(pinnedContextID)
            payload["planning_context"] = .object(contextFields)
        }
        return try mutation(commandID: commandID, type: "MaterializeProposalCandidates", projectID: projectID,
                            expectedRevision: expectedRevision, payload: payload) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            let clip = try requireClip(clipID, projectID: projectID, baseGradeID: baseGradeID)
            let candidates = try compile(clip, recipe(gradeID: baseGradeID))
            let values = try proposalCandidateValues(candidates, referenceFacetsByCandidate: referenceFacetsByCandidate)
            let contextID = pinnedContextID ?? Self.newID()
            let bindings: [String: WireValue] = [
                "schema_version": "1.0.0", "context_id": .uuid(contextID),
                "project_id": .uuid(projectID), "project_revision": .string(String(project.revision)),
                "clip_instance_id": .uuid(clipID), "source_asset_id": .uuid(clip.sourceAssetID),
                "clip_mapping_version_id": .uuid(clip.mappingID), "base_grade_version_id": .uuid(baseGradeID),
                "theme_id": .uuid(project.themeID), "theme_version_id": .uuid(project.themeVersionID),
                "reference_selection_version_id": .uuid(project.activeReferenceSelectionID)
            ]
            let context = try registerJSON(bindings.merging(contextFields) { binding, _ in binding },
                                           role: "planner_context", at: now)
            try db.execute("""
                INSERT INTO planner_contexts(id,project_id,project_revision,base_grade_version_id,theme_id,theme_version_id,
                    manifest_sha256,created_at) VALUES(?,?,?,?,?,?,?,?)
                """, [.uuid(contextID), .uuid(projectID), .int(project.revision), .uuid(baseGradeID), .uuid(project.themeID),
                      .uuid(project.themeVersionID), .text(context), .text(now)])
            let proposalID = commandID
            let proposal = try registerJSON([
                "schema_version": "1.0.0", "proposal_id": .uuid(proposalID), "context_id": .uuid(contextID),
                "candidates": .array(values), "planner": .string(provenance)
            ] as [String: WireValue], role: "grade_proposal", at: now)
            try edge(proposal, context, role: "planner_context")
            try db.execute("INSERT INTO grade_proposals(id,context_id,project_id,manifest_sha256,created_at) VALUES(?,?,?,?,?)",
                           [.uuid(proposalID), .uuid(contextID), .uuid(projectID), .text(proposal), .text(now)])
            var result: [String: UUID] = [:]
            for candidate in candidates {
                try requireSourceBinding(candidate.recipe, clip: clip)
                let gradeID = Self.newID()
                try insertGrade(id: gradeID, parentID: baseGradeID, mappingID: clip.mappingID, project: project, recipe: candidate.recipe,
                                provenance: provenance, label: Self.validatedName(candidate.label, max: 120), now: now,
                                referenceFacets: referenceFacetsByCandidate[candidate.id])
                try db.execute("INSERT INTO proposal_candidates(proposal_id,candidate_id,grade_version_id) VALUES(?,?,?)",
                               [.uuid(proposalID), .uuid(candidate.id), .uuid(gradeID)])
                result[candidate.id.uuidString.lowercased()] = gradeID
            }
            return Mutation(bindings: ["clip": clipID, "proposal": proposalID, "context": contextID], candidates: result)
        }
    }

    public func applyCandidate(projectID: UUID, expectedRevision: Int64, clipID: UUID, baseGradeID: UUID, gradeID: UUID,
                               commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try mutation(commandID: commandID, type: "ApplyGradeProposal", projectID: projectID, expectedRevision: expectedRevision,
                     payload: ["clip_instance_id": .uuid(clipID), "base_grade_version_id": .uuid(baseGradeID),
                               "grade_version_id": .uuid(gradeID)]) { project, _ in
            guard let project else { throw PersistenceError.missing("Project") }
            let clip = try requireClip(clipID, projectID: projectID, baseGradeID: baseGradeID)
            let context = try required("""
                SELECT p.*,c.candidate_id FROM proposal_candidates c JOIN grade_proposals g ON g.id=c.proposal_id
                JOIN planner_contexts p ON p.id=g.context_id WHERE c.grade_version_id=? AND p.project_id=?
                """, [.uuid(gradeID), .uuid(projectID)], label: "Materialized candidate")
            guard try context.int("project_revision") == project.revision,
                  context["base_grade_version_id"].id == baseGradeID,
                  context["theme_id"].id == project.themeID, context["theme_version_id"].id == project.themeVersionID else {
                throw PersistenceError.conflict("E_STALE_CONTEXT")
            }
            try setWorking(gradeID, clip: clip)
            let payload: [String: WireValue] = ["schema_version": "1.0.0", "kind": "candidate_selected",
                "candidate_id": .uuid(try context.id("candidate_id")), "grade_version_id": .uuid(gradeID), "reason_text": .null]
            let manifest = try jsonArtifact(context.text("manifest_sha256"))
            let region: (id: UUID, range: RationalRange)?
            if manifest.objectValue?["requested_scope"]?.stringValue == FeedbackScope.region.rawValue {
                guard let target = manifest.objectValue?["allowed_targets"]?.arrayValue?.first?.objectValue,
                      let id = target["region_id"]?.uuidValue, let range = target["source_range"] else {
                    throw PersistenceError.corrupt("Region proposal is missing its frozen target")
                }
                region = try (id, CanonicalJSON.decode(RationalRange.self, from: CanonicalJSON.encode(range)))
            } else {
                region = nil
            }
            let feedback = try insertFeedback(kind: "candidate_selected", scope: region == nil ? .shot : .region,
                project: project, clipID: clipID, gradeID: gradeID, payload: payload, now: Self.timestamp(), region: region)
            return Mutation(bindings: ["clip": clipID, "grade": gradeID, "previous_grade": baseGradeID, "feedback": feedback],
                            semantic: true)
        }
    }

    public func recordComparison(projectID: UUID, expectedRevision: Int64, clipID: UUID, leftGradeID: UUID,
                                 rightGradeID: UUID, choice: ComparisonChoice, scope: FeedbackScope = .shot,
                                 reason: String? = nil, presentationOrderSeed: Int64 = 1729,
                                 commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        guard leftGradeID != rightGradeID, scope != .region, (reason?.utf8.count ?? 0) <= 8192 else {
            throw PersistenceError.invalid("Comparison requires two grades, a still scope and a concise reason")
        }
        let request: [String: WireValue] = [
            "schema_version": "1.0.0", "kind": "pairwise_judgment",
            "left_grade_version_id": .uuid(leftGradeID), "right_grade_version_id": .uuid(rightGradeID),
            "choice": .string(choice.rawValue), "reason_text": .text(reason), "comparison_domain": "whole_frame",
            "presentation_order_seed": .int(presentationOrderSeed)
        ]
        return try mutation(commandID: commandID, type: "RecordFeedback", projectID: projectID, expectedRevision: expectedRevision,
                            payload: ["clip_instance_id": .uuid(clipID), "scope": .string(scope.rawValue), "feedback": .object(request)]) {
            project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            _ = try requireClip(clipID, projectID: projectID)
            let left = try grade(id: leftGradeID)
            let right = try grade(id: rightGradeID)
            guard left.clipID == clipID, right.clipID == clipID, left.sourceAssetID == right.sourceAssetID,
                  left.mappingID == right.mappingID, left.themeID == project.themeID, right.themeID == project.themeID,
                  try recipe(gradeID: leftGradeID).outputProfileID == recipe(gradeID: rightGradeID).outputProfileID else {
                throw PersistenceError.invalid("Candidates must share an occurrence, mapping, output profile and theme")
            }
            let fingerprint: String
            if left.technicalFingerprint == right.technicalFingerprint {
                fingerprint = left.technicalFingerprint
            } else {
                fingerprint = ContentDigest.sha256(try CanonicalJSON.encode([left.technicalFingerprint, right.technicalFingerprint]))
            }
            var payload = request
            payload["technical_fingerprint"] = .string(fingerprint)
            payload["source_range"] = try WireValue.encode(clipSourceRange(clipID: clipID))
            let id = try insertFeedback(kind: "pairwise_judgment", scope: scope, project: project,
                                        clipID: clipID, gradeID: nil, payload: payload, now: now)
            try db.execute("""
                INSERT INTO comparisons(feedback_event_id,left_grade_version_id,right_grade_version_id,choice,
                    comparison_domain,technical_fingerprint,presentation_order_seed) VALUES(?,?,?,?,'whole_frame',?,?)
                """, [.uuid(id), .uuid(leftGradeID), .uuid(rightGradeID), .text(choice.rawValue),
                      .text(fingerprint), .int(presentationOrderSeed)])
            return Mutation(bindings: ["clip": clipID, "feedback": id])
        }
    }
}
