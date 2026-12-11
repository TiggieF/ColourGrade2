import Foundation
import ThemeGradeContracts

extension ProjectCoordinator {
    public func clipMappingDigest(clipID: UUID, mappingID: UUID) throws -> String {
        try locked {
            try required("SELECT mapping_sha256 FROM clip_mapping_versions WHERE id=? AND clip_instance_id=?",
                         [.uuid(mappingID), .uuid(clipID)], label: "Clip mapping").text("mapping_sha256")
        }
    }

    func verifyAppearanceExportSnapshot(_ snapshot: [String: JSONValue], projectID: UUID,
                                        snapshotDigest: String) throws {
        let bindings = snapshot["grade_bindings"]?.arrayValue ?? []
        for binding in bindings {
            guard let gradeID = binding["grade_version_id"]?.stringValue.flatMap(UUID.init(uuidString:)) else {
                throw PersistenceError.invalid("Export snapshot grade identity is missing")
            }
            let record = try grade(id: gradeID)
            let recipe = try readRecipe(digest: record.recipeDigest)
            guard !recipe.localLayers.isEmpty || !recipe.appearanceLocks.isEmpty else { continue }
            let label = recipe.appearanceLocks.isEmpty ? "Spatial export" : "Locked export"
            let occurrence = try requireClip(record.clipID, projectID: projectID, baseGradeID: gradeID)
            let source = try asset(id: record.sourceAssetID)
            let clipID = record.clipID.uuidString.lowercased()
            let assetID = source.id.uuidString.lowercased()
            let mappings = snapshot["timeline_mapping"]?.arrayValue?.filter { $0["clip_instance_id"]?.stringValue == clipID }
            let sources = snapshot["source_bindings"]?.arrayValue?.filter { $0["source_asset_id"]?.stringValue == assetID }
            guard binding["clip_instance_id"]?.stringValue == clipID,
                  binding["recipe_digest"]?.stringValue == record.recipeDigest, occurrence.mappingID == record.mappingID,
                  let mappings, mappings.count == 1, let mapping = mappings.first,
                  mapping["clip_mapping_version_id"]?.stringValue == record.mappingID.uuidString.lowercased(),
                  let mappingDigest = mapping["mapping_digest"]?.stringValue,
                  let sources, sources.count == 1, let sourceBinding = sources.first,
                  sourceBinding["source_digest"]?.stringValue == source.sha256,
                  sourceBinding["interpretation_digest"]?.stringValue == source.probeDigest,
                  sourceBinding["frame_index_digest"]?.stringValue == source.frameIndexDigest,
                  let dependencyValues = snapshot["dependency_digests"]?.arrayValue else {
                throw PersistenceError.invalid("\(label) must retain its exact grade, source and timeline mapping")
            }
            let mappingManifest = try CanonicalJSON.decode(JSONValue.self, from: artifact(digest: mappingDigest))
            guard let range = mappingManifest["source_range"],
                  mappingManifest["clip_mapping_digest"]?.stringValue == (try clipMappingDigest(clipID: occurrence.id, mappingID: occurrence.mappingID)) else {
                throw PersistenceError.invalid("\(label) is missing its exact indexed source range")
            }
            let sourceRange = try CanonicalJSON.decode(RationalRange.self, from: CanonicalJSON.encode(range))
            let plan = try freezeLocalGrade(gradeID: gradeID, sourceRange: sourceRange)
            let required = Set(plan.dependencyDigests + [record.recipeDigest, source.probeDigest, mappingDigest])
            guard required.isSubset(of: dependencyValues.compactMap(\.stringValue)) else {
                throw PersistenceError.invalid("\(label) is missing a frozen baseline or mask dependency")
            }
            for digest in required {
                try edge(snapshotDigest, digest, role: "export_appearance_dependency")
            }
        }
    }
}
