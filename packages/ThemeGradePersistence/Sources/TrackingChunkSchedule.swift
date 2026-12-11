import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePlanning

enum TrackingChunkBudget {
    static let maximumSourceSamples = 108_000

    static func maximumFrames(size: MaskRasterSize, seedPlanes: Int) -> Int {
        let bytesPerPixel = 16 + 4 + 4 // Proxies, output coverage/confidence, and reverse scratch.
        let pixelCount = size.width * size.height
        let bytesForSeeds = seedPlanes * pixelCount * 2
        let availableBytes = AnalysisHostWire.stagingLimit - bytesForSeeds - 8 * 1_024 * 1_024
        // The capability manifest reserves 256 bytes per file reference and 512 for its envelope.
        let references = (AnalysisHostWire.manifestLimit - 512) / 256
        return min(7_200, AnalysisHostWire.inputLimit - seedPlanes, references - seedPlanes,
                   availableBytes / (pixelCount * bytesPerPixel))
    }

    static func coversAtMost120Seconds(_ range: RationalRange) throws -> Bool {
        let ticks = try ProjectCoordinator.indexedRange(range)
        let duration = ticks.end.subtractingReportingOverflow(ticks.start)
        return !duration.overflow && duration.partialValue <= 120 * ticks.scale
    }
}

private struct TrackingScheduledChunk {
    let frames: Range<Int>
    let sourceRange: RationalRange
    let predecessor: Int?
    let boundary: Int?
}

extension ProjectCoordinator {
    /// Publishes independently reviewable chunks with one shared presentation sample at each handoff.
    /// Repeating the same request reuses completed chunks after validating their frozen inputs.
    package func trackMaskRange(worker: WorkerClient, projectID: UUID, expectedRevision: Int64, clipID: UUID,
                                regionID: UUID, approvedAnchorDigest: String, revisionID: UUID,
                                sourceRange: RationalRange, additionalAnchorManifestDigests: [String] = [],
                                chunkFrameLimit: Int = 7_200,
                                prepare: (Range<Int>, RationalRange, MaskRasterSize) async throws -> [Data]) async throws
        -> [SavedTrackedMask] {
        try Task.checkCancellation()
        try Self.validateID(revisionID)
        let additional = additionalAnchorManifestDigests.sorted()
        guard ContentStore.isDigest(approvedAnchorDigest), additional.count <= 2,
              Set(additional).count == additional.count, !additional.contains(approvedAnchorDigest),
              additional.allSatisfy(ContentStore.isDigest), chunkFrameLimit >= 2 else {
            throw PersistenceError.invalid("Invalid tracking range or anchor selection.")
        }
        let (project, clip, size, schedule) = try locked { () -> (ProjectRecord, ClipRecord, MaskRasterSize, [TrackingScheduledChunk]) in
            let project = try self.project(id: projectID)
            guard project.revision == expectedRevision else {
                throw PersistenceError.stale(expected: expectedRevision, actual: project.revision)
            }
            let clip = try requireClip(clipID, projectID: projectID)
            let asset = try asset(id: clip.sourceAssetID)
            let (primary, anchor, shot) = try trackingAnchor(clip: clip, asset: asset, regionID: regionID,
                                                            digest: approvedAnchorDigest, range: sourceRange)
            let anchors = try [anchor] + additional.map { digest in
                let (bundle, sample, otherShot) = try trackingAnchor(clip: clip, asset: asset, regionID: regionID,
                                                                  digest: digest, range: sourceRange)
                guard bundle.binding == primary.binding, bundle.maskTrackID == primary.maskTrackID,
                      bundle.size == primary.size, otherShot == shot else { throw MaskBundleError.sourceMismatch }
                return sample
            }
            let occurrence = try clipSourceRange(clipID: clipID)
            guard Set(anchors.map(\.sampleIndex)).count == anchors.count,
                  occurrence.start <= sourceRange.start, sourceRange.end <= occurrence.end,
                  shot.start <= sourceRange.start, sourceRange.end <= shot.end,
                  let source = asset.sourceRange, let index = asset.frameIndexDigest else {
                throw PersistenceError.invalid("Select frames within the approved tracking shot and occurrence.")
            }
            if let shotMap = try currentShotMap(projectID: projectID, clipID: clipID) {
                guard shotMap.shots.contains(where: {
                    $0.range.start <= sourceRange.start && sourceRange.end <= $0.range.end
                }) else { throw PersistenceError.invalid("Select frames within one current shot.") }
            }
            let times = try Self.verifyFrameIndex(artifact(digest: index), sourceRange: source)
            let after = sourceRange.end == source.end ? times.count : times.firstIndex(of: sourceRange.end)
            guard let first = times.firstIndex(of: sourceRange.start), let after, after - first >= 2,
                  after <= TrackingChunkBudget.maximumSourceSamples else {
                throw PersistenceError.invalid("Select at least two supported frames at exact indexed source times.")
            }
            let schedule = try Self.trackingSchedule(times: times, sourceEnd: source.end, frames: first..<after,
                approvedAnchors: anchors.map(\.sampleIndex).sorted(), size: primary.size, limit: chunkFrameLimit)
            return (project, clip, primary.size, schedule)
        }

        let sequenceID: UUID
        let workerBuildDigest: String?
        if schedule.count > 1 {
            let digest = try worker.sourceImplementationDigest()
            workerBuildDigest = digest
            sequenceID = try locked {
                try trackingSequenceCheckpoint(project: project, clip: clip, regionID: regionID,
                    approvedAnchorDigest: approvedAnchorDigest, additionalAnchorDigests: additional,
                    firstRange: schedule[0].sourceRange, fullRange: sourceRange,
                    workerBuildDigest: digest)
            } ?? revisionID
        } else {
            sequenceID = revisionID
            workerBuildDigest = nil
        }

        var saved: [SavedTrackedMask] = []
        for (index, chunk) in schedule.enumerated() {
            try checkTrackingRangeContext(project, clip: clip)
            let prior = chunk.predecessor.map { saved[$0].manifestDigest } ?? approvedAnchorDigest
            let extras = chunk.predecessor == nil ? additional : []
            let chunkID = index == 0 ? sequenceID : try Self.trackingContinuationID(sequenceID, index: index)
            if let boundary = chunk.boundary {
                // Check before expensive decoding as well as under the per-job transaction's frozen context.
                _ = try locked {
                    try cachedTrackingAnchor(project: project, clip: clip, regionID: regionID, digest: prior,
                                             sampleIndex: boundary, range: chunk.sourceRange,
                                             sequenceRange: sourceRange, sequenceID: sequenceID)
                }
            }
            let proxies = try await prepare(chunk.frames, chunk.sourceRange, size)
            try checkTrackingRangeContext(project, clip: clip)
            let result = try trackMaskChunk(worker: worker, projectID: projectID, expectedRevision: expectedRevision,
                clipID: clipID, regionID: regionID, priorManifestDigest: prior, revisionID: chunkID,
                sourceRange: chunk.sourceRange, workingLinearProxies: proxies, additionalAnchorManifestDigests: extras,
                cachedBoundarySampleIndex: chunk.boundary,
                sequenceRange: schedule.count > 1 ? sourceRange : nil, sequenceID: schedule.count > 1 ? sequenceID : nil,
                expectedWorkerBuildDigest: workerBuildDigest)
            saved.append(result)
        }
        return saved.sorted { $0.sourceRange.start < $1.sourceRange.start }
    }

    private func checkTrackingRangeContext(_ original: ProjectRecord, clip: ClipRecord) throws {
        try Task.checkCancellation()
        guard try project(id: original.id) == original, try self.clip(id: clip.id) == clip else {
            throw PersistenceError.conflict("The video occurrence or project changed during tracking.")
        }
    }

    private static func trackingSchedule(times: [RationalTime], sourceEnd: RationalTime, frames: Range<Int>,
                                         approvedAnchors: [Int], size: MaskRasterSize, limit: Int) throws
        -> [TrackingScheduledChunk] {
        func sourceRange(_ start: Int, _ end: Int) throws -> RationalRange {
            try RationalRange(start: times[start], end: end == times.count ? sourceEnd : times[end])
        }
        let firstAnchor = approvedAnchors[0]
        let afterAnchors = approvedAnchors[approvedAnchors.count - 1] + 1
        let primaryLimit = min(limit, TrackingChunkBudget.maximumFrames(size: size, seedPlanes: approvedAnchors.count))
        let continuationLimit = min(limit, TrackingChunkBudget.maximumFrames(size: size, seedPlanes: 2))

        func earliestStart(endingAt end: Int, limit: Int) throws -> Int {
            for start in max(frames.lowerBound, end - limit)..<end {
                if (try? TrackingChunkBudget.coversAtMost120Seconds(sourceRange(start, end))) == true { return start }
            }
            throw PersistenceError.invalid("An exact indexed tracking range cannot fit the 120-second job budget.")
        }
        func farthestEnd(startingAt start: Int, limit: Int) throws -> Int {
            let last = min(frames.upperBound, start + limit)
            for end in stride(from: last, to: start, by: -1) {
                if (try? TrackingChunkBudget.coversAtMost120Seconds(sourceRange(start, end))) == true { return end }
            }
            throw PersistenceError.invalid("An exact indexed tracking range cannot fit the 120-second job budget.")
        }
        let start = try earliestStart(endingAt: afterAnchors, limit: primaryLimit)
        guard start <= firstAnchor else {
            throw PersistenceError.invalid("The interval between approved tracking anchors exceeds one job budget.")
        }
        let end = try farthestEnd(startingAt: start, limit: primaryLimit)
        var schedule = [try TrackingScheduledChunk(frames: start..<end, sourceRange: sourceRange(start, end),
                                                   predecessor: nil, boundary: nil)]
        var right = end
        var previous = 0
        while right < frames.upperBound {
            try Task.checkCancellation()
            let boundary = right - 1
            let next = try farthestEnd(startingAt: boundary, limit: continuationLimit)
            guard next > right else { throw PersistenceError.invalid("Adjacent samples exceed one tracking job budget.") }
            schedule.append(try TrackingScheduledChunk(frames: boundary..<next, sourceRange: sourceRange(boundary, next),
                                                       predecessor: previous, boundary: boundary))
            previous = schedule.count - 1
            right = next
        }
        var left = start
        previous = 0
        while left > frames.lowerBound {
            try Task.checkCancellation()
            let next = try earliestStart(endingAt: left + 1, limit: continuationLimit)
            guard next < left else { throw PersistenceError.invalid("Adjacent samples exceed one tracking job budget.") }
            schedule.append(try TrackingScheduledChunk(frames: next..<(left + 1), sourceRange: sourceRange(next, left + 1),
                                                       predecessor: previous, boundary: left))
            previous = schedule.count - 1
            left = next
        }
        return schedule
    }

    private static func trackingContinuationID(_ root: UUID, index: Int) throws -> UUID {
        let digest = ContentDigest.sha256(Data("mask-track-chunk-v1:\(root.uuidString.lowercased()):\(index)".utf8))
        let prefix = root.uuidString.lowercased().prefix(13)
        return try UUIDv7.parse("\(prefix)-7\(digest.prefix(3))-8\(digest.dropFirst(3).prefix(3))-\(digest.dropFirst(6).prefix(12))")
    }
}
