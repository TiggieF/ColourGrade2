import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence
import ThemeGradePlanning

extension AnalysisWorkflow {
    /// Proxy bytes are ordered, oriented working-linear RGBA32LE at the approved anchor's raster size.
    package func trackMaskChunk(
        projectID: UUID, expectedRevision: Int64, clipID: UUID, regionID: UUID, priorManifestDigest: String,
        revisionID: UUID, sourceRange: RationalRange, workingLinearProxies: [Data],
        additionalAnchorManifestDigests: [String] = [], cachedBoundarySampleIndex: Int? = nil,
        sequenceRange: RationalRange? = nil, sequenceID: UUID? = nil, expectedWorkerBuildDigest: String? = nil
    ) throws -> SavedTrackedMask {
        let admission = try state.beginTrackedMask(projectID: projectID, expectedRevision: expectedRevision,
            clipID: clipID, regionID: regionID, priorManifestDigest: priorManifestDigest, revisionID: revisionID,
            sourceRange: sourceRange, workingLinearProxies: workingLinearProxies,
            additionalAnchorManifestDigests: additionalAnchorManifestDigests,
            cachedBoundarySampleIndex: cachedBoundarySampleIndex, sequenceRange: sequenceRange, sequenceID: sequenceID,
            expectedWorkerBuildDigest: expectedWorkerBuildDigest, resolveWorkerDigest: worker.sourceImplementationDigest)
        switch admission {
        case .replay(let saved):
            return saved
        case .pending(let pending):
            return try run(pending.ticket, failure: "Mask tracking failed") {
                try state.validateTrackingRequest(scope: pending.scope, payload: pending.payload,
                                                  expectation: pending.expectation)
                return try worker.runMaskTracking(scope: pending.scope, payload: pending.payload,
                                                   inputs: pending.inputs) { response, attempt in
                    try Task.checkCancellation()
                    return try state.completeTrackedMask(pending, response: response, at: attempt)
                }
            }
        }
    }

    /// Each completed chunk is independently reviewable. Repeating a request
    /// reuses verified chunks and resumes at the first unfinished boundary.
    package func trackMaskRange(
        projectID: UUID, expectedRevision: Int64, clipID: UUID, regionID: UUID, approvedAnchorDigest: String,
        revisionID: UUID, sourceRange: RationalRange, additionalAnchorManifestDigests: [String] = [],
        chunkFrameLimit: Int = 7_200,
        prepare: (Range<Int>, RationalRange, MaskRasterSize) async throws -> [Data]
    ) async throws -> [SavedTrackedMask] {
        let schedule = try state.prepareTrackingSchedule(projectID: projectID, expectedRevision: expectedRevision,
            clipID: clipID, regionID: regionID, approvedAnchorDigest: approvedAnchorDigest, revisionID: revisionID,
            sourceRange: sourceRange, additionalAnchorManifestDigests: additionalAnchorManifestDigests,
            chunkFrameLimit: chunkFrameLimit, resolveWorkerDigest: worker.sourceImplementationDigest)
        let multiple = schedule.chunks.count > 1
        var saved: [SavedTrackedMask] = []
        for (index, chunk) in schedule.chunks.enumerated() {
            try state.checkTrackingRangeContext(schedule.project, clip: schedule.clip)
            let prior = chunk.predecessor.map { saved[$0].manifestDigest } ?? approvedAnchorDigest
            let extras = chunk.predecessor == nil ? additionalAnchorManifestDigests : []
            let chunkID = index == 0 ? schedule.sequenceID
                : try ProjectCoordinator.trackingContinuationID(schedule.sequenceID, index: index)
            if let boundary = chunk.boundary {
                try state.checkTrackingBoundary(schedule, regionID: regionID, priorDigest: prior, sample: boundary,
                                                range: chunk.sourceRange, sequenceRange: sourceRange)
            }
            let proxies = try await prepare(chunk.frames, chunk.sourceRange, schedule.size)
            try state.checkTrackingRangeContext(schedule.project, clip: schedule.clip)
            let result = try trackMaskChunk(projectID: projectID, expectedRevision: expectedRevision,
                clipID: clipID, regionID: regionID, priorManifestDigest: prior, revisionID: chunkID,
                sourceRange: chunk.sourceRange, workingLinearProxies: proxies, additionalAnchorManifestDigests: extras,
                cachedBoundarySampleIndex: chunk.boundary, sequenceRange: multiple ? sourceRange : nil,
                sequenceID: multiple ? schedule.sequenceID : nil, expectedWorkerBuildDigest: schedule.workerBuildDigest)
            saved.append(result)
        }
        return saved.sorted { $0.sourceRange.start < $1.sourceRange.start }
    }
}
