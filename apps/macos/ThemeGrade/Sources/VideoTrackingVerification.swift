import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

@MainActor
enum VideoTrackingVerification {
    static func run() -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                guard arguments.count == 5 else {
                    throw ContractError.invalid("Supply a new library directory, a rotated VFR fixture and pinned worker resources.")
                }
                try await verify(root: URL(filePath: arguments[2]), fixture: URL(filePath: arguments[3]),
                                 resources: URL(filePath: arguments[4]))
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Video tracking verification failed: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Video tracking verification run loop exited.")
    }

    private static func verify(root: URL, fixture: URL, resources: URL) async throws {
        let state = try ProjectCoordinator(root: root)
        let worker = WorkerClient(root: root.appending(path: "WorkerStaging"), resources: resources)
        let sourceURL = root.appending(path: "TrackingSource." + fixture.pathExtension)
        try FileManager.default.copyItem(at: fixture, to: sourceURL)
        let source = try await VideoMedia.inspect(sourceURL)
        let frames = source.frameIndex.samples
        guard source.width > source.height, source.orientation >= 5,
              source.orientedHeight > 512, source.frameIndex.isVariableFrameRate, frames.count >= 5,
              Set(frames[1..<4].map(\.duration)).count > 1 else {
            throw ContractError.invalid("The fixture must contain rotated landscape raster data and variable frame durations in the selected interval.")
        }
        let theme = try state.createTheme(name: "Native tracking")
        let project = try state.createProject(name: "Rotated VFR", themeID: theme.id)
        let input = try VideoAssetInput(url: sourceURL, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(source.frameIndex.coverage.start), sourceEnd: RationalTime(source.frameIndex.coverage.end),
            frameIndex: CanonicalJSON.encode(source.frameIndex), codec: source.codec, bitDepth: source.bitDepth,
            orientation: source.orientation, expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: project.revision, asset: input, recipe: identity)
        let clip = try state.clip(id: input.clipID)
        let asset = try state.asset(id: input.id)
        guard let frameIndexDigest = asset.frameIndexDigest else { throw ContractError.invalid("Missing persisted frame index.") }
        let anchor = ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: source.sha256, frameIndexDigest: frameIndexDigest,
            orientation: source.orientation, orientedWidth: source.orientedWidth, orientedHeight: source.orientedHeight,
            sampleIndex: frames[2].sampleIndex, pts: frames[2].pts)
        _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: anchor, label: "Tracked region",
            edits: [ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0.15, y: 0.2),
                                                               to: MaskPoint(x: 0.55, y: 0.65)))],
            viewport: MaskViewRect(x: 0, y: 0, width: 288, height: 512))
        guard let proposed = try state.manualMasks(projectID: project.id, frame: anchor).first else {
            throw ContractError.invalid("Missing authored anchor.")
        }
        _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: 3, frame: anchor,
            regionID: proposed.id, priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange)
        guard let reviewed = try state.manualMasks(projectID: project.id, frame: anchor).first else {
            throw ContractError.invalid("Missing reviewed anchor.")
        }

        let range = try RationalRange(start: frames[1].pts, end: frames[4].pts)
        func request(_ span: RationalRange, revision: Int64 = 3) -> VideoMaskTracking.Request {
            VideoMaskTracking.Request(projectID: project.id, expectedRevision: revision, clip: clip,
                anchor: anchor, regionID: reviewed.id, priorManifestDigest: reviewed.manifestDigest,
                sourceRange: span, revisionID: UUIDv7.make())
        }
        let nonBoundary = try RationalTime(frames[1].time + CMTimeMultiplyByRatio(frames[2].time - frames[1].time,
                                                                               multiplier: 1, divisor: 2))
        let offIndex = try RationalRange(start: nonBoundary, end: range.end)
        try await verifyRejected(request(offIndex), state: state, worker: worker, reason: "exact indexed source times")
        try await verifyRejected(request(range, revision: 2), state: state, worker: worker, reason: "project changed")
        let unavailable = WorkerClient(root: worker.root, resources: root.appending(path: "UnavailableRuntime"))
        try await verifyRejected(request(range), state: state, worker: unavailable, reason: "analysis worker is unavailable")
        let sourceHandle = try FileHandle(forUpdating: sourceURL)
        defer { try? sourceHandle.close() }
        let originalLength = try sourceHandle.seekToEnd()
        try sourceHandle.write(contentsOf: Data([0]))
        try await verifyRejected(request(range), state: state, worker: worker, reason: "original SHA-256")
        try sourceHandle.truncate(atOffset: originalLength)
        try sourceHandle.synchronize()

        let cancelled = request(range)
        let cancelOnCapture = try ProjectCoordinator(root: root, faultInjector: cancelCurrentTracking)
        try await verifyCancelled(cancelled, state: cancelOnCapture, worker: worker)

        let accepted = request(range)
        let published = try await VideoMaskTracking.run(accepted, state: state, worker: worker)
        let reopened = try ProjectCoordinator(root: root)
        let recovered = try reopened.trackedMaskChunk(projectID: project.id, clipID: clip.id, regionID: reviewed.id,
                                                      revisionID: accepted.revisionID)
        let bundle = try MaskBundle.decode(reopened.artifact(digest: published.manifestDigest))
        let reviewedBundle = try MaskBundle.decode(reopened.artifact(digest: reviewed.manifestDigest))
        guard published == recovered, published.sourceRange == range, try reopened.jobState(published.job) == .succeeded,
              try reopened.project(id: project.id).revision == 3, try reopened.clip(id: clip.id) == clip,
              bundle.binding == reviewedBundle.binding, bundle.samples.map(\.sampleIndex) == [1, 2, 3],
              bundle.samples.map(\.pts) == frames[1..<4].map(\.pts),
              bundle.samples.map(\.provenance.direction) == [.backward, .none, .forward],
              bundle.samples[1] == reviewedBundle.samples.first,
              bundle.size.width == 288, bundle.size.height == 512 else {
            throw ContractError.invalid("The durable proposal did not preserve the exact rotated source interval and reviewed anchor.")
        }
        for sample in bundle.samples {
            _ = try bundle.loadPlanes(for: sample.frame, forFinalExport: false, read: reopened.artifact)
        }
        try reopened.verifyIntegrity()
        print("native tracking passed: 3 exact VFR samples, \(bundle.size.width)×\(bundle.size.height), orientation \(source.orientation), \(published.reviewState.rawValue), \(published.reviewSpans.count) review spans")
        print("native tracking rejected an off-index range, stale project revision, unavailable worker and changed source")
        print("cancellation after worker capture left no published revision")
    }

    private nonisolated static func cancelCurrentTracking(_ checkpoint: PersistenceCheckpoint) {
        if checkpoint == .afterTrackingCapture { withUnsafeCurrentTask { $0?.cancel() } }
    }

    private static func verifyCancelled(_ request: VideoMaskTracking.Request, state: ProjectCoordinator,
                                        worker: WorkerClient) async throws {
        do {
            _ = try await VideoMaskTracking.run(request, state: state, worker: worker)
        } catch is CancellationError {
            guard try state.trackedMaskChunk(projectID: request.projectID, clipID: request.clip.id,
                                             regionID: request.regionID, revisionID: request.revisionID) == nil else {
                throw ContractError.invalid("Cancellation left a published tracking revision.")
            }
            return
        }
        throw ContractError.invalid("A cancelled worker result was published.")
    }

    private static func verifyRejected(_ request: VideoMaskTracking.Request, state: ProjectCoordinator,
                                       worker: WorkerClient, reason: String) async throws {
        do {
            _ = try await VideoMaskTracking.run(request, state: state, worker: worker)
        } catch {
            guard error.localizedDescription.contains(reason),
                  try state.trackedMaskChunk(projectID: request.projectID, clipID: request.clip.id,
                                             regionID: request.regionID, revisionID: request.revisionID) == nil else {
                throw ContractError.invalid("Tracking returned an unexpected rejection: " + error.localizedDescription)
            }
            return
        }
        throw ContractError.invalid("Tracking published an invalid request instead of rejecting it.")
    }
}
