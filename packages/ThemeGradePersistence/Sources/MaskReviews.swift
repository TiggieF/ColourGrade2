import Foundation
import ThemeGradeContracts
import ThemeGradeMasks

/// A stored tracked-mask revision verified against a native video occurrence and its exact frame index.
public struct TrackedMaskReviewRevision: Sendable, Identifiable {
    public let regionID: UUID
    public let label: String
    public let manifestDigest: String
    public let sourceRange: RationalRange
    public let bundle: MaskBundle
    public let reviewSpans: [TrackedMaskReviewSpan]
    fileprivate let frameContext: ManualMaskFrame
    fileprivate let frames: Range<Int>

    public var id: UUID { bundle.revisionID }
    public var frameRange: Range<Int> { frames }

    public func sample(at frame: ManualMaskFrame) -> MaskBundleSample? {
        guard frame.clipID == frameContext.clipID, frame.mappingID == frameContext.mappingID,
              frame.sourceAssetID == frameContext.sourceAssetID, frame.sourceMediaDigest == frameContext.sourceMediaDigest,
              frame.frameIndexDigest == frameContext.frameIndexDigest, frame.orientation == frameContext.orientation,
              frame.orientedWidth == frameContext.orientedWidth, frame.orientedHeight == frameContext.orientedHeight,
              frames.contains(frame.sampleIndex) else { return nil }
        let sample = bundle.samples[frame.sampleIndex - frames.lowerBound]
        return sample.pts == frame.pts ? sample : nil
    }

    public func coverage(at frame: ManualMaskFrame, read: (String) throws -> Data) throws -> MaskPlane? {
        guard let sample = sample(at: frame) else { return nil }
        return try bundle.loadPlanes(for: sample.frame, forFinalExport: false, read: read).coverage
    }

    public func sourceRange(for selection: Range<Int>) throws -> RationalRange {
        guard !selection.isEmpty, frames.lowerBound <= selection.lowerBound, selection.upperBound <= frames.upperBound else {
            throw MaskBundleError.invalidReview
        }
        let start = bundle.samples[selection.lowerBound - frames.lowerBound].pts
        let end = selection.upperBound == frames.upperBound ? sourceRange.end
            : bundle.samples[selection.upperBound - frames.lowerBound].pts
        return try RationalRange(start: start, end: end)
    }

    public func canApprove(_ selection: Range<Int>) -> Bool {
        guard bundle.reviewState == .proposed || bundle.reviewState == .needsReview,
              !selection.isEmpty, frames.lowerBound <= selection.lowerBound,
              selection.upperBound <= frames.upperBound else { return false }
        let start = selection.lowerBound - frames.lowerBound
        let end = selection.upperBound - frames.lowerBound
        return bundle.samples[start..<end].allSatisfy { $0.visibility != .unknown }
    }
}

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
    /// Lists reviewable and approved tracked revisions, including spans away from the current playhead.
    public func trackedMasks(projectID: UUID, frame: ManualMaskFrame) throws -> [TrackedMaskReviewRevision] {
        try locked {
            let asset = try validatedMaskOccurrence(projectID: projectID, frame: frame)
            let rows = try db.query(Self.maskRevisionRows + """
                WHERE g.clip_instance_id=? ORDER BY r.created_at DESC,r.id DESC
                """, [.uuid(frame.clipID)])
            var revisions: [TrackedMaskReviewRevision] = []
            for row in rows {
                let bundle = try maskBundle(row)
                guard bundle.creationMethod == .farnebackV1 else { continue }
                let scope = try MaskReviewScope(projectID: projectID, clipID: frame.clipID, mappingID: frame.mappingID,
                                               regionID: row.id("region_id"))
                let digest = try row.text("manifest_sha256")
                let bound = try maskRevision(scope, manifestDigest: digest, containing: nil, asset: asset)
                let spans: [TrackedMaskReviewSpan]
                if bundle.reviewState == .approved {
                    guard let eventID = bundle.samples.first?.provenance.reviewEventID,
                          let event = try db.query("""
                            SELECT payload_sha256 FROM project_events WHERE id=? AND project_id=? AND event_type='MaskRevisionReviewed'
                            """, [.uuid(eventID), .uuid(projectID)]).first else { throw MaskBundleError.reviewRequired }
                    let payload = try jsonArtifact(event.text("payload_sha256"))
                    guard payload.objectValue?["clip_mapping_version_id"]?.uuidValue == frame.mappingID else { continue }
                    _ = try authenticateMaskReview(scope, manifestDigest: digest)
                    spans = []
                } else {
                    let publication = try readTrackedMask(row, bundle: bundle)
                    guard publication.mappingID == frame.mappingID else { continue }
                    spans = try trackingReviewSpans(publication.record.reviewSpans, frames: bundle.samples.map(\.frame),
                                                    range: bound.range)
                }
                let exact = try exactMaskFrames(bound.range, scope: scope, asset: asset)
                guard bundle.samples.map(\.frame) == exact, let first = exact.first, let last = exact.last else {
                    throw MaskBundleError.sourceMismatch
                }
                revisions.append(try TrackedMaskReviewRevision(regionID: scope.regionID, label: row.text("label"),
                    manifestDigest: digest, sourceRange: bound.range, bundle: bundle, reviewSpans: spans,
                    frameContext: frame, frames: first.sampleIndex..<(last.sampleIndex + 1)))
            }
            return revisions
        }
    }

    /// Records an explicit native approval of complete indexed samples in one occurrence.
    public func reviewMaskRevision(projectID: UUID, expectedRevision: Int64, frame: ManualMaskFrame,
                                   regionID: UUID, priorManifestDigest: String, sourceRange: RationalRange,
                                   markInvisible: Bool = false, previewSourceURL: URL? = nil,
                                   commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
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
        if markInvisible { request["explicit_visibility"] = "invisible" }
        return try mutation(commandID: commandID, type: "MaskRevisionReviewed", projectID: projectID,
                            expectedRevision: expectedRevision, payload: request) { _, now in
            let asset = try validatedMaskOccurrence(projectID: projectID, frame: frame)
            let prior = try maskRevision(scope, manifestDigest: priorManifestDigest, containing: sourceRange, asset: asset)
            let frames = try exactMaskFrames(sourceRange, scope: scope, asset: asset)
            guard frames.first == MaskFrameIdentity(sampleIndex: frame.sampleIndex, pts: frame.pts) else {
                throw MaskBundleError.invalidReview
            }
            try validateMaskReviewPrior(scope, asset: asset, row: prior.row, bundle: prior.bundle,
                                        frame: frame, range: sourceRange, priorRange: prior.range)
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
            let approved = try prior.bundle.approving(frames, revisionID: revisionID, reviewEventID: eventID,
                                                       markInvisible: markInvisible)
            if markInvisible {
                let zero = Data(count: approved.size.width * approved.size.height * 2)
                _ = try register(zero, mediaType: "application/octet-stream", role: "mask_coverage", at: now)
            }
            try verifyMaskPlanes(approved)
            let approvedDigest = try register(approved.canonicalBytes(), mediaType: "application/json", role: "mask_bundle", at: now)
            try linkReviewedMask(approved, digest: approvedDigest, priorDigest: priorManifestDigest)
            let eventPayload = try maskReviewPayload(scope, eventID: eventID, priorDigest: priorManifestDigest,
                                                     approvedDigest: approvedDigest, sourceRange: sourceRange, createdAt: now,
                                                     markInvisible: markInvisible)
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
        let clip = try required("SELECT source_asset_id FROM clip_instances WHERE id=? AND project_id=?",
                                [.uuid(scope.clipID), .uuid(scope.projectID)], label: "Mask review occurrence")
        let asset = try asset(id: clip.id("source_asset_id"))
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
        let markInvisible = payload["explicit_visibility"]?.stringValue == "invisible"
        guard let priorDigest = payload["prior_manifest_sha256"]?.stringValue, try approved.row.text("created_at") == createdAt,
              try CanonicalJSON.encode(maskReviewPayload(scope, eventID: eventID, priorDigest: priorDigest,
                  approvedDigest: manifestDigest, sourceRange: approved.range, createdAt: createdAt,
                  markInvisible: markInvisible)) == payloadBytes else {
            throw MaskBundleError.invalidReview
        }
        let eventDigest = try event.text("payload_sha256")
        try requireGradeEdge(eventDigest, priorDigest, role: "reviewed_mask_bundle")
        try requireGradeEdge(eventDigest, manifestDigest, role: "approved_mask_bundle")
        let prior = try maskRevision(scope, manifestDigest: priorDigest, containing: approved.range, asset: asset)
        let frames = try exactMaskFrames(approved.range, scope: scope, asset: asset)
        let reconstructed = try prior.bundle.approving(frames, revisionID: approved.bundle.revisionID,
                                                       reviewEventID: eventID, markInvisible: markInvisible)
        guard reconstructed == approved.bundle else { throw MaskBundleError.invalidReview }
        guard let anchor = frames.first else { throw MaskBundleError.invalidReview }
        let binding = prior.bundle.binding
        let frame = ManualMaskFrame(clipID: scope.clipID, mappingID: scope.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: binding.sourceMediaDigest, frameIndexDigest: binding.frameIndexDigest,
            orientation: asset.orientation, orientedWidth: asset.width, orientedHeight: asset.height,
            sampleIndex: anchor.sampleIndex, pts: anchor.pts)
        try validateMaskReviewPrior(scope, asset: asset, row: prior.row, bundle: prior.bundle,
                                    frame: frame, range: approved.range, priorRange: prior.range)
        if let requestedRange, requestedRange != approved.range {
            guard frames.contains(where: { $0.pts == requestedRange.start }), requestedRange.end == approved.range.end
                || frames.contains(where: { $0.pts == requestedRange.end }) else { throw MaskBundleError.invalidReview }
        }
        return approved.bundle
    }

    private func validateMaskReviewPrior(_ scope: MaskReviewScope, asset: AssetRecord, row: SQLRow, bundle: MaskBundle,
                                         frame: ManualMaskFrame, range: RationalRange, priorRange: RationalRange) throws {
        switch bundle.creationMethod {
        case .manual:
            try validateManualMaskReview(row, frame: frame, range: range, bundle: bundle)
        case .farnebackV1:
            let publication = try readTrackedMask(row, bundle: bundle)
            guard publication.mappingID == scope.mappingID,
                  try bundle.samples.map(\.frame) == exactMaskFrames(priorRange, scope: scope, asset: asset) else {
                throw MaskBundleError.sourceMismatch
            }
        case .sam2Adapter:
            throw MaskBundleError.invalidReview
        }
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
                                   sourceRange: RationalRange, createdAt: String, markInvisible: Bool) throws -> [String: WireValue] {
        var payload = scope.fields
        payload["schema_version"] = "1.0.0"
        payload["id"] = .uuid(eventID)
        payload["actor"] = "user"
        payload["explicit"] = .bool(true)
        payload["created_at"] = .string(createdAt)
        payload["prior_manifest_sha256"] = .string(priorDigest)
        payload["approved_manifest_sha256"] = .string(approvedDigest)
        payload["source_range"] = try WireValue.encode(sourceRange)
        if markInvisible { payload["explicit_visibility"] = "invisible" }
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
