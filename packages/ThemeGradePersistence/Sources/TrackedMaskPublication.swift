import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePlanning

public struct SavedTrackedMask: Equatable, Sendable {
    public let revisionID: UUID
    public let priorManifestDigest: String
    public let manifestDigest: String
    public let sourceRange: RationalRange
    public let reviewState: MaskBundle.ReviewState
    public let reviewSpans: [JSONValue]
    public let job: JobTicket
}

struct StoredTrackedMaskPublication {
    let record: SavedTrackedMask
    let request: String
    let mappingID: UUID
    let additionalAnchorDigests: [String]
    let snapshot: JSONValue
}

struct CachedTrackingAnchor {
    let bundle: MaskBundle
    let sample: MaskBundleSample
    let approvedOrigin: Int
    let shot: RationalRange
}

fileprivate struct TrackedMaskPlan {
    let clip: ClipRecord
    let project: ProjectRecord
    let expectation: MaskTrackingExpectation
    let anchors: [MaskBundleSample]
    let additionalAnchorDigests: [String]
    let cachedAnchor: CachedTrackingAnchor?
    let trackRevisions: [String]
    let sourceRange: RationalRange
    let payload: JSONValue
    let inputs: [WorkerInput]
}

// The workflow can dispatch these exact inputs, but cannot construct or
// change the authority used to verify a response and publish the revision.
package struct PendingTrackedMask {
    package let ticket: JobTicket
    package let scope: WorkerScope
    package var payload: JSONValue { plan.payload }
    package var inputs: [WorkerInput] { plan.inputs }
    package var expectation: MaskTrackingExpectation { plan.expectation }
    fileprivate let plan: TrackedMaskPlan
    fileprivate let snapshot: Data
    fileprivate let workerBuildDigest: String
    fileprivate let requestDigest: String
    fileprivate let regionID: UUID
    fileprivate let priorDigest: String
}

package enum TrackingAdmission {
    case replay(SavedTrackedMask)
    case pending(PendingTrackedMask)
}

extension ProjectCoordinator {
    package func beginTrackedMask(
        projectID: UUID, expectedRevision: Int64, clipID: UUID, regionID: UUID, priorManifestDigest: String,
        revisionID: UUID, sourceRange: RationalRange, workingLinearProxies: [Data],
        additionalAnchorManifestDigests: [String], cachedBoundarySampleIndex: Int?,
        sequenceRange: RationalRange?, sequenceID: UUID?, expectedWorkerBuildDigest: String?,
        resolveWorkerDigest: () throws -> String
    ) throws -> TrackingAdmission {
        try Task.checkCancellation()
        try Self.validateID(revisionID)
        let additionalAnchors = additionalAnchorManifestDigests.sorted()
        guard ContentStore.isDigest(priorManifestDigest), (1...7_200).contains(workingLinearProxies.count),
              additionalAnchors.count <= 2, Set(additionalAnchors).count == additionalAnchors.count,
              cachedBoundarySampleIndex == nil || additionalAnchors.isEmpty,
              !additionalAnchors.contains(priorManifestDigest), additionalAnchors.allSatisfy(ContentStore.isDigest),
              workingLinearProxies.allSatisfy({ (16...512 * 512 * 16).contains($0.count) }),
              workingLinearProxies.reduce(Int64(0), { $0 + Int64($1.count) }) <= 4 * 1024 * 1024 * 1024 else {
            throw PersistenceError.invalid("Tracking input exceeds the single-chunk budget.")
        }
        let proxies = workingLinearProxies.enumerated().map { offset, bytes in
            WorkerInput(filename: "frame-\(offset).rgba", bytes: bytes,
                        mediaType: "application/x-themegrade-rgbaf32le", role: "preview")
        }
        let references = try proxies.map { proxy in
            try Task.checkCancellation()
            return proxy.reference
        }
        var requestFields: [String: JSONValue] = [
            "project_id": .uuid(projectID), "project_revision": .string(String(expectedRevision)),
            "clip_instance_id": .uuid(clipID), "region_id": .uuid(regionID),
            "prior_manifest_sha256": .string(priorManifestDigest), "revision_id": .uuid(revisionID),
            "source_range": try CanonicalJSON.value(sourceRange), "proxies": .array(references)
        ]
        if !additionalAnchors.isEmpty {
            requestFields["additional_anchor_manifest_sha256s"] = .array(additionalAnchors.map(JSONValue.string))
        }
        if let cachedBoundarySampleIndex {
            requestFields["cached_boundary_sample_index"] = .number(Double(cachedBoundarySampleIndex))
        }
        if let sequenceRange, let sequenceID {
            requestFields["tracking_sequence_range"] = try CanonicalJSON.value(sequenceRange)
            requestFields["tracking_sequence_id"] = .uuid(sequenceID)
        }
        let request = JSONValue.object(requestFields)
        let requestDigest = ContentDigest.sha256(try CanonicalJSON.encode(request))
        if let saved = try locked({
            try trackedMaskReplay(projectID: projectID, clipID: clipID, regionID: regionID,
                                  revisionID: revisionID, requestDigest: requestDigest,
                                  expectedWorkerBuildDigest: expectedWorkerBuildDigest)
        }) {
            if sequenceID != nil {
                let clip = try self.clip(id: clipID)
                _ = try sourceURL(assetID: clip.sourceAssetID)
            }
            return .replay(saved)
        }

        // Resolve lazily so a saved single chunk replays offline.
        let workerBuildDigest = try expectedWorkerBuildDigest ?? resolveWorkerDigest()
        let plan = try locked {
            try makeTrackedMaskPlan(projectID: projectID, expectedRevision: expectedRevision, clipID: clipID,
                                    regionID: regionID, priorDigest: priorManifestDigest, revisionID: revisionID,
                                    range: sourceRange, proxies: proxies, references: references,
                                    byteLengths: workingLinearProxies.map(\.count), additionalAnchorDigests: additionalAnchors,
                                    cachedBoundarySampleIndex: cachedBoundarySampleIndex,
                                    sequenceRange: sequenceRange, sequenceID: sequenceID, workerBuildDigest: workerBuildDigest)
        }
        _ = try sourceURL(assetID: plan.clip.sourceAssetID)
        let snapshot = try CanonicalJSON.encode(JSONValue.object([
            "schema_version": .string("1.0.0"), "request": request, "payload": plan.payload,
            "clip_mapping_version_id": .uuid(plan.clip.mappingID), "base_grade_version_id": .uuid(plan.clip.workingGradeID),
            "theme_id": .uuid(plan.project.themeID), "theme_version_id": .uuid(plan.project.themeVersionID),
            "track_manifest_sha256s": .array(plan.trackRevisions.map(JSONValue.string))
        ]))
        let ticket = try createJob(projectID: projectID, expectedRevision: expectedRevision, method: "mask.track",
                                   input: snapshot, start: true) { [self] _ in
            guard try trackingContextIsCurrent(plan),
                  try trackedMaskRow(projectID: projectID, clipID: clipID, regionID: regionID, revisionID: revisionID) == nil else {
                throw PersistenceError.conflict("Tracking context or revision changed before dispatch.")
            }
        }

        let scope = WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID, contextID: ticket.jobID,
            projectID: projectID, revision: expectedRevision, sourceAssetID: plan.clip.sourceAssetID,
            sourceDigest: plan.expectation.binding.sourceMediaDigest, clipInstanceID: clipID,
            mappingID: plan.clip.mappingID, gradeID: plan.clip.workingGradeID, themeID: plan.project.themeID,
            themeVersionID: plan.project.themeVersionID, sourceRange: sourceRange)
        return .pending(PendingTrackedMask(ticket: ticket, scope: scope, plan: plan, snapshot: snapshot,
            workerBuildDigest: workerBuildDigest, requestDigest: requestDigest,
            regionID: regionID, priorDigest: priorManifestDigest))
    }

    /// Consume the response while the dispatching worker still owns its staging directory.
    /// No proposal is visible until all planes, context and the job snapshot pass verification.
    package func completeTrackedMask(_ pending: PendingTrackedMask, response: JSONValue, at attempt: URL) throws -> SavedTrackedMask {
        let plan = pending.plan
        let ticket = pending.ticket
        guard attempt.lastPathComponent == ticket.attemptID.uuidString.lowercased(),
              attempt.deletingLastPathComponent().lastPathComponent == ticket.jobID.uuidString.lowercased() else {
            throw PersistenceError.conflict("Tracking output belongs to another attempt.")
        }
        let output = try verifyTrackedMaskResult(response, at: attempt, expectation: plan.expectation,
                                                 range: plan.sourceRange) { digest, bytes in
            try locked {
                try requireNoPendingCopyRetirement(digest)
                guard try store.put(bytes) == digest else { throw MaskBundleError.planeDigestMismatch }
            }
        }
        guard output.bundle.workerBuildDigest == pending.workerBuildDigest else {
            throw PersistenceError.conflict("The tracker build changed during tracking.")
        }
        try checkTrackedAnchors(output.bundle, against: plan.anchors)
        if let cached = plan.cachedAnchor {
            try checkCachedTracker(output.bundle, against: cached.bundle)
        }
        try faultInjector?(.afterTrackingCapture)
        try Task.checkCancellation()
        let sourceIsCurrent = (try? sourceURL(assetID: plan.clip.sourceAssetID)) != nil
        guard let saved = try publishTrackedMask(output, ticket: ticket, plan: plan, snapshot: pending.snapshot,
                                                sourceIsCurrent: sourceIsCurrent, requestDigest: pending.requestDigest,
                                                regionID: pending.regionID, priorDigest: pending.priorDigest) else {
            if try jobState(ticket) == .cancelled { throw CancellationError() }
            throw PersistenceError.conflict("Tracking context changed before publication.")
        }
        return saved
    }

    /// Reads the proposal and native job provenance for this exact occurrence.
    public func trackedMaskChunk(projectID: UUID, clipID: UUID, regionID: UUID, revisionID: UUID) throws -> SavedTrackedMask? {
        try locked {
            guard let row = try trackedMaskRow(projectID: projectID, clipID: clipID, regionID: regionID,
                                               revisionID: revisionID) else { return nil }
            let bundle = try maskBundle(row)
            guard bundle.creationMethod == .farnebackV1, bundle.reviewState != .approved else { return nil }
            return try readTrackedMask(row, bundle: bundle).record
        }
    }

    private func makeTrackedMaskPlan(projectID: UUID, expectedRevision: Int64, clipID: UUID, regionID: UUID,
                                     priorDigest: String, revisionID: UUID, range: RationalRange, proxies: [WorkerInput],
                                     references: [JSONValue], byteLengths: [Int],
                                     additionalAnchorDigests: [String], cachedBoundarySampleIndex: Int?,
                                     sequenceRange: RationalRange?, sequenceID: UUID?, workerBuildDigest: String) throws -> TrackedMaskPlan {
        let project = try self.project(id: projectID)
        guard project.revision == expectedRevision else {
            throw PersistenceError.stale(expected: expectedRevision, actual: project.revision)
        }
        let clip = try requireClip(clipID, projectID: projectID)
        let asset = try self.asset(id: clip.sourceAssetID)
        let cached = try cachedBoundarySampleIndex.map {
            try cachedTrackingAnchor(project: project, clip: clip, regionID: regionID, digest: priorDigest,
                sampleIndex: $0, range: range, sequenceRange: sequenceRange, sequenceID: sequenceID)
        }
        let (prior, primaryAnchor, priorShot): (MaskBundle, MaskBundleSample, RationalRange)
        if let cached {
            (prior, primaryAnchor, priorShot) = (cached.bundle, cached.sample, cached.shot)
        } else {
            (prior, primaryAnchor, priorShot) = try trackingAnchor(clip: clip, asset: asset, regionID: regionID,
                                                                 digest: priorDigest, range: range)
        }
        let anchors = try ([primaryAnchor] + additionalAnchorDigests.map { digest in
            let (bundle, anchor, shot) = try trackingAnchor(clip: clip, asset: asset, regionID: regionID,
                                                           digest: digest, range: range)
            guard bundle.maskTrackID == prior.maskTrackID, bundle.binding == prior.binding,
                  bundle.size == prior.size, shot == priorShot else { throw MaskBundleError.sourceMismatch }
            return anchor
        }).sorted { $0.sampleIndex < $1.sampleIndex }
        guard Set(anchors.map(\.sampleIndex)).count == anchors.count, let source = asset.sourceRange,
              let index = asset.frameIndexDigest else { throw MaskBundleError.sourceMismatch }
        let occurrence = try clipSourceRange(clipID: clipID)
        guard occurrence.start <= range.start, range.end <= occurrence.end,
              priorShot.start <= range.start, range.end <= priorShot.end else {
            throw PersistenceError.invalid("Select frames within the approved tracking shot and occurrence.")
        }
        if let liveShotMap = try currentShotMap(projectID: projectID, clipID: clipID) {
            guard liveShotMap.shots.contains(where: { $0.range.start <= range.start && range.end <= $0.range.end }) else {
                throw PersistenceError.invalid("Select frames within one current shot.")
            }
        }
        guard try TrackingChunkBudget.coversAtMost120Seconds(range) else {
            throw PersistenceError.invalid("Tracking covers at most 120 source seconds per chunk.")
        }
        let indexBytes = try artifact(digest: index)
        let times = try Self.verifyFrameIndex(indexBytes, sourceRange: source)
        let after = range.end == source.end ? times.count : times.firstIndex(of: range.end)
        guard let first = times.firstIndex(of: range.start), let after, first < after, after - first == proxies.count,
              after <= TrackingChunkBudget.maximumSourceSamples,
              proxies.count <= TrackingChunkBudget.maximumFrames(size: prior.size, seedPlanes: cached == nil ? anchors.count : 2),
              byteLengths.allSatisfy({ $0 == prior.size.width * prior.size.height * 16 }) else {
            throw PersistenceError.invalid("Tracking proxies must cover exactly the indexed source interval at mask resolution.")
        }
        guard try db.query("SELECT id FROM mask_revisions WHERE id=?", [.uuid(revisionID)]).isEmpty else {
            throw PersistenceError.conflict("Mask revision ID is already bound.")
        }
        let revisions = try trackingRevisionDigests(prior.maskTrackID)
        let existing = try matchingTrackingPublications(project: project, clip: clip, regionID: regionID,
            priorDigest: priorDigest, range: range, sequenceRange: sequenceRange,
            additionalAnchorDigests: additionalAnchorDigests, workerBuildDigest: workerBuildDigest)
        guard existing.isEmpty else { throw PersistenceError.conflict("A tracked proposal already uses this prior revision and interval.") }

        let indexed = try CanonicalJSON.decode(TrackingFrameDurations.self, from: indexBytes)
        let frames = (first..<after).map { MaskFrameIdentity(sampleIndex: $0, pts: times[$0]) }
        let rows: [JSONValue] = try frames.enumerated().map { offset, frame in
            let pts = try CanonicalJSON.value(frame.pts)
            let image: JSONValue = .object([
                "artifact": references[offset], "width": .number(Double(prior.size.width)),
                "height": .number(Double(prior.size.height)), "profile_id": .string(asset.profile.rawValue),
                "sample_encoding": .string("working_linear"), "source_time": pts,
                "linear_provenance": .object(["source_sha256": .string(asset.sha256),
                                               "conversion_version": .string("tg-color-1"), "source_time": pts])
            ])
            return .object(["sample_index": .number(Double(frame.sampleIndex)), "pts": pts, "image": image,
                            "duration": try CanonicalJSON.value(indexed.samples[frame.sampleIndex].duration)])
        }
        var seeds = try anchors.map { anchor in
            WorkerInput(filename: "anchor-\(anchor.sampleIndex).u16le", bytes: try artifact(digest: anchor.maskBlobSHA256),
                        mediaType: "application/x-themegrade-mask-u16le", role: "mask")
        }
        var anchorReferences: [JSONValue] = zip(anchors, seeds).map { anchor, seed in
            .object(["sample_index": .number(Double(anchor.sampleIndex)), "mask": seed.reference,
                     "review_event_id": anchor.provenance.reviewEventID.map(JSONValue.uuid) ?? .null])
        }
        if let cached, case let .object(reference) = anchorReferences[0] {
            let confidence = WorkerInput(filename: "anchor-confidence.u16le", bytes: try artifact(digest: cached.sample.confidenceBlobSHA256),
                                         mediaType: "application/x-themegrade-mask-u16le", role: "mask")
            var cachedReference = reference
            cachedReference["cached_sample"] = .object([
                "confidence": confidence.reference, "frame_confidence": .number(cached.sample.frameConfidence),
                "provenance": try CanonicalJSON.value(cached.sample.provenance),
                "approved_origin_index": .number(Double(cached.approvedOrigin))
            ])
            seeds.append(confidence)
            anchorReferences[0] = .object(cachedReference)
        }
        let payload: JSONValue = .object([
            "frame_index_digest": .string(index), "orientation_transform_digest": .string(prior.binding.orientationTransformDigest),
            "mask_track_id": .uuid(prior.maskTrackID), "revision_id": .uuid(revisionID),
            "source_width": .number(Double(asset.width)), "source_height": .number(Double(asset.height)),
            "width": .number(Double(prior.size.width)), "height": .number(Double(prior.size.height)),
            "feather_radius_px": .number(0), "tracker": .object(["adapter_id": .string("farneback_v1")]),
            "frames": .array(rows), "anchors": .array(anchorReferences),
            "invisible_spans": .array([])
        ])
        return TrackedMaskPlan(clip: clip, project: project, expectation: MaskTrackingExpectation(binding: prior.binding,
            trackID: prior.maskTrackID, revisionID: revisionID, size: prior.size, featherRadiusPx: 0,
            frames: frames, inputProfile: asset.profile), anchors: anchors, additionalAnchorDigests: additionalAnchorDigests,
            cachedAnchor: cached, trackRevisions: revisions, sourceRange: range, payload: payload, inputs: proxies + seeds)
    }

    private func trackingRevisionDigests(_ trackID: UUID) throws -> [String] {
        try db.query("SELECT manifest_sha256 FROM mask_revisions WHERE mask_track_id=? ORDER BY manifest_sha256",
                     [.uuid(trackID)]).map { try $0.text("manifest_sha256") }
    }

    private func trackingContextIsCurrent(_ plan: TrackedMaskPlan) throws -> Bool {
        try project(id: plan.project.id) == plan.project && clip(id: plan.clip.id) == plan.clip
            && trackingRevisionDigests(plan.expectation.trackID) == plan.trackRevisions
    }

    func trackingAnchor(clip: ClipRecord, asset: AssetRecord, regionID: UUID, digest: String,
                                range: RationalRange) throws -> (MaskBundle, MaskBundleSample, RationalRange) {
        let row = try required(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=? AND r.manifest_sha256=?",
            [.uuid(regionID), .uuid(clip.id), .text(digest)], label: "Tracking anchor")
        let bundle = try maskBundle(row)
        guard bundle.creationMethod == .manual, bundle.featherRadiusPx == 0, bundle.reviewState == .approved,
              let anchor = bundle.samples.first, range.start <= anchor.pts, anchor.pts < range.end else {
            throw PersistenceError.invalid("Tracking needs an approved, unfeathered manual anchor in the same occurrence and shot.")
        }
        _ = try authenticateMaskForFinalExport(projectID: clip.projectID, clipID: clip.id, mappingID: clip.mappingID,
            regionID: regionID, manifestDigest: digest, sourceBinding: bundle.binding, sourceRange: maskRange(row))
        guard bundle.binding.sourceAssetID == asset.id else { throw MaskBundleError.sourceMismatch }
        return (bundle, anchor, try maskRange(row, prefix: "shot_"))
    }

    func trackingSequenceCheckpoint(project: ProjectRecord, clip: ClipRecord, regionID: UUID,
                                    approvedAnchorDigest: String, additionalAnchorDigests: [String],
                                    firstRange: RationalRange, fullRange: RationalRange,
                                    workerBuildDigest: String) throws -> UUID? {
        let compatible = try matchingTrackingPublications(project: project, clip: clip, regionID: regionID,
            priorDigest: approvedAnchorDigest, range: firstRange, sequenceRange: fullRange,
            additionalAnchorDigests: additionalAnchorDigests, workerBuildDigest: workerBuildDigest).filter { stored in
                stored.snapshot["request"]?["cached_boundary_sample_index"] == nil
                    && stored.snapshot["request"]?["tracking_sequence_id"] == .uuid(stored.record.revisionID)
            }
        guard compatible.count <= 1 else { throw PersistenceError.corrupt("Tracking has conflicting saved checkpoints.") }
        return compatible.first?.record.revisionID
    }

    private func matchingTrackingPublications(project: ProjectRecord, clip: ClipRecord, regionID: UUID, priorDigest: String,
                                              range: RationalRange, sequenceRange: RationalRange?,
                                              additionalAnchorDigests: [String], workerBuildDigest: String)
        throws -> [StoredTrackedMaskPublication] {
        let span = try Self.indexedRange(range)
        let rows = try db.query(Self.maskRevisionRows + """
            JOIN blob_edges e ON e.parent_sha256=r.manifest_sha256 AND e.role='tracking_prior_revision'
            WHERE g.id=? AND g.clip_instance_id=? AND e.child_sha256=? AND r.start_ticks=? AND r.end_ticks=? AND r.timescale=?
            """, [.uuid(regionID), .uuid(clip.id), .text(priorDigest), .int(span.start), .int(span.end), .int(span.scale)])
        let sequence = try sequenceRange.map { try CanonicalJSON.value($0) }
        return try rows.compactMap { row in
            let bundle = try maskBundle(row)
            guard bundle.workerBuildDigest == workerBuildDigest else { return nil }
            let stored = try readTrackedMask(row, bundle: bundle)
            guard stored.snapshot["request"]?["tracking_sequence_range"] == sequence,
                  stored.additionalAnchorDigests == additionalAnchorDigests,
                  Self.matchesTrackingContext(stored, project: project, clip: clip) else { return nil }
            return stored
        }
    }

    func cachedTrackingAnchor(project: ProjectRecord, clip: ClipRecord, regionID: UUID, digest: String,
                              sampleIndex: Int, range: RationalRange, sequenceRange: RationalRange?,
                              sequenceID: UUID?) throws -> CachedTrackingAnchor {
        let row = try required(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=? AND r.manifest_sha256=?",
            [.uuid(regionID), .uuid(clip.id), .text(digest)], label: "Tracking boundary checkpoint")
        let bundle = try maskBundle(row)
        let checkpoint = try readTrackedMask(row, bundle: bundle)
        guard let sequenceRange, let sequenceID,
              checkpoint.snapshot["request"]?["tracking_sequence_id"] == .uuid(sequenceID),
              try checkpoint.snapshot["request"]?["tracking_sequence_range"] == CanonicalJSON.value(sequenceRange),
              Self.matchesTrackingContext(checkpoint, project: project, clip: clip),
              bundle.binding.sourceAssetID == clip.sourceAssetID, bundle.featherRadiusPx == 0 else {
            throw PersistenceError.conflict("The saved tracking boundary belongs to a different occurrence or project context.")
        }
        let (sample, origin) = try cachedTrackingSample(bundle, stored: checkpoint, sampleIndex: sampleIndex, nextRange: range)
        return try CachedTrackingAnchor(bundle: bundle, sample: sample, approvedOrigin: origin,
                                       shot: maskRange(row, prefix: "shot_"))
    }

    private func cachedTrackingSample(_ bundle: MaskBundle, stored: StoredTrackedMaskPublication, sampleIndex: Int,
                                      nextRange: RationalRange) throws -> (MaskBundleSample, Int) {
        guard bundle.creationMethod == .farnebackV1, bundle.reviewState != .approved,
              let first = bundle.samples.first, let last = bundle.samples.last else {
            throw PersistenceError.corrupt("Tracking boundary checkpoint is not a published tracker result.")
        }
        let prior = stored.record.sourceRange
        let sample: MaskBundleSample
        if last.sampleIndex == sampleIndex, last.pts == nextRange.start, prior.end < nextRange.end {
            sample = last
        } else if first.sampleIndex == sampleIndex, nextRange.start < prior.start,
                  nextRange.end == (bundle.samples.dropFirst().first?.pts ?? prior.end) {
            sample = first
        } else {
            throw PersistenceError.corrupt("Tracking chunks must overlap at one exact boundary sample.")
        }
        let spans = try trackingReviewSpans(stored.record.reviewSpans, frames: bundle.samples.map(\.frame), range: prior)
        guard sample.visibility == .visible, sample.frameConfidence >= 0.80,
              !spans.contains(where: { $0.frames.contains(sampleIndex) && $0.reasons.contains { $0 != "periodic_checkpoint" } }),
              let anchorIndex = sample.provenance.anchorSampleIndices.first else {
            throw PersistenceError.invalid("Tracking stopped at an uncertain boundary. Review the saved chunk before tracking further.")
        }
        let previousCache = stored.snapshot["request"]?["cached_boundary_sample_index"]
        if Self.trackingInteger(previousCache) == anchorIndex, sample.provenance.kind == .propagated {
            let origin = stored.snapshot["payload"]?["anchors"]?.arrayValue?.first?["cached_sample"]?["approved_origin_index"]
            guard let index = Self.trackingInteger(origin) else {
                throw PersistenceError.corrupt("Tracking checkpoint lost its approved anchor origin.")
            }
            return (sample, index)
        }
        return (sample, anchorIndex)
    }

    private func checkCachedTracker(_ bundle: MaskBundle, against prior: MaskBundle) throws {
        guard bundle.creationVersion == prior.creationVersion, bundle.workerBuildDigest == prior.workerBuildDigest,
              bundle.adapterConfigDigest == prior.adapterConfigDigest else {
            throw PersistenceError.conflict("The tracker build or configuration changed since the saved boundary.")
        }
    }

    private static func trackingInteger(_ value: JSONValue?) -> Int? {
        guard case let .number(number)? = value, let index = Int(exactly: number),
              (0..<TrackingChunkBudget.maximumSourceSamples).contains(index) else { return nil }
        return index
    }

    private static func matchesTrackingContext(_ stored: StoredTrackedMaskPublication, project: ProjectRecord,
                                               clip: ClipRecord) -> Bool {
        stored.record.job.projectRevision == project.revision && stored.mappingID == clip.mappingID
            && stored.snapshot["base_grade_version_id"] == .uuid(clip.workingGradeID)
            && stored.snapshot["theme_id"] == .uuid(project.themeID)
            && stored.snapshot["theme_version_id"] == .uuid(project.themeVersionID)
    }

    private static func matchesTrackingSequence(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        let context = ["clip_mapping_version_id", "base_grade_version_id", "theme_id", "theme_version_id"]
        let request = ["project_id", "project_revision", "clip_instance_id", "region_id",
                       "tracking_sequence_id", "tracking_sequence_range"]
        return lhs["request"]?["tracking_sequence_id"] != nil && lhs["request"]?["tracking_sequence_range"] != nil
            && context.allSatisfy { lhs[$0] == rhs[$0] }
            && request.allSatisfy { lhs["request"]?[$0] == rhs["request"]?[$0] }
    }

    private func checkTrackedAnchors(_ bundle: MaskBundle, against anchors: [MaskBundleSample]) throws {
        var right = 0
        for sample in bundle.samples {
            if right < anchors.count, sample.frame == anchors[right].frame {
                guard sample == anchors[right] else { throw PersistenceError.corrupt("Tracking changed a reviewed anchor.") }
                right += 1
                continue
            }
            let provenance = sample.provenance
            let anchor: MaskBundleSample?
            switch provenance.direction {
            case .forward: anchor = right > 0 ? anchors[right - 1] : nil
            case .backward: anchor = right < anchors.count ? anchors[right] : nil
            case .none: anchor = nil
            }
            guard let anchor, provenance.kind == .propagated, provenance.anchorSampleIndices == [anchor.sampleIndex],
                  provenance.reviewEventID == nil, sample.visibility != .invisible else {
                throw PersistenceError.corrupt("Tracked frame does not use its frozen review anchor.")
            }
        }
        guard right == anchors.count else { throw PersistenceError.corrupt("Tracking omitted a reviewed anchor.") }
    }

    private func publishTrackedMask(_ output: CapturedTrackedMask, ticket: JobTicket, plan: TrackedMaskPlan,
                                    snapshot: Data, sourceIsCurrent: Bool, requestDigest: String, regionID: UUID,
                                    priorDigest: String) throws -> SavedTrackedMask? {
        try locked {
            try db.transaction {
                let state = try jobState(ticket)
                if state.terminal { return nil }
                guard try jobInput(ticket) == snapshot, state == .running || state == .cancelRequested else {
                    throw PersistenceError.conflict("Tracking job does not own this frozen input.")
                }
                let now = Self.timestamp()
                if state == .cancelRequested || Task.isCancelled {
                    try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .cancelled, now: now)
                    return nil
                }
                guard sourceIsCurrent, try trackingContextIsCurrent(plan) else {
                    try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .stale, now: now)
                    return nil
                }

                let bundle = output.bundle
                let planeLength = Int64(bundle.size.width * bundle.size.height * 2)
                for digest in bundle.dependencyDigests {
                    try prepareBlobPublication(digest)
                    try db.execute("""
                        INSERT OR IGNORE INTO blob_records(sha256,byte_length,media_type,role,created_at)
                        VALUES(?,?,'application/octet-stream','tracked_mask_plane',?)
                        """, [.text(digest), .int(planeLength), .text(now)])
                }
                let manifest = try register(output.manifest, mediaType: "application/json", role: "mask_bundle", at: now)
                let tracker = try register(output.trackerConfig, mediaType: "application/json", role: "mask_adapter_config", at: now)
                let provenance = try registerJSON(JSONValue.object([
                    "schema_version": .string("1.0.0"), "job_id": .uuid(ticket.jobID), "attempt_id": .uuid(ticket.attemptID),
                    "project_id": .uuid(plan.project.id), "project_revision": .string(String(plan.project.revision)),
                    "clip_instance_id": .uuid(plan.clip.id), "clip_mapping_version_id": .uuid(plan.clip.mappingID),
                    "region_id": .uuid(regionID), "revision_id": .uuid(bundle.revisionID),
                    "prior_manifest_sha256": .string(priorDigest), "manifest_sha256": .string(manifest),
                    "snapshot_sha256": .string(ContentDigest.sha256(snapshot)), "request_sha256": .string(requestDigest),
                    "source_range": try CanonicalJSON.value(plan.sourceRange), "review_spans": .array(output.reviewSpans)
                ]), role: "tracked_mask_publication", at: now)
                for sample in bundle.samples {
                    try edge(manifest, sample.maskBlobSHA256, role: "mask_coverage")
                    try edge(manifest, sample.confidenceBlobSHA256, role: "mask_confidence")
                }
                try edge(manifest, tracker, role: "mask_adapter_config")
                try edge(manifest, bundle.binding.frameIndexDigest, role: "frame_index")
                try edge(manifest, bundle.binding.orientationTransformDigest, role: "orientation_transform")
                try edge(manifest, priorDigest, role: "tracking_prior_revision")
                for digest in plan.additionalAnchorDigests {
                    try edge(manifest, digest, role: "tracking_additional_anchor")
                }
                try edge(manifest, provenance, role: "tracked_mask_publication")
                try edge(provenance, ContentDigest.sha256(snapshot), role: "tracking_job_snapshot")
                let span = try Self.indexedRange(plan.sourceRange)
                try db.execute("""
                    INSERT INTO mask_revisions(id,mask_track_id,manifest_sha256,start_ticks,end_ticks,timescale,created_at)
                    VALUES(?,?,?,?,?,?,?)
                    """, [.uuid(bundle.revisionID), .uuid(bundle.maskTrackID), .text(manifest), .int(span.start),
                          .int(span.end), .int(span.scale), .text(now)])
                try faultInjector?(.beforeCommandCommit)
                try updateJob(jobID: ticket.jobID, attemptID: ticket.attemptID, state: .succeeded, now: now, output: manifest)
                return SavedTrackedMask(revisionID: bundle.revisionID, priorManifestDigest: priorDigest,
                    manifestDigest: manifest, sourceRange: plan.sourceRange, reviewState: bundle.reviewState,
                    reviewSpans: output.reviewSpans, job: ticket)
            }
        }
    }

    private func trackedMaskRow(projectID: UUID, clipID: UUID, regionID: UUID, revisionID: UUID) throws -> SQLRow? {
        _ = try requireClip(clipID, projectID: projectID)
        return try db.query(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=? AND r.id=?",
                            [.uuid(regionID), .uuid(clipID), .uuid(revisionID)]).first
    }

    private func trackedMaskReplay(projectID: UUID, clipID: UUID, regionID: UUID, revisionID: UUID,
                                   requestDigest: String, expectedWorkerBuildDigest: String?) throws -> SavedTrackedMask? {
        guard let row = try trackedMaskRow(projectID: projectID, clipID: clipID, regionID: regionID,
                                           revisionID: revisionID) else { return nil }
        let bundle = try maskBundle(row)
        guard bundle.creationMethod == .farnebackV1, bundle.reviewState != .approved else {
            throw PersistenceError.conflict("Mask revision ID is already bound.")
        }
        let saved = try readTrackedMask(row, bundle: bundle)
        guard saved.request == requestDigest else {
            throw PersistenceError.conflict("Tracking input changed for this mask revision ID.")
        }
        if let expectedWorkerBuildDigest, bundle.workerBuildDigest != expectedWorkerBuildDigest {
            throw PersistenceError.conflict("The tracker build changed for this mask revision ID.")
        }
        return saved.record
    }

    func verifyStoredTrackedMask(_ row: SQLRow, bundle: MaskBundle) throws {
        let stored = try readTrackedMask(row, bundle: bundle)
        let saved = stored.record
        let byteLength = bundle.size.width * bundle.size.height * 2
        for digest in bundle.dependencyDigests {
            guard try artifact(digest: digest).count == byteLength else { throw MaskBundleError.planeDigestMismatch }
        }
        let anchors: [MaskBundleSample]
        if let boundary = stored.snapshot["request"]?["cached_boundary_sample_index"] {
            let priorRow = try required(Self.maskRevisionRows + "WHERE g.id=? AND g.clip_instance_id=? AND r.manifest_sha256=?",
                [.uuid(row.id("region_id")), .uuid(row.id("clip_instance_id")), .text(saved.priorManifestDigest)],
                label: "Tracking boundary checkpoint")
            let prior = try maskBundle(priorRow)
            let checkpoint = try readTrackedMask(priorRow, bundle: prior)
            guard let index = Self.trackingInteger(boundary), stored.additionalAnchorDigests.isEmpty,
                  prior.binding == bundle.binding, prior.maskTrackID == bundle.maskTrackID,
                  prior.size == bundle.size, Self.matchesTrackingSequence(stored.snapshot, checkpoint.snapshot) else {
                throw PersistenceError.corrupt("Tracking continuation does not match its prior checkpoint.")
            }
            let (sample, origin) = try cachedTrackingSample(prior, stored: checkpoint, sampleIndex: index,
                                                            nextRange: saved.sourceRange)
            let payload = stored.snapshot["payload"]?["anchors"]?.arrayValue
            let cache = payload?.first?["cached_sample"]
            guard payload?.count == 1, payload?.first?["sample_index"] == .number(Double(index)),
                  payload?.first?["mask"]?["sha256"] == .string(sample.maskBlobSHA256),
                  cache?["confidence"]?["sha256"] == .string(sample.confidenceBlobSHA256),
                  cache?["frame_confidence"] == .number(sample.frameConfidence),
                  try cache?["provenance"] == CanonicalJSON.value(sample.provenance),
                  cache?["approved_origin_index"] == .number(Double(origin)) else {
                throw PersistenceError.corrupt("Tracking continuation changed its frozen boundary sample.")
            }
            try checkCachedTracker(bundle, against: prior)
            anchors = [sample]
        } else {
            anchors = try ([saved.priorManifestDigest] + stored.additionalAnchorDigests).map { digest in
                let prior = try MaskBundle.decode(artifact(digest: digest))
                guard prior.binding == bundle.binding, prior.maskTrackID == bundle.maskTrackID,
                      prior.creationMethod == .manual, prior.reviewState == .approved, let anchor = prior.samples.first else {
                    throw MaskBundleError.sourceMismatch
                }
                return anchor
            }.sorted { $0.sampleIndex < $1.sampleIndex }
        }
        try checkTrackedAnchors(bundle, against: anchors)
    }

    private func trackedDependency(_ parent: String, role: String) throws -> String {
        let rows = try db.query("SELECT child_sha256 FROM blob_edges WHERE parent_sha256=? AND role=?",
                                [.text(parent), .text(role)])
        guard rows.count == 1, let row = rows.first else {
            throw PersistenceError.corrupt("Tracked mask is missing its \(role) dependency.")
        }
        return try row.text("child_sha256")
    }

    func readTrackedMask(_ row: SQLRow, bundle: MaskBundle) throws -> StoredTrackedMaskPublication {
        let manifest = try row.text("manifest_sha256")
        let provenance = try trackedDependency(manifest, role: "tracked_mask_publication")
        let snapshotDigest = try trackedDependency(provenance, role: "tracking_job_snapshot")
        let prior = try trackedDependency(manifest, role: "tracking_prior_revision")
        let bytes = try artifact(digest: provenance)
        let metadata = try CanonicalJSON.decode(JSONValue.self, from: bytes)
        let clipID = try row.id("clip_instance_id")
        let clip = try retainedClipBinding(clipID)
        let regionID = try row.id("region_id")
        let revisionID = try row.id("id")
        let range = try maskRange(row)
        let wireRange = try CanonicalJSON.value(range)
        guard try CanonicalJSON.encode(metadata) == bytes, metadata["schema_version"] == .string("1.0.0"),
              metadata["manifest_sha256"] == .string(manifest), metadata["revision_id"] == .uuid(revisionID),
              metadata["region_id"] == .uuid(regionID), metadata["clip_instance_id"] == .uuid(clipID),
              metadata["project_id"] == .uuid(clip.projectID), metadata["source_range"] == wireRange,
              metadata["prior_manifest_sha256"] == .string(prior), metadata["snapshot_sha256"] == .string(snapshotDigest),
              bundle.revisionID == revisionID, try bundle.maskTrackID == row.id("mask_track_id"),
              bundle.binding.sourceAssetID == clip.sourceAssetID,
              let mapping = metadata["clip_mapping_version_id"]?.stringValue,
              let revisionText = metadata["project_revision"]?.stringValue, let revision = Int64(revisionText),
              let job = metadata["job_id"]?.stringValue, let attempt = metadata["attempt_id"]?.stringValue,
              let requestDigest = metadata["request_sha256"]?.stringValue, ContentStore.isDigest(requestDigest),
              let spans = metadata["review_spans"]?.arrayValue,
              bundle.reviewState == (spans.isEmpty ? .proposed : .needsReview) else {
            throw PersistenceError.corrupt("Tracked mask publication does not match its stored revision.")
        }
        let mappingID = try UUIDv7.parse(mapping)
        _ = try clipMappingDigest(clipID: clipID, mappingID: mappingID)
        let snapshotBytes = try artifact(digest: snapshotDigest)
        let snapshot = try CanonicalJSON.decode(JSONValue.self, from: snapshotBytes)
        guard let request = snapshot["request"], let payload = snapshot["payload"],
              snapshot["schema_version"] == .string("1.0.0"),
              snapshot["clip_mapping_version_id"] == .string(mapping),
              try ContentDigest.sha256(CanonicalJSON.encode(request)) == requestDigest,
              request["project_id"] == .uuid(clip.projectID), request["project_revision"] == .string(revisionText),
              request["clip_instance_id"] == .uuid(clipID), request["source_range"] == wireRange,
              request["region_id"] == .uuid(regionID), request["revision_id"] == .uuid(revisionID),
              request["prior_manifest_sha256"] == .string(prior),
              payload["frame_index_digest"] == .string(bundle.binding.frameIndexDigest),
              payload["orientation_transform_digest"] == .string(bundle.binding.orientationTransformDigest),
              payload["mask_track_id"] == .uuid(bundle.maskTrackID), payload["revision_id"] == .uuid(revisionID) else {
            throw PersistenceError.corrupt("Tracked mask does not match its frozen job snapshot.")
        }
        if let sequence = request["tracking_sequence_id"]?.stringValue,
           let declaredRange = request["tracking_sequence_range"] {
            let sequenceID = try UUIDv7.parse(sequence)
            let sequenceRange = try CanonicalJSON.decode(RationalRange.self, from: CanonicalJSON.encode(declaredRange))
            let cached = request["cached_boundary_sample_index"]
            guard sequenceRange.start <= range.start, range.end <= sequenceRange.end, range != sequenceRange,
                  cached == nil ? revisionID == sequenceID : Self.trackingInteger(cached) != nil && revisionID != sequenceID else {
                throw PersistenceError.corrupt("Tracking chunk does not fit its saved sequence.")
            }
        } else if request["tracking_sequence_id"] != nil || request["tracking_sequence_range"] != nil
                    || request["cached_boundary_sample_index"] != nil {
            throw PersistenceError.corrupt("Tracking chunk has an incomplete sequence binding.")
        }
        let additional = try db.query("""
            SELECT child_sha256 FROM blob_edges WHERE parent_sha256=? AND role='tracking_additional_anchor' ORDER BY child_sha256
            """, [.text(manifest)]).map { try $0.text("child_sha256") }
        let expectedAdditional: JSONValue? = additional.isEmpty ? nil : .array(additional.map(JSONValue.string))
        guard request["additional_anchor_manifest_sha256s"] == expectedAdditional else {
            throw PersistenceError.corrupt("Tracked mask does not match its additional review anchors.")
        }
        let ticket = try JobTicket(jobID: UUIDv7.parse(job), attemptID: UUIDv7.parse(attempt),
                                   projectID: clip.projectID, projectRevision: revision, method: "mask.track")
        // Portable project bundles preserve the immutable snapshot and omit runtime job rows.
        if let native = try db.query("SELECT latest_attempt_id,output_sha256 FROM jobs WHERE id=?", [.uuid(ticket.jobID)]).first {
            guard try native.id("latest_attempt_id") == ticket.attemptID, try native.text("output_sha256") == manifest,
                  try jobState(ticket) == .succeeded, try jobInput(ticket) == snapshotBytes else {
                throw PersistenceError.corrupt("Tracked mask does not match its succeeded native job.")
            }
        }
        return StoredTrackedMaskPublication(record: SavedTrackedMask(revisionID: bundle.revisionID,
            priorManifestDigest: prior, manifestDigest: manifest, sourceRange: range, reviewState: bundle.reviewState,
            reviewSpans: spans, job: ticket), request: requestDigest, mappingID: mappingID,
            additionalAnchorDigests: additional, snapshot: snapshot)
    }
}

private struct TrackingFrameDurations: Decodable {
    struct Sample: Decodable { let duration: RationalTime }
    let samples: [Sample]
}
