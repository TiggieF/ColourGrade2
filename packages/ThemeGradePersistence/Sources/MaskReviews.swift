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
    public let isAssembly: Bool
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

private struct MaskReviewTiming {
    let occurrence: RationalRange
    let sourceEnd: RationalTime
    let times: [RationalTime]
    let indexByTime: [RationalTime: Int]

    func frames(in range: RationalRange) throws -> [MaskFrameIdentity] {
        let after = range.end == sourceEnd ? times.count : indexByTime[range.end]
        guard occurrence.start <= range.start, range.end <= occurrence.end,
              let first = indexByTime[range.start], let after, first < after else {
            throw MaskBundleError.invalidReview
        }
        return (first..<after).map { MaskFrameIdentity(sampleIndex: $0, pts: times[$0]) }
    }
}

private struct ReviewedMask {
    let digest: String
    let range: RationalRange
    let bundle: MaskBundle
}

extension ProjectCoordinator {
    /// Lists reviewable and approved tracked revisions, including spans away from the current playhead.
    public func trackedMasks(projectID: UUID, frame: ManualMaskFrame) throws -> [TrackedMaskReviewRevision] {
        try locked {
            let asset = try validatedMaskOccurrence(projectID: projectID, frame: frame)
            guard asset.mediaKind == .video else { return [] }
            let timing = try maskReviewTiming(clipID: frame.clipID, mappingID: frame.mappingID, asset: asset)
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
                let isAssembly: Bool
                if bundle.reviewState == .approved {
                    guard let eventID = bundle.samples.first?.provenance.reviewEventID,
                          let event = try db.query("""
                            SELECT payload_sha256 FROM project_events WHERE id=? AND project_id=? AND event_type='MaskRevisionReviewed'
                            """, [.uuid(eventID), .uuid(projectID)]).first else { throw MaskBundleError.reviewRequired }
                    let payload = try jsonArtifact(event.text("payload_sha256"))
                    guard payload.objectValue?["clip_mapping_version_id"]?.uuidValue == frame.mappingID else { continue }
                    _ = try authenticateMaskReview(scope, manifestDigest: digest, timing: timing)
                    isAssembly = payload.objectValue?["constituent_manifest_sha256s"] != nil
                    spans = []
                } else {
                    let publication = try readTrackedMask(row, bundle: bundle)
                    guard publication.mappingID == frame.mappingID else { continue }
                    spans = try trackingReviewSpans(publication.record.reviewSpans, frames: bundle.samples.map(\.frame),
                                                    range: bound.range)
                    isAssembly = false
                }
                let exact = try timing.frames(in: bound.range)
                guard bundle.samples.map(\.frame) == exact, let first = exact.first, let last = exact.last else {
                    throw MaskBundleError.sourceMismatch
                }
                revisions.append(try TrackedMaskReviewRevision(regionID: scope.regionID, label: row.text("label"),
                    manifestDigest: digest, sourceRange: bound.range, bundle: bundle, reviewSpans: spans, isAssembly: isAssembly,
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
            if asset.mediaKind == .still, markInvisible {
                throw MaskBundleError.invalidReview
            }
            let timing = try maskReviewTiming(clipID: scope.clipID, mappingID: scope.mappingID, asset: asset)
            let frames = try timing.frames(in: sourceRange)
            guard frames.first == MaskFrameIdentity(sampleIndex: frame.sampleIndex, pts: frame.pts) else {
                throw MaskBundleError.invalidReview
            }
            try validateMaskReviewPrior(scope, timing: timing, row: prior.row, bundle: prior.bundle,
                                        frame: frame, range: sourceRange, priorRange: prior.range)
            try verifyMaskReviewSource(asset, previewSourceURL: previewSourceURL)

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
            return try publishReviewedMask(scope, approved: approved, digest: approvedDigest, range: sourceRange,
                                           eventID: eventID, eventDigest: eventDigest, at: now)
        }
    }

    /// Joins independently approved tracking chunks. Neighbors must agree at their one shared presentation sample.
    public func assembleApprovedMaskChunks(projectID: UUID, expectedRevision: Int64, frame: ManualMaskFrame,
                                           regionID: UUID, manifestDigests: [String], previewSourceURL: URL? = nil,
                                           commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try Task.checkCancellation()
        try Self.validateMaskChunkSelection(manifestDigests)
        let scope = MaskReviewScope(projectID: projectID, clipID: frame.clipID, mappingID: frame.mappingID, regionID: regionID)
        var request = scope.fields
        request["constituent_manifest_sha256s"] = .array(manifestDigests.sorted().map(WireValue.string))
        request["source_asset_id"] = .uuid(frame.sourceAssetID)
        request["source_media_digest"] = .string(frame.sourceMediaDigest)
        request["frame_index_digest"] = .string(frame.frameIndexDigest)
        let orientation = try maskOrientationBytes(orientation: frame.orientation, width: frame.orientedWidth,
                                                   height: frame.orientedHeight)
        request["orientation_transform_digest"] = .string(ContentDigest.sha256(orientation))
        return try mutation(commandID: commandID, type: "MaskRevisionReviewed", projectID: projectID,
                            expectedRevision: expectedRevision, payload: request, cancellable: true) { _, now in
            let asset = try validatedMaskOccurrence(projectID: projectID, frame: frame)
            guard asset.mediaKind == .video else { throw MaskBundleError.invalidReview }
            let timing = try maskReviewTiming(clipID: scope.clipID, mappingID: scope.mappingID, asset: asset)
            let chunks = try reviewedMaskChunks(scope, digests: manifestDigests, timing: timing)
            let eventID = Self.newID()
            let (approved, range) = try assembleMask(chunks, revisionID: Self.newID(), eventID: eventID)
            try verifyMaskPlanes(approved)
            try verifyMaskReviewSource(asset, previewSourceURL: previewSourceURL)
            let digest = try register(approved.canonicalBytes(), mediaType: "application/json", role: "mask_bundle", at: now)
            let payload = try maskAssemblyPayload(scope, eventID: eventID, chunks: chunks.map(\.digest),
                                                  approvedDigest: digest, sourceRange: range, createdAt: now)
            let eventDigest = try registerJSON(payload, role: "mask_review_event", at: now)
            try linkMaskPlanes(approved, digest: digest)
            for chunk in chunks {
                try edge(digest, chunk.digest, role: "constituent_mask_bundle")
                try edge(eventDigest, chunk.digest, role: "reviewed_mask_bundle")
            }
            try edge(eventDigest, digest, role: "approved_mask_bundle")
            return try publishReviewedMask(scope, approved: approved, digest: digest, range: range,
                                           eventID: eventID, eventDigest: eventDigest, at: now)
        }
    }

    private func publishReviewedMask(_ scope: MaskReviewScope, approved: MaskBundle, digest: String,
                                     range: RationalRange, eventID: UUID, eventDigest: String, at now: String) throws -> Mutation {
        let span = try Self.indexedRange(range)
        try db.execute("""
            INSERT INTO mask_revisions(id,mask_track_id,manifest_sha256,start_ticks,end_ticks,timescale,created_at)
            VALUES(?,?,?,?,?,?,?)
            """, [.uuid(approved.revisionID), .uuid(approved.maskTrackID), .text(digest),
                  .int(span.start), .int(span.end), .int(span.scale), .text(now)])
        return Mutation(bindings: ["clip": scope.clipID, "region": scope.regionID, "mask_revision": approved.revisionID,
                                   "mask_review_event": eventID], projectEvent: (eventID, eventDigest))
    }

    private func verifyMaskReviewSource(_ asset: AssetRecord, previewSourceURL: URL?) throws {
        if let previewSourceURL {
            let fingerprint = try fingerprintFile(previewSourceURL)
            guard fingerprint.digest == asset.sha256, fingerprint.length == asset.byteLength else {
                throw PersistenceError.conflict("The source changed after the mask preview was loaded.")
            }
        } else {
            _ = try sourceURL(assetID: asset.id)
        }
    }

    private static func validateMaskChunkSelection(_ digests: [String]) throws {
        guard (2...TrackingChunkBudget.maximumSourceSamples).contains(digests.count),
              Set(digests).count == digests.count, digests.allSatisfy(ContentDigest.isValid) else {
            throw PersistenceError.invalid("Select at least two different approved tracking chunks.")
        }
    }

    private func reviewedMaskChunks(_ scope: MaskReviewScope, digests: [String], timing: MaskReviewTiming) throws -> [ReviewedMask] {
        try Self.validateMaskChunkSelection(digests)
        return try digests.map { digest in
            try Task.checkCancellation()
            let chunk = try authenticateMaskReview(scope, manifestDigest: digest, timing: timing, allowAssembly: false)
            guard chunk.bundle.creationMethod == .farnebackV1 else {
                throw PersistenceError.invalid("Select individually approved tracking chunks.")
            }
            return chunk
        }.sorted { ($0.range.start, $0.digest) < ($1.range.start, $1.digest) }
    }

    private func assembleMask(_ chunks: [ReviewedMask], revisionID: UUID, eventID: UUID) throws -> (MaskBundle, RationalRange) {
        let first = chunks[0]
        let header = first.bundle
        var samples = header.samples.map { $0.reviewed(event: eventID) }
        var previous = first
        for chunk in chunks.dropFirst() {
            try Task.checkCancellation()
            let bundle = chunk.bundle
            guard bundle.binding == header.binding, bundle.maskTrackID == header.maskTrackID, bundle.size == header.size,
                  bundle.featherRadiusPx == header.featherRadiusPx, bundle.creationVersion == header.creationVersion,
                  bundle.workerBuildDigest == header.workerBuildDigest, bundle.adapterConfigDigest == header.adapterConfigDigest else {
                throw PersistenceError.invalid("Select chunks from the same source, track, mask raster and tracker configuration.")
            }
            guard let boundary = bundle.samples.first, let previousBoundary = samples.last,
                  previous.range.start < chunk.range.start, previous.range.end < chunk.range.end,
                  previousBoundary.frame == boundary.frame else {
                throw PersistenceError.invalid("Adjacent chunks must share exactly one source frame and extend the range.")
            }
            guard matchingBoundary(previousBoundary, boundary.reviewed(event: eventID)) else {
                throw PersistenceError.conflict("The approved chunks disagree at shared frame \(boundary.sampleIndex + 1).")
            }
            samples.append(contentsOf: bundle.samples.dropFirst().map { $0.reviewed(event: eventID) })
            previous = chunk
        }
        let approved = try MaskBundle(binding: header.binding, maskTrackID: header.maskTrackID, revisionID: revisionID,
            size: header.size, creationMethod: header.creationMethod, creationVersion: header.creationVersion,
            featherRadiusPx: header.featherRadiusPx, workerBuildDigest: header.workerBuildDigest,
            adapterConfigDigest: header.adapterConfigDigest, reviewState: .approved, samples: samples)
        return try (approved, RationalRange(start: first.range.start, end: previous.range.end))
    }

    private func matchingBoundary(_ first: MaskBundleSample, _ second: MaskBundleSample) -> Bool {
        // An explicit-invisible approval names its own interval endpoints. Both approvals are retained.
        first.frame == second.frame && first.maskBlobSHA256 == second.maskBlobSHA256
            && first.confidenceBlobSHA256 == second.confidenceBlobSHA256
            && first.frameConfidence == second.frameConfidence && first.visibility == second.visibility
            && (first.visibility == .invisible || first.provenance == second.provenance)
    }

    /// Authenticates a frozen mask binding and its stored review before rendering. The exporter also verifies source file access.
    public func authenticateMaskForFinalExport(projectID: UUID, clipID: UUID, mappingID: UUID, regionID: UUID,
                                               manifestDigest: String, sourceBinding: MaskSourceBinding,
                                               sourceRange: RationalRange) throws -> MaskBundle {
        try locked {
            let scope = MaskReviewScope(projectID: projectID, clipID: clipID, mappingID: mappingID, regionID: regionID)
            let bundle = try authenticateMaskReview(scope, manifestDigest: manifestDigest, requestedRange: sourceRange,
                                                    expectedBinding: sourceBinding)
            try verifyMaskPlanes(bundle.bundle)
            return bundle.bundle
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
            guard try approved.bundle.samples.first?.provenance.reviewEventID == event.id("id") else {
                throw MaskBundleError.invalidReview
            }
            try verifyMaskPlanes(approved.bundle)
        }
        guard remaining.isEmpty else { throw MaskBundleError.reviewRequired }
    }

    private func authenticateMaskReview(_ scope: MaskReviewScope, manifestDigest: String,
                                        requestedRange: RationalRange? = nil,
                                        expectedBinding: MaskSourceBinding? = nil,
                                        timing cachedTiming: MaskReviewTiming? = nil,
                                        allowAssembly: Bool = true) throws -> ReviewedMask {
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
        let eventDigest = try event.text("payload_sha256")
        try requireGradeEdge(eventDigest, manifestDigest, role: "approved_mask_bundle")
        let timing = try cachedTiming ?? maskReviewTiming(clipID: scope.clipID, mappingID: scope.mappingID, asset: asset)
        let frames = try timing.frames(in: approved.range)
        if let constituents = payload["constituent_manifest_sha256s"] {
            guard allowAssembly, approved.bundle.creationMethod == .farnebackV1,
                  let list = constituents.arrayValue else { throw MaskBundleError.invalidReview }
            let digests = list.compactMap(\.stringValue)
            guard digests.count == list.count, try approved.row.text("created_at") == createdAt,
                  try CanonicalJSON.encode(maskAssemblyPayload(scope, eventID: eventID, chunks: digests,
                      approvedDigest: manifestDigest, sourceRange: approved.range, createdAt: createdAt)) == payloadBytes else {
                throw MaskBundleError.invalidReview
            }
            try Self.validateMaskChunkSelection(digests)
            for digest in digests {
                try requireGradeEdge(manifestDigest, digest, role: "constituent_mask_bundle")
                try requireGradeEdge(eventDigest, digest, role: "reviewed_mask_bundle")
            }
            let chunks = try reviewedMaskChunks(scope, digests: digests, timing: timing)
            let (reconstructed, range) = try assembleMask(chunks, revisionID: approved.bundle.revisionID, eventID: eventID)
            guard chunks.map(\.digest) == digests, range == approved.range, reconstructed == approved.bundle,
                  reconstructed.samples.map(\.frame) == frames else { throw MaskBundleError.invalidReview }
        } else {
            let markInvisible = payload["explicit_visibility"]?.stringValue == "invisible"
            guard let priorDigest = payload["prior_manifest_sha256"]?.stringValue, try approved.row.text("created_at") == createdAt,
                  try CanonicalJSON.encode(maskReviewPayload(scope, eventID: eventID, priorDigest: priorDigest,
                      approvedDigest: manifestDigest, sourceRange: approved.range, createdAt: createdAt,
                      markInvisible: markInvisible)) == payloadBytes else {
                throw MaskBundleError.invalidReview
            }
            try requireGradeEdge(eventDigest, priorDigest, role: "reviewed_mask_bundle")
            let prior = try maskRevision(scope, manifestDigest: priorDigest, containing: approved.range, asset: asset)
            let reconstructed = try prior.bundle.approving(frames, revisionID: approved.bundle.revisionID,
                                                           reviewEventID: eventID, markInvisible: markInvisible)
            guard reconstructed == approved.bundle else { throw MaskBundleError.invalidReview }
            guard let anchor = frames.first else { throw MaskBundleError.invalidReview }
            let binding = prior.bundle.binding
            let frame = ManualMaskFrame(clipID: scope.clipID, mappingID: scope.mappingID, sourceAssetID: asset.id,
                sourceMediaDigest: binding.sourceMediaDigest, frameIndexDigest: binding.frameIndexDigest,
                orientation: asset.orientation, orientedWidth: asset.width, orientedHeight: asset.height,
                sampleIndex: anchor.sampleIndex, pts: anchor.pts)
            try validateMaskReviewPrior(scope, timing: timing, row: prior.row, bundle: prior.bundle,
                                        frame: frame, range: approved.range, priorRange: prior.range)
        }
        if let requestedRange, requestedRange != approved.range {
            guard frames.contains(where: { $0.pts == requestedRange.start }), requestedRange.end == approved.range.end
                || frames.contains(where: { $0.pts == requestedRange.end }) else { throw MaskBundleError.invalidReview }
        }
        return ReviewedMask(digest: manifestDigest, range: approved.range, bundle: approved.bundle)
    }

    private func validateMaskReviewPrior(_ scope: MaskReviewScope, timing: MaskReviewTiming, row: SQLRow, bundle: MaskBundle,
                                         frame: ManualMaskFrame, range: RationalRange, priorRange: RationalRange) throws {
        switch bundle.creationMethod {
        case .manual:
            try validateManualMaskReview(row, frame: frame, range: range, bundle: bundle)
        case .farnebackV1:
            let publication = try readTrackedMask(row, bundle: bundle)
            guard publication.mappingID == scope.mappingID,
                  try bundle.samples.map(\.frame) == timing.frames(in: priorRange) else {
                throw MaskBundleError.sourceMismatch
            }
        case .sam2Adapter:
            throw MaskBundleError.invalidReview
        }
    }

    private func maskRevision(_ scope: MaskReviewScope, manifestDigest: String, containing requested: RationalRange?,
                              asset: AssetRecord) throws -> (row: SQLRow, bundle: MaskBundle, range: RationalRange) {
        guard ContentDigest.isValid(manifestDigest) else {
            throw MaskBundleError.sourceMismatch
        }
        let row = try required(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=? AND r.manifest_sha256=?",
                               [.uuid(scope.regionID), .uuid(scope.clipID), .text(manifestDigest)], label: "Bound mask revision")
        let range = try maskRange(row)
        let shot = try maskRange(row, prefix: "shot_")
        let bundle = try maskBundle(row)
        let source = try maskSourceMetadata(asset, clipID: scope.clipID, mappingID: scope.mappingID)
        guard try row.id("source_asset_id") == asset.id, try row.id("shot_source_id") == asset.id,
              bundle.maskTrackID == (try row.id("mask_track_id")), bundle.revisionID == (try row.id("id")),
              bundle.binding == source.binding,
              asset.mediaKind == .video || bundle.creationMethod == .manual else { throw MaskBundleError.sourceMismatch }
        guard shot.start <= range.start, range.end <= shot.end,
              requested.map({ range.start <= $0.start && $0.end <= range.end }) ?? true else {
            throw MaskBundleError.invalidReview
        }
        return (row, bundle, range)
    }

    private func maskReviewTiming(clipID: UUID, mappingID: UUID, asset: AssetRecord) throws -> MaskReviewTiming {
        if asset.mediaKind == .still {
            let range = try stillMaskTiming(clipID: clipID, mappingID: mappingID).range
            return MaskReviewTiming(occurrence: range, sourceEnd: range.end, times: [range.start], indexByTime: [range.start: 0])
        }
        guard let source = asset.sourceRange, let index = asset.frameIndexDigest else { throw MaskBundleError.sourceMismatch }
        let mapping = try required("""
            SELECT source_start_ticks AS start_ticks,source_end_ticks AS end_ticks,source_timescale AS timescale
            FROM clip_mapping_versions WHERE id=? AND clip_instance_id=?
            """, [.uuid(mappingID), .uuid(clipID)], label: "Mask occurrence mapping")
        let times = try Self.verifyFrameIndex(artifact(digest: index), sourceRange: source)
        return try MaskReviewTiming(occurrence: maskRange(mapping), sourceEnd: source.end, times: times,
                                    indexByTime: Dictionary(uniqueKeysWithValues: zip(times, times.indices)))
    }

    private func maskReviewProvenance(_ scope: MaskReviewScope, eventID: UUID, approvedDigest: String,
                                      sourceRange: RationalRange, createdAt: String) throws -> [String: WireValue] {
        var payload = scope.fields
        payload["schema_version"] = "1.0.0"
        payload["id"] = .uuid(eventID)
        payload["actor"] = "user"
        payload["explicit"] = .bool(true)
        payload["created_at"] = .string(createdAt)
        payload["approved_manifest_sha256"] = .string(approvedDigest)
        payload["source_range"] = try WireValue.encode(sourceRange)
        return payload
    }

    private func maskReviewPayload(_ scope: MaskReviewScope, eventID: UUID, priorDigest: String, approvedDigest: String,
                                   sourceRange: RationalRange, createdAt: String, markInvisible: Bool) throws -> [String: WireValue] {
        var payload = try maskReviewProvenance(scope, eventID: eventID, approvedDigest: approvedDigest,
                                               sourceRange: sourceRange, createdAt: createdAt)
        payload["prior_manifest_sha256"] = .string(priorDigest)
        if markInvisible { payload["explicit_visibility"] = "invisible" }
        return payload
    }

    private func maskAssemblyPayload(_ scope: MaskReviewScope, eventID: UUID, chunks: [String], approvedDigest: String,
                                     sourceRange: RationalRange, createdAt: String) throws -> [String: WireValue] {
        var payload = try maskReviewProvenance(scope, eventID: eventID, approvedDigest: approvedDigest,
                                               sourceRange: sourceRange, createdAt: createdAt)
        payload["constituent_manifest_sha256s"] = .array(chunks.map(WireValue.string))
        return payload
    }

    private func verifyMaskPlanes(_ bundle: MaskBundle) throws {
        let byteCount = bundle.size.width * bundle.size.height * 2
        for digest in bundle.dependencyDigests {
            try Task.checkCancellation()
            guard try artifact(digest: digest).count == byteCount else {
                throw MaskBundleError.planeDigestMismatch
            }
        }
    }

    private func linkMaskPlanes(_ bundle: MaskBundle, digest: String) throws {
        for sample in bundle.samples {
            try Task.checkCancellation()
            try edge(digest, sample.maskBlobSHA256, role: "mask_coverage")
            try edge(digest, sample.confidenceBlobSHA256, role: "mask_confidence")
        }
    }

    private func linkReviewedMask(_ bundle: MaskBundle, digest: String, priorDigest: String) throws {
        try linkMaskPlanes(bundle, digest: digest)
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
