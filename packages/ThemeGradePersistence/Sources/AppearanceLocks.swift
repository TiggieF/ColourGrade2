import Foundation
import ThemeGradeContracts

public enum AppearanceLockError: LocalizedError, Equatable, Sendable {
    case invalidBaseline
    case cycle
    case resourceLimit(String)
    case protectedLock(UUID)
    case overlap(first: UUID, firstRange: RationalRange, second: UUID, secondRange: RationalRange)
    case localChange(layer: UUID, lock: UUID, sourceRange: RationalRange)

    public var errorDescription: String? {
        switch self {
        case .invalidBaseline:
            "E_SCHEMA: An appearance lock must pin a matching immutable ancestor grade."
        case .cycle:
            "E_SCHEMA: Appearance-lock ancestry contains a cycle."
        case let .resourceLimit(reason):
            "E_RESOURCE_LIMIT: " + reason
        case let .protectedLock(id):
            "E_LOCK_CONFLICT: Use Unlock Appearance to remove lock \(id.uuidString.lowercased())."
        case let .overlap(first, firstRange, second, secondRange):
            "E_LOCK_CONFLICT: Appearance locks \(first.uuidString.lowercased()) \(Self.describe(firstRange)) and \(second.uuidString.lowercased()) \(Self.describe(secondRange)) overlap."
        case let .localChange(layer, lock, sourceRange):
            "E_LOCK_CONFLICT: Local layer \(layer.uuidString.lowercased()) overlaps appearance lock \(lock.uuidString.lowercased()) \(Self.describe(sourceRange)). Edit the area outside the lock or unlock it."
        }
    }

    private static func describe(_ range: RationalRange) -> String {
        "[\(range.start.ticks)/\(range.start.timescale), \(range.end.ticks)/\(range.end.timescale))"
    }
}

struct GradeRecipeClosure {
    struct Node {
        let gradeID: UUID
        let recipe: RecipeV1
    }

    let rootDigest: String
    let nodes: [String: Node]
}

extension ProjectCoordinator {
    public func pinAppearance(projectID: UUID, expectedRevision: Int64, clipID: UUID, baseGradeID: UUID,
                              maskTrackID: UUID, maskRevisionDigest: String, sourceRange: RationalRange,
                              baselineGradeVersionID: UUID? = nil, commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let baselineID = baselineGradeVersionID ?? baseGradeID
        return try mutation(commandID: commandID, type: "PinAppearance", projectID: projectID,
                            expectedRevision: expectedRevision, payload: [
                                "clip_instance_id": .uuid(clipID), "base_grade_version_id": .uuid(baseGradeID),
                                "mask_track_id": .uuid(maskTrackID), "mask_revision_digest": .string(maskRevisionDigest),
                                "source_range": WireValue.encode(sourceRange), "baseline_grade_version_id": .uuid(baselineID)
                            ]) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            let clip = try requireClip(clipID, projectID: projectID, baseGradeID: baseGradeID)
            let baseline = try grade(id: baselineID)
            let lock = AppearanceLockV1(id: Self.newID(), maskTrackID: maskTrackID, maskRevisionDigest: maskRevisionDigest,
                sourceRange: sourceRange, baselineGradeVersionID: baselineID, baselineRecipeDigest: baseline.recipeDigest)
            var recipe = try recipe(gradeID: baseGradeID)
            recipe.appearanceLocks.append(lock)
            let next = Self.newID()
            try insertGrade(id: next, parentID: baseGradeID, mappingID: clip.mappingID, project: project,
                            recipe: recipe, provenance: "appearance_lock", label: "Keep region unchanged", now: now)
            try setWorking(next, clip: clip)
            return Mutation(bindings: ["clip": clipID, "grade": next, "previous_grade": baseGradeID,
                                       "appearance_lock": lock.id], semantic: true)
        }
    }

    public func unlockAppearance(projectID: UUID, expectedRevision: Int64, clipID: UUID, baseGradeID: UUID,
                                 lockIDs: [UUID], commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let requested = Set(lockIDs)
        guard !requested.isEmpty, requested.count == lockIDs.count, requested.count <= 4 else {
            throw PersistenceError.invalid("Select one to four distinct appearance locks to unlock")
        }
        for id in requested { try Self.validateID(id) }
        let order = requested.sorted { $0.uuidString < $1.uuidString }
        return try mutation(commandID: commandID, type: "UnlockAppearance", projectID: projectID,
                            expectedRevision: expectedRevision, payload: unlockPayload(clipID: clipID,
                                baseGradeID: baseGradeID, orderedIDs: order)) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            let clip = try requireClip(clipID, projectID: projectID, baseGradeID: baseGradeID)
            var recipe = try recipe(gradeID: baseGradeID)
            guard requested.isSubset(of: Set(recipe.appearanceLocks.map(\.id))) else {
                throw PersistenceError.invalid("Unlock must target an appearance lock on the working grade")
            }
            recipe.appearanceLocks.removeAll { requested.contains($0.id) }
            let next = Self.newID()
            try insertGrade(id: next, parentID: baseGradeID, mappingID: clip.mappingID, project: project,
                            recipe: recipe, provenance: "appearance_unlock", label: "Unlock appearance", now: now,
                            unlocking: requested)
            try setWorking(next, clip: clip)
            return Mutation(bindings: ["clip": clipID, "grade": next, "previous_grade": baseGradeID], semantic: true)
        }
    }

    private func unlockPayload(clipID: UUID, baseGradeID: UUID, orderedIDs: [UUID]) -> [String: WireValue] {
        ["clip_instance_id": .uuid(clipID), "base_grade_version_id": .uuid(baseGradeID),
         "lock_ids": .array(orderedIDs.map { .uuid($0) })]
    }

    func savedUnlockEvent(_ record: GradeRecord, recipe: RecipeV1, previous: RecipeV1) throws -> UUID {
        let existing = Set(recipe.appearanceLocks.map(\.id))
        let removed = Set(previous.appearanceLocks.map(\.id)).subtracting(existing)
        try validateLockTransition(recipe, previous: previous, unlocking: removed)
        var expected = previous
        expected.appearanceLocks.removeAll { removed.contains($0.id) }
        guard let parentID = record.parentID, !removed.isEmpty, expected == recipe else {
            throw PersistenceError.corrupt("Unlock Appearance must only remove selected locks from its parent grade")
        }
        let asset = try asset(id: record.sourceAssetID)
        let projectID = try gradeOccurrenceProject(clipID: record.clipID, asset: asset)
        let rows = try db.query("""
            SELECT id,project_revision,payload_sha256 FROM project_events
            WHERE project_id=? AND event_type='UnlockAppearance' AND created_at=? AND semantic_change=1
            """, [.uuid(projectID), .text(record.createdAt)])
        let ordered = removed.sorted { $0.uuidString < $1.uuidString }
        let payload = unlockPayload(clipID: record.clipID, baseGradeID: parentID, orderedIDs: ordered)
        for row in rows {
            let receipt = try CanonicalJSON.decode(CommandReceipt.self, from: artifact(digest: row.text("payload_sha256")))
            let revision = try row.int("project_revision")
            guard revision > 0, receipt.projectID == projectID, receipt.clipID == record.clipID,
                  receipt.gradeID == record.id, receipt.bindings["previous_grade"] == parentID,
                  receipt.beforeRevision == revision - 1, receipt.afterRevision == revision,
                  receipt.committedAt == record.createdAt else { continue }
            let request: [String: WireValue] = [
                "schema_version": "1.0.0", "command_id": .uuid(receipt.commandID), "command_type": "UnlockAppearance",
                "project_id": .uuid(projectID), "expected_project_revision": .string(String(revision - 1)),
                "payload": .object(payload)
            ]
            if try ContentDigest.sha256(CanonicalJSON.encode(request)) == receipt.commandDigest {
                return try row.id("id")
            }
        }
        throw PersistenceError.corrupt("Saved appearance unlock is missing its exact native command event")
    }

    func validateLockTransition(_ recipe: RecipeV1, previous: RecipeV1, unlocking: Set<UUID>) throws {
        for lock in previous.appearanceLocks where !unlocking.contains(lock.id) {
            guard recipe.appearanceLocks.contains(lock) else { throw AppearanceLockError.protectedLock(lock.id) }
        }
        guard unlocking.isDisjoint(with: recipe.appearanceLocks.map(\.id)) else {
            throw PersistenceError.invalid("An explicitly unlocked lock cannot remain on the new grade")
        }
    }

    func gradeRecipeClosure(rootID: UUID, parentID: UUID?, mappingID: UUID, rootRecipe: RecipeV1,
                            recipeDigest: String, asset: AssetRecord) throws -> GradeRecipeClosure {
        let root = GradeRecipeClosure.Node(gradeID: rootID, recipe: rootRecipe)
        var nodes = [recipeDigest: root]
        var deps = [(id: rootID, digest: recipeDigest)]
        var grades: [UUID: SQLRow] = [:]
        var distance = [rootID: 0]

        // Strict parent-chain ancestry makes every lock edge point backward in topological order.
        // Walk the chain once and reject a corrupted cycle before counting the reachable recipes.
        if !rootRecipe.appearanceLocks.isEmpty {
            var next = parentID
            while let id = next {
                guard distance[id] == nil else { throw AppearanceLockError.cycle }
                let row = try required("SELECT * FROM grade_versions WHERE id=?", [.uuid(id)], label: "Ancestor grade")
                guard row["clip_instance_id"].id == rootRecipe.clipInstanceID else { throw AppearanceLockError.invalidBaseline }
                grades[id] = row
                distance[id] = distance.count
                next = row["parent_id"].id
            }
        }

        var visited: Set<UUID> = [rootID]
        var cursor = 0
        while cursor < deps.count {
            let current = deps[cursor]
            guard let recipe = nodes[current.digest]?.recipe, let rank = distance[current.id] else {
                throw AppearanceLockError.invalidBaseline
            }
            for lock in recipe.appearanceLocks {
                let id = lock.baselineGradeVersionID
                guard let row = grades[id], let ancestorRank = distance[id], ancestorRank > rank,
                      row["source_asset_id"].id == asset.id, row["clip_mapping_version_id"].id == mappingID,
                      row["engine_version"].string == RecipeV1.engineVersion,
                      row["recipe_sha256"].string == lock.baselineRecipeDigest else {
                    throw AppearanceLockError.invalidBaseline
                }
                if current.digest == lock.baselineRecipeDigest { throw AppearanceLockError.cycle }
                if nodes[lock.baselineRecipeDigest] == nil {
                    let baseline = try readRecipe(digest: lock.baselineRecipeDigest)
                    guard baseline.clipInstanceID == rootRecipe.clipInstanceID, baseline.sourceAssetID == asset.id,
                          baseline.inputProfileID == rootRecipe.inputProfileID,
                          baseline.outputProfileID == rootRecipe.outputProfileID else {
                        throw AppearanceLockError.invalidBaseline
                    }
                    nodes[lock.baselineRecipeDigest] = .init(gradeID: id, recipe: baseline)
                }
                if visited.insert(id).inserted { deps.append((id, lock.baselineRecipeDigest)) }
            }
            cursor += 1
        }

        var depths: [UUID: Int] = [:]
        for current in deps.sorted(by: { distance[$0.id, default: 0] > distance[$1.id, default: 0] }) {
            let locks = nodes[current.digest]?.recipe.appearanceLocks ?? []
            let depth = locks.map { depths[$0.baselineGradeVersionID, default: 0] + 1 }.max() ?? 0
            guard depth <= 16 else { throw AppearanceLockError.resourceLimit("Appearance baseline depth exceeds 16.") }
            depths[current.id] = depth
        }
        guard nodes.count <= 128 else { throw AppearanceLockError.resourceLimit("The recipe closure exceeds 128 recipes.") }
        var keyframes = 0
        for node in nodes.values {
            keyframes += node.recipe.globalKeyframes.count
            for layer in node.recipe.localLayers { keyframes += layer.keyframes.count }
            guard keyframes <= 10_000 else {
                throw AppearanceLockError.resourceLimit("The recipe closure exceeds 10,000 control keyframes.")
            }
        }
        return GradeRecipeClosure(rootDigest: recipeDigest, nodes: nodes)
    }

    func requireGradeEdge(_ parent: String, _ child: String, role: String) throws {
        guard try !db.query("SELECT 1 FROM blob_edges WHERE parent_sha256=? AND child_sha256=? AND role=?",
                            [.text(parent), .text(child), .text(role)]).isEmpty else {
            throw PersistenceError.corrupt("The recipe is missing its \(role) dependency")
        }
    }
}
