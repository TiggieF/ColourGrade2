import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

enum VideoMaskTracking {
    struct Request: Sendable {
        let projectID: UUID
        let expectedRevision: Int64
        let clip: ClipRecord
        let anchor: ManualMaskFrame
        let regionID: UUID
        let priorManifestDigest: String
        let sourceRange: RationalRange
        let revisionID: UUID
        var additionalAnchorManifestDigests: [String] = []
    }

    // Tracking uses the coordinator's locked database and atomic content-store paths.
    // Sharing that instance avoids interrupting its active jobs by reopening the library.
    private struct TrackingStore: @unchecked Sendable {
        let state: ProjectCoordinator
    }

    @MainActor
    static func run(_ request: Request, state: ProjectCoordinator, worker: WorkerClient) async throws -> SavedTrackedMask {
        try Task.checkCancellation()
        let store = TrackingStore(state: state)
        let task = Task.detached(priority: .userInitiated) {
            try await execute(request, state: store.state, worker: worker)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func execute(_ request: Request, state: ProjectCoordinator, worker: WorkerClient) async throws -> SavedTrackedMask {
        try checkContext(request, state: state)
        guard worker.hasMaskTrackingRuntime else { throw WorkerError.unavailable }
        let anchor = request.anchor
        guard let reviewed = try state.manualMasks(projectID: request.projectID, frame: anchor).first(where: {
            $0.id == request.regionID && $0.manifestDigest == request.priorManifestDigest
        }), reviewed.reviewState == .approved, reviewed.featherRadius == 0 else {
            throw VideoMediaError.read("Tracking requires an approved manual mask with zero feather.")
        }
        let occurrence = try state.clipSourceRange(clipID: request.clip.id)
        let range = request.sourceRange
        guard occurrence.start <= range.start, range.end <= occurrence.end,
              range.start <= reviewed.sourceRange.start, reviewed.sourceRange.end <= range.end else {
            throw VideoMediaError.read("Select a source range in this clip that includes the approved frame.")
        }
        if let shotMap = try state.currentShotMap(projectID: request.projectID, clipID: request.clip.id) {
            guard shotMap.shots.contains(where: { $0.range.start <= range.start && range.end <= $0.range.end }) else {
                throw VideoMediaError.read("Select frames within one shot.")
            }
        }

        let asset = try state.asset(id: request.clip.sourceAssetID)
        let index = try CanonicalJSON.decode(VideoFrameIndex.self, from: state.artifact(digest: anchor.frameIndexDigest))
        guard let sourceRange = asset.sourceRange,
              let first = index.samples.firstIndex(where: { $0.pts == range.start }),
              let end = range.end == sourceRange.end ? index.samples.endIndex
                  : index.samples.firstIndex(where: { $0.pts == range.end }),
              first < end, (first..<end).contains(anchor.sampleIndex) else {
            throw VideoMediaError.read("Both tracking boundaries must be exact indexed source times.")
        }
        let frameCount = end - first
        let size = reviewed.plane.size
        let bytesPerFrame = size.width * size.height * 16
        let seedBytes = size.width * size.height * 2 * (1 + request.additionalAnchorManifestDigests.count)
        let endTime = CMTime(value: range.end.ticks, timescale: range.end.timescale)
        guard frameCount >= 2 else { throw VideoMediaError.read("Select at least two indexed frames.") }
        guard frameCount <= 7_200, endTime - index.samples[first].time <= CMTime(value: 120, timescale: 1),
              frameCount <= (4 * 1_024 * 1_024 * 1_024 - seedBytes) / bytesPerFrame else {
            throw VideoMediaError.read("Select a shorter range within the tracking chunk budget.")
        }

        let sourceURL = try state.sourceURL(assetID: asset.id)
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        let source = try await VideoMedia.inspect(sourceURL)
        guard source.sha256 == asset.sha256, source.byteLength == asset.byteLength, source.frameIndex == index,
              source.orientation == anchor.orientation, source.orientedWidth == anchor.orientedWidth,
              source.orientedHeight == anchor.orientedHeight, asset.profile == .rec709 else {
            throw VideoMediaError.read("The exact frame index, source bytes or orientation changed.")
        }

        let directory = FileManager.default.temporaryDirectory.appending(path: "ThemeGrade-Tracking-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let proxies = try await decode(source, frames: index.samples[first..<end], endingAt: endTime,
                                       size: size, clip: request.clip, directory: directory)
        let decodedIdentity = try VideoMedia.sourceIdentity(sourceURL)
        guard decodedIdentity.digest == asset.sha256, decodedIdentity.length == asset.byteLength else {
            throw VideoMediaError.read("The source changed while its tracking frames were decoded.")
        }
        try checkContext(request, state: state)

        return try state.trackMaskChunk(worker: worker, projectID: request.projectID, expectedRevision: request.expectedRevision,
            clipID: request.clip.id, regionID: request.regionID, priorManifestDigest: request.priorManifestDigest,
            revisionID: request.revisionID, sourceRange: range, workingLinearProxies: proxies,
            additionalAnchorManifestDigests: request.additionalAnchorManifestDigests)
    }

    private static func checkContext(_ request: Request, state: ProjectCoordinator) throws {
        try Task.checkCancellation()
        let live = try state.project(id: request.projectID)
        guard request.clip.projectID == request.projectID, request.anchor.clipID == request.clip.id,
              request.anchor.mappingID == request.clip.mappingID, request.anchor.sourceAssetID == request.clip.sourceAssetID,
              live.revision == request.expectedRevision, try state.clip(id: request.clip.id) == request.clip else {
            throw VideoMediaError.read("The video occurrence or project changed. Select the anchor and range again.")
        }
    }

    private static func decode(_ source: VideoSource, frames: ArraySlice<VideoFrameSample>, endingAt end: CMTime,
                               size: MaskRasterSize, clip: ClipRecord, directory: URL) async throws -> [Data] {
        let reader = try await VideoMedia.openFrameSource(source, startingAt: frames[frames.startIndex].time, endingAt: end)
        let renderer = try ColorRenderer(backend: .cpu)
        let identity = RecipeV1(sourceAssetID: clip.sourceAssetID, clipInstanceID: clip.id, inputProfileID: .rec709)
        let first = frames[frames.startIndex]
        let stagedFrame = directory.appending(path: "frame.rgba")
        var proxies: [Data] = []
        for sample in frames {
            try Task.checkCancellation()
            var decoded = try reader.frame()
            if sample.sampleIndex == first.sampleIndex {
                while let frame = decoded, frame.pts < first.time {
                    decoded = try reader.frame()
                }
            }
            guard let frame = decoded, try RationalTime(frame.pts) == sample.pts else {
                throw VideoMediaError.read("Tracking did not decode the next exact indexed presentation frame.")
            }
            let proxy = try VideoMedia.trackingPreview(frame.rgba, source: source, width: size.width, height: size.height)
            let workingLinear = try renderer.render(proxy.rgba, width: size.width, height: size.height,
                recipe: identity, finalWorkingLinear: true, purpose: .analysis).rgba
            try workingLinear.withUnsafeBytes { try Data($0).write(to: stagedFrame, options: .withoutOverwriting) }
            // Clean mappings can page out. Unlinking releases the disk space automatically when the mapping closes.
            let mappedFrame = try Data(contentsOf: stagedFrame, options: .alwaysMapped)
            try FileManager.default.removeItem(at: stagedFrame)
            proxies.append(mappedFrame)
        }
        if let extra = try reader.frame(), try RationalTime(extra.pts) < RationalTime(end) {
            throw VideoMediaError.read("Tracking decoded an unexpected presentation frame inside the selected range.")
        }
        return proxies
    }
}
