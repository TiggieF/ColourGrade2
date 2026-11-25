import Foundation
import ThemeGradeContracts
import ThemeGradeMasks

private struct MaskReviewScope {
    let projectID: UUID
    let clipID: UUID
    let mappingID: UUID
    let regionID: UUID

    var fields: [String: WireValue] {
        ["project_id": .uuid(projectID), "clip_instance_id": .uuid(clipID),
         "clip_mapping_version_id": .uuid(mappingID), "region_id": .uuid(regionID)]
    }
}

extension ProjectCoordinator {
    /// Records an explicit native approval of complete indexed samples in one occurrence.
    public func reviewMaskRevision(projectID: UUID, expectedRevision: Int64, frame: ManualMaskFrame,
                                   regionID: UUID, priorManifestDigest: String, sourceRange: RationalRange,
                                   previewSourceURL: URL? = nil, commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let scope = MaskReviewScope(projectID: projectID, clipID: frame.clipID, mappingID: frame.mappingID, regionID: regionID)
        let orientation = try maskOrientationBytes(orientation: frame.orientation, width: frame.orientedWidth,
                                                   height: frame.orientedHeight)
        var request = scope.fields
        request["prior_manifest_sha256"] = .string(priorManifestDigest)
        request["source_range"] = try WireValue.encode(sourceRange)
        request["source_asset_id"] = .uuid(frame.sourceAssetID)
        request["source_media_digest"] = .string(frame.sourceMediaDigest)
        request["frame_index_digest"] = .string(frame.frameIndexDigest)
        request["orientation_transform_digest"] = .string(ContentDigest.sha256(orientation))
        request["sample_index"] = .int(Int64(frame.sampleIndex))
        request["pts"] = try WireValue.encode(frame.pts)
        return try mutation(commandID: commandID, type: "MaskRevisionReviewed", projectID: projectID,
                            expectedRevision: expectedRevision, payload: request) { _, now in
            let asset = try validatedMaskOccurrence(projectID: projectID, frame: frame)
            let prior = try maskRevision(scope, manifestDigest: priorManifestDigest, containing: sourceRange, asset: asset)
            let frames = try exactMaskFrames(sourceRange, scope: scope, asset: asset)
            guard frames.first == MaskFrameIdentity(sampleIndex: frame.sampleIndex, pts: frame.pts) else {
                throw MaskBundleError.invalidReview
            }
            if prior.bundle.creationMethod == .manual {
                try validateManualMaskReview(prior.row, frame: frame, range: sourceRange, bundle: prior.bundle)
            }
            if let previewSourceURL {
                let fingerprint = try fingerprintFile(previewSourceURL)
                guard fingerprint.digest == asset.sha256, fingerprint.length == asset.byteLength else {
                    throw PersistenceError.conflict("The video changed after the mask preview was loaded.")
                }
            } else {
                _ = try sourceURL(assetID: asset.id)
            }

            let eventID = Self.newID()
            let revisionID = Self.newID()
            let approved = try prior.bundle.approving(frames, revisionID: revisionID, reviewEventID: eventID)
            try verifyMaskPlanes(approved)
            let approvedDigest = try register(approved.canonicalBytes(), mediaType: "application/json", role: "mask_bundle", at: now)
            try linkReviewedMask(approved, digest: approvedDigest, priorDigest: priorManifestDigest)
            let eventPayload = try maskReviewPayload(scope, eventID: eventID, priorDigest: priorManifestDigest,
                                                     approvedDigest: approvedDigest, sourceRange: sourceRange, createdAt: now)
            let eventDigest = try registerJSON(eventPayload, role: "mask_review_event", at: now)
            try edge(eventDigest, priorManifestDigest, role: "reviewed_mask_bundle")
            try edge(eventDigest, approvedDigest, role: "approved_mask_bundle")
            let span = try Self.indexedRange(sourceRange)
            try db.execute("""
                INSERT INTO mask_revisions(id,mask_track_id,manifest_sha256,start_ticks,end_ticks,timescale,created_at)
                VALUES(?,?,?,?,?,?,?)
                """, [.uuid(revisionID), .uuid(approved.maskTrackID), .text(approvedDigest),
                      .int(span.start), .int(span.end), .int(span.scale), .text(now)])
            return Mutation(bindings: ["clip": frame.clipID, "region": regionID, "mask_revision": revisionID,
                                       "mask_review_event": eventID], projectEvent: (eventID, eventDigest))
        }
    }

    /// Authenticates a frozen mask binding and its stored review before rendering. The exporter also verifies source file access.
    public func authenticateMaskForFinalExport(projectID: UUID, clipID: UUID, mappingID: UUID, regionID: UUID,
                                               manifestDigest: String, sourceBinding: MaskSourceBinding,
                                               sourceRange: RationalRange) throws -> MaskBundle {
        try locked {
            let scope = MaskReviewScope(projectID: projectID, clipID: clipID, mappingID: mappingID, regionID: regionID)
            let bundle = try authenticateMaskReview(scope, manifestDigest: manifestDigest, requestedRange: sourceRange,
                                                    expectedBinding: sourceBinding)
            try verifyMaskPlanes(bundle)
            return bundle
        }
    }

    func verifyMaskReviews(approvedDigests: Set<String>) throws {
        var remaining = approvedDigests
        for event in try db.query("SELECT * FROM project_events WHERE event_type='MaskRevisionReviewed'") {
            let digest = try event.text("payload_sha256")
            guard let fields = try jsonArtifact(digest).objectValue, let clipID = fields["clip_instance_id"]?.uuidValue,
                  let mappingID = fields["clip_mapping_version_id"]?.uuidValue, let regionID = fields["region_id"]?.uuidValue,
                  let approvedDigest = fields["approved_manifest_sha256"]?.stringValue,
                  remaining.remove(approvedDigest) != nil else {
                throw MaskBundleError.invalidReview
            }
            let scope = try MaskReviewScope(projectID: event.id("project_id"), clipID: clipID, mappingID: mappingID, regionID: regionID)
            let approved = try authenticateMaskReview(scope, manifestDigest: approvedDigest)
            guard try approved.samples.first?.provenance.reviewEventID == event.id("id") else {
                throw MaskBundleError.invalidReview
            }
            try verifyMaskPlanes(approved)
        }
        guard remaining.isEmpty else { throw MaskBundleError.reviewRequired }
    }

    private func authenticateMaskReview(_ scope: MaskReviewScope, manifestDigest: String,
                                        requestedRange: RationalRange? = nil,
                                        expectedBinding: MaskSourceBinding? = nil) throws -> MaskBundle {
        let clip = try requireClip(scope.clipID, projectID: scope.projectID)
        let asset = try asset(id: clip.sourceAssetID)
        let approved = try maskRevision(scope, manifestDigest: manifestDigest, containing: requestedRange, asset: asset)
        if let expectedBinding, approved.bundle.binding != expectedBinding { throw MaskBundleError.sourceMismatch }
        guard approved.bundle.reviewState == .approved,
              let eventID = approved.bundle.samples.first?.provenance.reviewEventID,
              let event = try db.query("""
                SELECT payload_sha256,created_at FROM project_events
                WHERE id=? AND project_id=? AND event_type='MaskRevisionReviewed' AND semantic_change=0
                """, [.uuid(eventID), .uuid(scope.projectID)]).first else { throw MaskBundleError.reviewRequired }
        let payloadBytes = try artifact(digest: event.text("payload_sha256"))
        let payload = try CanonicalJSON.decode([String: WireValue].self, from: payloadBytes)
        let createdAt = try event.text("created_at")
        guard let priorDigest = payload["prior_manifest_sha256"]?.stringValue, try approved.row.text("created_at") == createdAt,
              try CanonicalJSON.encode(maskReviewPayload(scope, eventID: eventID, priorDigest: priorDigest,
                  approvedDigest: manifestDigest, sourceRange: approved.range, createdAt: createdAt)) == payloadBytes else {
            throw MaskBundleError.invalidReview
        }
        let prior = try maskRevision(scope, manifestDigest: priorDigest, containing: approved.range, asset: asset)
        let frames = try exactMaskFrames(approved.range, scope: scope, asset: asset)
        let reconstructed = try prior.bundle.approving(frames, revisionID: approved.bundle.revisionID, reviewEventID: eventID)
        guard reconstructed == approved.bundle else { throw MaskBundleError.invalidReview }
        if prior.bundle.creationMethod == .manual, let anchor = frames.first {
            let binding = prior.bundle.binding
            let frame = ManualMaskFrame(clipID: scope.clipID, mappingID: scope.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: binding.sourceMediaDigest, frameIndexDigest: binding.frameIndexDigest,
                orientation: asset.orientation, orientedWidth: asset.width, orientedHeight: asset.height,
                sampleIndex: anchor.sampleIndex, pts: anchor.pts)
            try validateManualMaskReview(prior.row, frame: frame, range: approved.range, bundle: prior.bundle)
        }
        if let requestedRange, requestedRange != approved.range {
            guard frames.contains(where: { $0.pts == requestedRange.start }), requestedRange.end == approved.range.end
                || frames.contains(where: { $0.pts == requestedRange.end }) else { throw MaskBundleError.invalidReview }
        }
        return approved.bundle
    }

    private func maskRevision(_ scope: MaskReviewScope, manifestDigest: String, containing requested: RationalRange?,
                              asset: AssetRecord) throws -> (row: SQLRow, bundle: MaskBundle, range: RationalRange) {
        guard ContentDigest.isValid(manifestDigest), asset.mediaKind == .video, let frameIndex = asset.frameIndexDigest else {
            throw MaskBundleError.sourceMismatch
        }
        let row = try required(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=? AND r.manifest_sha256=?",
                               [.uuid(scope.regionID), .uuid(scope.clipID), .text(manifestDigest)], label: "Bound mask revision")
        let range = try maskRange(row)
        let shot = try maskRange(row, prefix: "shot_")
        let bundle = try maskBundle(row)
        let orientation = try maskOrientationBytes(orientation: asset.orientation, width: asset.width, height: asset.height)
        let binding = MaskSourceBinding(sourceAssetID: asset.id, sourceMediaDigest: asset.sha256, frameIndexDigest: frameIndex,
                                        orientationTransformDigest: ContentDigest.sha256(orientation))
        guard try row.id("source_asset_id") == asset.id, try row.id("shot_source_id") == asset.id,
              bundle.maskTrackID == (try row.id("mask_track_id")), bundle.revisionID == (try row.id("id")),
              bundle.binding == binding else { throw MaskBundleError.sourceMismatch }
        guard shot.start <= range.start, range.end <= shot.end,
              requested.map({ range.start <= $0.start && $0.end <= range.end }) ?? true else {
            throw MaskBundleError.invalidReview
        }
        return (row, bundle, range)
    }

    private func exactMaskFrames(_ range: RationalRange, scope: MaskReviewScope, asset: AssetRecord) throws -> [MaskFrameIdentity] {
        guard let source = asset.sourceRange, let index = asset.frameIndexDigest else { throw MaskBundleError.sourceMismatch }
        let mapping = try required("""
            SELECT source_start_ticks AS start_ticks,source_end_ticks AS end_ticks,source_timescale AS timescale
            FROM clip_mapping_versions WHERE id=? AND clip_instance_id=?
            """, [.uuid(scope.mappingID), .uuid(scope.clipID)], label: "Mask occurrence mapping")
        let occurrence = try maskRange(mapping)
        guard occurrence.start <= range.start, range.end <= occurrence.end else { throw MaskBundleError.invalidReview }
        let times = try Self.verifyFrameIndex(artifact(digest: index), sourceRange: source)
        let after = range.end == source.end ? times.count : times.firstIndex(of: range.end)
        guard let first = times.firstIndex(of: range.start), let after, first < after else {
            throw MaskBundleError.invalidReview
        }
        return (first..<after).map { MaskFrameIdentity(sampleIndex: $0, pts: times[$0]) }
    }

    private func maskReviewPayload(_ scope: MaskReviewScope, eventID: UUID, priorDigest: String, approvedDigest: String,
                                   sourceRange: RationalRange, createdAt: String) throws -> [String: WireValue] {
        var payload = scope.fields
        payload["schema_version"] = "1.0.0"
        payload["id"] = .uuid(eventID)
        payload["actor"] = "user"
        payload["explicit"] = .bool(true)
        payload["created_at"] = .string(createdAt)
        payload["prior_manifest_sha256"] = .string(priorDigest)
        payload["approved_manifest_sha256"] = .string(approvedDigest)
        payload["source_range"] = try WireValue.encode(sourceRange)
        return payload
    }

    private func verifyMaskPlanes(_ bundle: MaskBundle) throws {
        let byteCount = bundle.size.width * bundle.size.height * 2
        for digest in bundle.dependencyDigests {
            guard try artifact(digest: digest).count == byteCount else {
                throw MaskBundleError.planeDigestMismatch
            }
        }
    }

    private func linkReviewedMask(_ bundle: MaskBundle, digest: String, priorDigest: String) throws {
        for sample in bundle.samples {
            try edge(digest, sample.maskBlobSHA256, role: "mask_coverage")
            try edge(digest, sample.confidenceBlobSHA256, role: "mask_confidence")
        }
        let dependencies = try db.query("""
            SELECT role,child_sha256 FROM blob_edges WHERE parent_sha256=? AND role NOT IN ('mask_coverage','mask_confidence')
            """, [.text(priorDigest)])
        for row in dependencies {
            let child = try row.text("child_sha256")
            _ = try artifact(digest: child)
            try edge(digest, child, role: row.text("role"))
        }
    }
}
