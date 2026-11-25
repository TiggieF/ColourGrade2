import Foundation
import ThemeGradeContracts

public struct RetainedProposal: Identifiable, Sendable {
    public let id: UUID
    public let baseGradeID: UUID
    public let revision: Int64
    public let provenance: String
    public let grades: [GradeRecord]
}

extension ProjectCoordinator {
    public func proposals(projectID: UUID, clipID: UUID) throws -> [RetainedProposal] {
        try locked {
            _ = try requireClip(clipID, projectID: projectID)
            let rows = try db.query("""
                SELECT p.id,p.created_at,c.base_grade_version_id,c.project_revision
                FROM grade_proposals p JOIN planner_contexts c ON c.id=p.context_id
                JOIN grade_versions b ON b.id=c.base_grade_version_id
                WHERE p.project_id=? AND b.clip_instance_id=?
                ORDER BY p.created_at DESC,p.id DESC LIMIT 100
                """, [.uuid(projectID), .uuid(clipID)])
            return try rows.compactMap { row in
                let id = try row.id("id")
                let grades = try db.query("SELECT grade_version_id FROM proposal_candidates WHERE proposal_id=? ORDER BY candidate_id",
                                          [.uuid(id)]).map { try grade(id: $0.id("grade_version_id")) }
                guard let first = grades.first else { return nil }
                return try RetainedProposal(id: id, baseGradeID: row.id("base_grade_version_id"),
                                            revision: row.int("project_revision"), provenance: first.provenance, grades: grades)
            }
        }
    }
}

public struct ProjectBatchGrade: Sendable {
    public let clipID: UUID
    public let expectedBaseID: UUID
    public let recipe: RecipeV1

    public init(clipID: UUID, expectedBaseID: UUID, recipe: RecipeV1) {
        self.clipID = clipID
        self.expectedBaseID = expectedBaseID
        self.recipe = recipe
    }
}

extension ProjectCoordinator {
    public func applyProjectBatch(
        projectID: UUID, expectedRevision: Int64, selections: [ProjectBatchGrade], commandID: UUID = UUIDv7.make()
    ) throws -> CommandReceipt {
        guard (1...64).contains(selections.count), Set(selections.map(\.clipID)).count == selections.count else {
            throw PersistenceError.invalid("Choose unique clip occurrences in the project.")
        }
        let payload: [WireValue] = try selections.map {
            .object(["clip_id": .uuid($0.clipID), "base_grade_id": .uuid($0.expectedBaseID), "recipe": try .encode($0.recipe)])
        }
        return try mutation(commandID: commandID, type: "ApplyProjectBatch", projectID: projectID,
                            expectedRevision: expectedRevision, payload: ["selections": .array(payload)]) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            for selection in selections {
                let clip = try requireClip(selection.clipID, projectID: projectID, baseGradeID: selection.expectedBaseID)
                try requireSourceBinding(selection.recipe, clip: clip)
                let id = Self.newID()
                try insertGrade(id: id, parentID: selection.expectedBaseID, mappingID: clip.mappingID,
                                project: project, recipe: selection.recipe, provenance: "explicit_project_batch",
                                label: "Project-scoped adjustment", now: now)
                try setWorking(id, clip: clip)
            }
            return Mutation(semantic: true)
        }
    }
}
