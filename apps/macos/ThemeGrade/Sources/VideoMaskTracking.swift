import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
import ThemeGradeWorkflows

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
    struct TrackingStore: @unchecked Sendable {
        let state: ProjectCoordinator
    }

    @MainActor
    static func run(_ request: Request, state: ProjectCoordinator, worker: WorkerClient,
                    chunkFrameLimit: Int = 7_200) async throws -> [SavedTrackedMask] {
        try Task.checkCancellation()
        let store = TrackingStore(state: state)
        let task = Task.detached(priority: .userInitiated) {
            try await execute(request, state: store.state, worker: worker, chunkFrameLimit: chunkFrameLimit)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func execute(_ request: Request, state: ProjectCoordinator, worker: WorkerClient,
                                chunkFrameLimit: Int) async throws -> [SavedTrackedMask] {
        try checkContext(request, state: state)
        guard worker.hasMaskTrackingRuntime else { throw WorkerError.unavailable }
        let anchor = request.anchor
        guard let reviewed = try state.manualMasks(projectID: request.projectID, frame: anchor).first(where: {
            $0.id == request.regionID && $0.manifestDigest == request.priorManifestDigest
        }), reviewed.reviewState == .approved, reviewed.featherRadius == 0 else {
            throw VideoMediaError.read("Tracking requires an approved manual mask with zero feather.")
        }
        let asset = try state.asset(id: request.clip.sourceAssetID)
        let index = try CanonicalJSON.decode(VideoFrameIndex.self, from: state.artifact(digest: anchor.frameIndexDigest))

        let sourceURL = try state.sourceURL(assetID: asset.id)
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        let source = try await VideoMedia.inspect(sourceURL).reading(as: asset.savedColorFormat())
        guard source.sha256 == asset.sha256, source.byteLength == asset.byteLength, source.frameIndex == index,
              source.orientation == anchor.orientation, source.orientedWidth == anchor.orientedWidth,
              source.orientedHeight == anchor.orientedHeight, asset.profile == .rec709 else {
            throw VideoMediaError.read("The exact frame index, source bytes or orientation changed.")
        }

        let directory = FileManager.default.temporaryDirectory.appending(path: "ThemeGrade-Tracking-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        return try await AnalysisWorkflow(state: state, worker: worker).trackMaskRange(projectID: request.projectID,
            expectedRevision: request.expectedRevision, clipID: request.clip.id, regionID: request.regionID,
            approvedAnchorDigest: request.priorManifestDigest, revisionID: request.revisionID,
            sourceRange: request.sourceRange, additionalAnchorManifestDigests: request.additionalAnchorManifestDigests,
            chunkFrameLimit: chunkFrameLimit) { frames, range, size in
                try checkContext(request, state: state)
                let endTime = CMTime(value: range.end.ticks, timescale: range.end.timescale)
                let proxies = try await decode(source, frames: index.samples[frames], endingAt: endTime,
                                               size: size, clip: request.clip, directory: directory)
                let identity = try VideoMedia.sourceIdentity(sourceURL)
                guard identity.digest == asset.sha256, identity.length == asset.byteLength else {
                    throw VideoMediaError.read("The source changed while its tracking frames were decoded.")
                }
                return proxies
            }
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
