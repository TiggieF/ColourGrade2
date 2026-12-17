import Foundation
import ThemeGradeContracts
import ThemeGradeMasks

/// A saved part of a photo: the reviewed coverage a grade layer points to, and how it was made (N18).
public struct SavedPhotoArea: Sendable, Equatable {
    public let maskTrackID: UUID
    public let maskRevisionDigest: String
    public let sourceRange: RationalRange
    public let label: String
    /// Nil for a box saved by another tool, or an area made by a newer version. It can be graded but not moved.
    public let area: PhotoArea?
    public let plane: MaskPlane
}

extension ProjectCoordinator {
    /// Saves an area of a still photo and records its review, because the person chose it and sees it on the photo.
    /// The grade changes only when a recipe that uses it is saved.
    public func savePhotoArea(projectID: UUID, expectedRevision: Int64, clipID: UUID, label: String,
                              area: PhotoArea, plane: MaskPlane) throws -> SavedPhotoArea {
        guard area.isValid else { throw MaskRasterError.invalidShape }
        let frame = try stillMaskFrame(clipID: clipID)
        let range = try clipSourceRange(clipID: clipID)
        let viewport = MaskViewRect(x: 0, y: 0, width: Double(frame.orientedWidth), height: Double(frame.orientedHeight))
        let drawn = try saveMask(projectID: projectID, expectedRevision: expectedRevision, frame: frame, label: label,
                                 plane: { _ in plane }, viewport: viewport, featherRadius: 0, correction: nil,
                                 previewSourceURL: nil, area: area, commandID: UUIDv7.make())
        guard let region = drawn.regionID, let revision = drawn.afterRevision, let proposed = drawn.maskRevisionID else {
            throw PersistenceError.corrupt("The saved area has no identity")
        }
        let reviewed = try reviewMaskRevision(projectID: projectID, expectedRevision: revision, frame: frame, regionID: region,
                                              priorManifestDigest: maskManifest(proposed), sourceRange: range)
        guard let approved = reviewed.maskRevisionID else { throw PersistenceError.corrupt("The saved area has no review") }
        let digest = try maskManifest(approved)
        guard let saved = try photoArea(clipID: clipID, maskRevisionDigest: digest) else {
            throw PersistenceError.corrupt("The saved area can't be read")
        }
        return saved
    }

    /// Reads the reviewed area of a still photo that a layer or a protected region points to.
    public func photoArea(clipID: UUID, maskRevisionDigest digest: String) throws -> SavedPhotoArea? {
        try locked {
            guard let row = try db.query(Self.maskRevisionRows + "WHERE g.clip_instance_id=? AND r.manifest_sha256=?",
                                         [.uuid(clipID), .text(digest)]).first else { return nil }
            let bundle = try maskBundle(row)
            guard bundle.creationMethod == .manual, bundle.reviewState == .approved, let sample = bundle.samples.first else { return nil }
            let planes = try bundle.loadPlanes(for: sample.frame, forFinalExport: true, read: artifact)
            let described = try jsonArtifact(bundle.adapterConfigDigest).objectValue?["area"]
            let area = described.flatMap { try? CanonicalJSON.decode(PhotoArea.self, from: CanonicalJSON.encode($0)) }
            return try SavedPhotoArea(maskTrackID: bundle.maskTrackID, maskRevisionDigest: digest, sourceRange: maskRange(row),
                                      label: row.text("label"), area: area, plane: planes.coverage)
        }
    }

    private func maskManifest(_ revisionID: UUID) throws -> String {
        try locked {
            try required("SELECT manifest_sha256 FROM mask_revisions WHERE id=?", [.uuid(revisionID)], label: "Mask revision")
                .text("manifest_sha256")
        }
    }
}
