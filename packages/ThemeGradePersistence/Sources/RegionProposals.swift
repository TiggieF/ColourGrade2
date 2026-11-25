import Foundation
import ThemeGradeContracts

public struct FrozenRegionPlanning: Sendable {
    public let projectID: UUID
    public let projectRevision: Int64
    public let clipID: UUID
    public let mappingID: UUID
    public let baseGradeID: UUID
    public let baseRecipeDigest: String
    public let contextID: UUID
    public let proposalID: UUID
    public let candidateIDs: [UUID]
    public let target: RegionPlanningTarget
    public let userFeedbackID: UUID?
    fileprivate let lockID: UUID?
}

extension ProjectCoordinator {
    public func reviewedRegionPlanningOptions(projectID: UUID, frame: ManualMaskFrame) throws -> RegionTargetClarification {
        try locked {
            let tracked = try trackedMasks(projectID: projectID, frame: frame).filter {
                $0.bundle.reviewState == .approved && $0.sample(at: frame)?.visibility == .visible
            }
            let manual = try manualMasks(projectID: projectID, frame: frame).filter { $0.reviewState == .approved }
            // Tracked reviews arrive newest first. Prefer an approved tracked span over a single-frame anchor.
            var seen = Set<UUID>()
            let options = (tracked.map {
                RegionPlanningOption(id: $0.regionID, label: $0.label, maskRevisionDigest: $0.manifestDigest,
                                     sourceRange: $0.sourceRange)
            } + manual.map {
                RegionPlanningOption(id: $0.id, label: $0.label, maskRevisionDigest: $0.manifestDigest,
                                     sourceRange: $0.sourceRange)
            }).filter { seen.insert($0.id).inserted }
            return RegionTargetClarification(options: options)
        }
    }

    public func regionPlanningScope(projectID: UUID, expectedRevision: Int64, clipID: UUID, baseGradeID: UUID,
                                    maskRevisionDigest: String, sourceRange: RationalRange,
                                    allowAppearanceLock: Bool = false, userFeedbackID: UUID? = nil) throws -> FrozenRegionPlanning {
        try locked {
            try db.transaction {
                let project = try project(id: projectID)
                guard project.revision == expectedRevision else {
                    throw PersistenceError.stale(expected: expectedRevision, actual: project.revision)
                }
                let clip = try requireClip(clipID, projectID: projectID, baseGradeID: baseGradeID)
                let base = try grade(id: baseGradeID)
                let recipe = try recipe(gradeID: baseGradeID)
                let mask = try authenticatedRegionMask(clip: clip, digest: maskRevisionDigest, range: sourceRange)
                if let userFeedbackID {
                    let feedback = try required("""
                        SELECT start_ticks,end_ticks,timescale FROM feedback_events
                        WHERE id=? AND kind='user_utterance' AND scope='region' AND project_id=?
                          AND clip_instance_id=? AND region_id=? AND grade_version_id=? AND theme_version_id=?
                        """, [.uuid(userFeedbackID), .uuid(projectID), .uuid(clipID), .uuid(mask.regionID),
                              .uuid(baseGradeID), .uuid(project.themeVersionID)], label: "Region planning instruction")
                    let indexed = try Self.indexedRange(sourceRange)
                    guard try feedback.int("start_ticks") == indexed.start, try feedback.int("end_ticks") == indexed.end,
                          try feedback.int("timescale") == indexed.scale else {
                        throw PersistenceError.conflict("E_STALE_CONTEXT")
                    }
                }
                let editable = recipe.localLayers.filter {
                    $0.maskTrackID == mask.trackID && $0.maskRevisionDigest == maskRevisionDigest
                        && sourceRange.start <= $0.sourceRange.start && $0.sourceRange.end <= sourceRange.end
                }.map(\.id)
                let newLayerID = recipe.localLayers.count < 8 ? Self.newID() : nil
                let lockID = allowAppearanceLock && recipe.appearanceLocks.count < 4 ? Self.newID() : nil
                let target = try RegionPlanningTarget(regionID: mask.regionID, label: mask.label, maskTrackID: mask.trackID,
                    maskRevisionDigest: maskRevisionDigest, sourceRange: sourceRange, editableLayerIDs: editable,
                    newLayerID: newLayerID, baselineGradeVersionID: lockID.map { _ in baseGradeID })
                return FrozenRegionPlanning(projectID: projectID, projectRevision: expectedRevision, clipID: clipID,
                    mappingID: clip.mappingID, baseGradeID: baseGradeID, baseRecipeDigest: base.recipeDigest,
                    contextID: Self.newID(), proposalID: Self.newID(), candidateIDs: (0..<3).map { _ in Self.newID() },
                    target: target, userFeedbackID: userFeedbackID, lockID: lockID)
            }
        }
    }

    public func materializeRegionCandidates(scope: FrozenRegionPlanning, candidates: [RegionPlannerCandidate],
                                            provenance: String) throws -> CommandReceipt {
        guard (1...3).contains(candidates.count), Set(candidates.map(\.id)).count == candidates.count,
              candidates.allSatisfy({ scope.candidateIDs.contains($0.id) && (1...32).contains($0.edits.count) }) else {
            throw PersistenceError.invalid("A region proposal must use its reserved candidates and edit budget.")
        }
        let context: [String: WireValue] = try [
            "requested_scope": .string(FeedbackScope.region.rawValue), "allowed_targets": .array([WireValue.encode(scope.target.wire())]),
            "source_range": WireValue.encode(scope.target.sourceRange), "base_recipe_sha256": .string(scope.baseRecipeDigest),
            "user_feedback_id": .uuid(scope.userFeedbackID)
        ]
        let edits: [WireValue] = try candidates.map { candidate in
            for edit in candidate.edits { try scope.target.validate(edit) }
            return .object(["id": .uuid(candidate.id), "label": .string(try Self.validatedName(candidate.label, max: 80)),
                     "edits": .array(try candidate.edits.map { try WireValue.encode($0.wire()) })])
        }
        return try publishCandidates(projectID: scope.projectID, expectedRevision: scope.projectRevision, clipID: scope.clipID,
            baseGradeID: scope.baseGradeID, commandID: scope.proposalID, provenance: provenance, candidatePayload: edits,
            contextID: scope.contextID, contextFields: context) { clip, base in
                let storedDigest = try grade(id: scope.baseGradeID).recipeDigest
                guard clip.mappingID == scope.mappingID, storedDigest == scope.baseRecipeDigest else {
                    throw PersistenceError.conflict("E_STALE_CONTEXT")
                }
                let mask = try authenticatedRegionMask(clip: clip, digest: scope.target.maskRevisionDigest,
                                                       range: scope.target.sourceRange)
                guard mask.trackID == scope.target.maskTrackID, mask.regionID == scope.target.regionID else {
                    throw PersistenceError.conflict("E_STALE_CONTEXT")
                }
                return try candidates.map { candidate in
                    let recipe = try compileRegionCandidate(candidate, against: base, scope: scope, clip: clip)
                    return ProposedGrade(id: candidate.id, recipe: recipe, label: candidate.label)
                }
            }
    }

    private func compileRegionCandidate(_ candidate: RegionPlannerCandidate, against base: RecipeV1,
                                        scope: FrozenRegionPlanning, clip: ClipRecord) throws -> RecipeV1 {
        var recipe = base
        for edit in candidate.edits {
            switch edit {
            case let .setLocalParameter(id, parameter, value):
                guard let index = recipe.localLayers.firstIndex(where: { $0.id == id }) else {
                    throw PersistenceError.invalid("The proposed layer is outside the selected reviewed region.")
                }
                try parameter.set(value, on: &recipe.localLayers[index].ops)
                recipe.localLayers[index].keyframes = try recipe.localLayers[index].keyframes.map { keyframe in
                    var ops = keyframe.ops
                    try parameter.set(value, on: &ops)
                    return GradeKeyframe(sourceTime: keyframe.sourceTime, ops: ops, interpolation: keyframe.interpolation)
                }
            case let .setLocalOpacity(id, opacity):
                guard let index = recipe.localLayers.firstIndex(where: { $0.id == id }) else {
                    throw PersistenceError.invalid("The proposed layer is outside the selected reviewed region.")
                }
                recipe.localLayers[index].opacity = opacity
            case let .addLocalLayer(id, track, digest, range, opacity, ops):
                _ = try authenticatedRegionMask(clip: clip, digest: digest, range: range)
                recipe.localLayers.append(LocalLayerV1(id: id, maskTrackID: track, maskRevisionDigest: digest,
                                                      sourceRange: range, opacity: opacity, ops: ops))
            case let .requestAppearanceLock(track, digest, range, baseline):
                guard let id = scope.lockID else { throw PersistenceError.invalid("Appearance lock was outside this request.") }
                _ = try authenticatedRegionMask(clip: clip, digest: digest, range: range)
                let lock = AppearanceLockV1(id: id, maskTrackID: track, maskRevisionDigest: digest, sourceRange: range,
                                            baselineGradeVersionID: baseline, baselineRecipeDigest: scope.baseRecipeDigest)
                recipe.appearanceLocks.append(lock)
            }
        }
        guard recipe != base else { throw PersistenceError.invalid("The region candidate did not change the grade.") }
        return recipe
    }
}
