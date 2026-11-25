import Foundation
import ThemeGradeContracts

extension ProjectCoordinator {
    public func addVideoOccurrence(
        projectID: UUID, expectedRevision: Int64, from sourceClipID: UUID,
        newClipID: UUID = UUIDv7.make(), commandID: UUID = UUIDv7.make()
    ) throws -> CommandReceipt {
        try Self.validateID(newClipID)
        return try mutation(commandID: commandID, type: "AddVideoOccurrence", projectID: projectID,
            expectedRevision: expectedRevision, payload: ["source_clip": .uuid(sourceClipID), "new_clip": .uuid(newClipID)]
        ) { project, now in
            guard let project else { throw PersistenceError.missing("Project") }
            let old = try requireClip(sourceClipID, projectID: projectID)
            let source = try asset(id: old.sourceAssetID)
            guard source.mediaKind == .video else { throw PersistenceError.invalid("Choose a video occurrence.") }
            let mappingRow = try required("SELECT * FROM clip_mapping_versions WHERE id=?", [.uuid(old.mappingID)], label: "Source mapping")
            let mappingID = Self.newID()
            let gradeID = Self.newID()
            try db.execute("INSERT INTO clip_instances(id,project_id,source_asset_id,created_at) VALUES(?,?,?,?)",
                           [.uuid(newClipID), .uuid(projectID), .uuid(source.id), .text(now)])
            try db.execute("""
                INSERT INTO clip_mapping_versions(id,clip_instance_id,source_start_ticks,source_end_ticks,source_timescale,mapping_sha256,created_at)
                VALUES(?,?,?,?,?,?,?)
                """, [
                    .uuid(mappingID), .uuid(newClipID), .int(try mappingRow.int("source_start_ticks")),
                    .int(try mappingRow.int("source_end_ticks")), .int(try mappingRow.int("source_timescale")),
                    .text(try mappingRow.text("mapping_sha256")), .text(now)
                ])
            let identity = RecipeV1(sourceAssetID: source.id, clipInstanceID: newClipID, inputProfileID: source.profile)
            try insertGrade(id: gradeID, parentID: nil, mappingID: mappingID, project: project, recipe: identity,
                            provenance: "occurrence_identity", label: "Original video", now: now)
            try db.execute("UPDATE clip_instances SET current_mapping_version_id=?,working_grade_version_id=? WHERE id=?",
                           [.uuid(mappingID), .uuid(gradeID), .uuid(newClipID)])
            return Mutation(bindings: ["clip": newClipID, "source_asset": source.id, "grade": gradeID], semantic: true)
        }
    }
}
