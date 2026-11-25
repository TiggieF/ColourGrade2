import Foundation

extension ProjectCoordinator {
    public func clipMappingDigest(clipID: UUID, mappingID: UUID) throws -> String {
        try locked {
            try required("SELECT mapping_sha256 FROM clip_mapping_versions WHERE id=? AND clip_instance_id=?",
                         [.uuid(mappingID), .uuid(clipID)], label: "Clip mapping").text("mapping_sha256")
        }
    }
}
