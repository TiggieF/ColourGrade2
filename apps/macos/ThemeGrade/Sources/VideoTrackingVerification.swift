#if THEMEGRADE_VERIFICATION
import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
import ThemeGradeWorkflows

@MainActor
enum VideoTrackingVerification {
    static func run() -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                if arguments.count == 4, arguments[3] == "--replay-portable-video-transfer" {
                    try await VideoPortableTransferVerification.replay(in: URL(filePath: arguments[2]))
                    exit(EXIT_SUCCESS)
                }
                let archivedIngenuity = arguments.count == 6 && arguments[5] == "--archived-ingenuity"
                let portableTransfer = arguments.count == 6 && arguments[5] == "--prepare-portable-video-transfer"
                guard arguments.count == 5 || archivedIngenuity || portableTransfer else {
                    throw ContractError.invalid("Supply a new library directory, a rotated VFR fixture and either --bundled or pinned worker resources.")
                }
                let resources: URL?
                if arguments[4] == "--bundled" {
                    resources = nil
                } else {
                    guard Bundle.main.bundleURL.pathExtension != "app" else {
                        throw ContractError.invalid("Use --bundled to verify tracking with the packaged app.")
                    }
                    resources = URL(filePath: arguments[4])
                }
                try await verify(root: URL(filePath: arguments[2]), fixture: URL(filePath: arguments[3]),
                                 resources: resources, archivedIngenuity: archivedIngenuity, portableTransfer: portableTransfer)
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Video tracking verification failed: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Video tracking verification run loop exited.")
    }

    private static func verify(root: URL, fixture: URL, resources: URL?, archivedIngenuity: Bool,
                               portableTransfer: Bool) async throws {
        let state = try ProjectCoordinator(root: root)
        let staging = root.appending(path: "WorkerStaging")
        let worker = resources.map { WorkerClient(root: staging, resources: $0) }
            ?? WorkerClient(root: staging, appBundle: .main)
        let sourceURL = root.appending(path: "TrackingSource." + fixture.pathExtension)
        try FileManager.default.copyItem(at: fixture, to: sourceURL)
        let source = try await VideoMedia.inspect(sourceURL)
        if archivedIngenuity {
            try await verifyArchivedVisibility(root: root, state: state, source: source, worker: worker)
            return
        }
        let frames = source.frameIndex.samples
        guard source.width > source.height, source.orientation >= 5,
              source.orientedHeight > 512, source.frameIndex.isVariableFrameRate, frames.count >= 9,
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
        let direct = try await VideoMaskTracking.run(accepted, state: state, worker: worker)
        guard direct.count == 1, let published = direct.first else {
            throw ContractError.invalid("The short tracking request must publish one chunk.")
        }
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
        let correctionFrame = ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: asset.id,
            sourceMediaDigest: source.sha256, frameIndexDigest: frameIndexDigest, orientation: source.orientation,
            orientedWidth: source.orientedWidth, orientedHeight: source.orientedHeight,
            sampleIndex: frames[3].sampleIndex, pts: frames[3].pts)
        try await verifyReviewAndCorrection(projectID: project.id, clip: clip, anchor: anchor, measuredFrame: correctionFrame,
                                            published: published, state: reopened, worker: worker)
        print("native tracking passed: 3 exact VFR samples, \(bundle.size.width)×\(bundle.size.height), orientation \(source.orientation), \(published.reviewState.rawValue), \(published.reviewSpans.count) review spans")
        print("native tracking rejected an off-index range, stale project revision, unavailable worker and changed source")
        print("cancellation after worker capture left no published revision")
        let revision = try reopened.project(id: project.id).revision
        let forward = request(try RationalRange(start: frames[2].pts, end: frames[7].pts), revision: revision)
        let chunks = try await VideoMaskTracking.run(forward, state: reopened, worker: worker, chunkFrameLimit: 3)
        try verifyBoundaries(chunks, expected: [[2, 3, 4], [4, 5, 6]], state: reopened)
        let both = request(try RationalRange(start: frames[0].pts, end: frames[4].pts), revision: revision)
        let extended = try await VideoMaskTracking.run(both, state: reopened, worker: worker, chunkFrameLimit: 2)
        try verifyBoundaries(extended, expected: [[0, 1], [1, 2], [2, 3]], state: reopened)
        guard extended[0].priorManifestDigest == extended[1].manifestDigest,
              extended[2].priorManifestDigest == extended[1].manifestDigest else {
            throw ContractError.invalid("Tracking in both directions did not branch from the approved anchor chunk.")
        }

        let interrupted = request(try RationalRange(start: frames[2].pts, end: frames[8].pts), revision: revision)
        try await verifyContinuationRecovery(interrupted, root: root, worker: worker)
        try await verifyUncertainBoundary(request(try RationalRange(start: frames[2].pts, end: frames[8].pts), revision: revision),
                                          state: reopened, worker: worker)

        let assembly = try verifyApprovedAssembly(chunks, request: forward, state: reopened, source: source)
        try reopened.verifyIntegrity()
        let portable = root.appending(path: "TrackedRanges.themegrade")
        _ = try reopened.exportProjectBundle(projectID: project.id, to: portable)
        let imported = try ProjectCoordinator(root: root.appending(path: "ImportedRanges"))
        _ = try imported.importBundle(from: portable)
        try verifyBoundaries(chunks, expected: [[2, 3, 4], [4, 5, 6]], state: imported)
        try imported.verifyIntegrity()
        try await verifyAssembledExport(assembly, request: forward, state: imported, source: source,
                                       destination: root.appending(path: "assembled-mask-master.mov"))
        print("approved chunks assembled one exact five-frame VFR mask, reopened through portable import, and rendered a local ProRes master")
        print("sequential tracking preserved exact forward and backward VFR boundaries across reopen and portable import")
        print("a cancelled continuation left its earlier proposal visible for review and resume, and an uncertain boundary stopped further jobs")
        if portableTransfer {
            try await VideoPortableTransferVerification.prepare(in: root, state: reopened, projectID: project.id,
                                                               clipID: clip.id, source: source)
        }
    }

    private static func verifyArchivedVisibility(root: URL, state: ProjectCoordinator, source: VideoSource,
                                                 worker: WorkerClient) async throws {
        let frames = source.frameIndex.samples
        guard source.sha256 == "925845164c5805225ec558345490212173eb98d0eaff7af6a12272e76bfe85cb",
              frames.count == 66 else {
            throw ContractError.invalid("Use the archived 66-frame Ingenuity excerpt with the declared BT.709 tags.")
        }
        let theme = try state.createTheme(name: "Archived motion tracking")
        let project = try state.createProject(name: "Ingenuity visibility review", themeID: theme.id)
        let fullRange = try RationalRange(start: RationalTime(source.frameIndex.coverage.start),
                                          end: RationalTime(source.frameIndex.coverage.end))
        let index = try CanonicalJSON.encode(source.frameIndex)
        let input = try VideoAssetInput(url: source.url, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: fullRange.start, sourceEnd: fullRange.end, frameIndex: index, codec: source.codec,
            bitDepth: source.bitDepth, orientation: source.orientation, expectedSourceDigest: source.sha256,
            expectedByteLength: source.byteLength)
        let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: project.revision, asset: input, recipe: identity)
        let clip = try state.clip(id: input.clipID)
        let frameIndexDigest = ContentDigest.sha256(index)
        func frame(_ sample: Int) -> ManualMaskFrame {
            ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: input.id,
                sourceMediaDigest: source.sha256, frameIndexDigest: frameIndexDigest, orientation: source.orientation,
                orientedWidth: source.orientedWidth, orientedHeight: source.orientedHeight,
                sampleIndex: sample, pts: frames[sample].pts)
        }
        func range(_ samples: Range<Int>) throws -> RationalRange {
            try RationalRange(start: frames[samples.lowerBound].pts, end: frames[samples.upperBound].pts)
        }
        let anchor = frame(8)
        _ = try state.saveManualMask(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
            frame: anchor, label: "Ingenuity fuselage",
            edits: [ManualMaskEdit(operation: .add, shape: .box(
                from: MaskPoint(x: 242.0 / 512, y: 229.0 / 288), to: MaskPoint(x: 258.0 / 512, y: 241.0 / 288)))],
            viewport: MaskViewRect(x: 0, y: 0, width: 512, height: 288), previewSourceURL: source.url)
        guard let seed = try state.manualMasks(projectID: project.id, frame: anchor).first else {
            throw MaskBundleError.invalidReview
        }
        _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
            frame: anchor, regionID: seed.id, priorManifestDigest: seed.manifestDigest,
            sourceRange: seed.sourceRange, previewSourceURL: source.url)
        guard let approvedSeed = try state.manualMasks(projectID: project.id, frame: anchor)
            .first(where: { $0.id == seed.id && $0.reviewState == .approved }) else { throw MaskBundleError.reviewRequired }

        let trackedRange = try range(8..<26)
        let request = VideoMaskTracking.Request(projectID: project.id, expectedRevision: try state.project(id: project.id).revision,
            clip: clip, anchor: anchor, regionID: seed.id, priorManifestDigest: approvedSeed.manifestDigest,
            sourceRange: trackedRange, revisionID: UUIDv7.make())
        let results = try await VideoMaskTracking.run(request, state: state, worker: worker)
        let expectedVisibility: [MaskVisibility] = Array(repeating: .visible, count: 15) + Array(repeating: .unknown, count: 3)
        guard results.count == 1, let tracked = results.first,
              let proposal = try state.trackedMasks(projectID: project.id, frame: anchor)
                .first(where: { $0.id == tracked.revisionID }), proposal.frameRange == 8..<26,
              proposal.bundle.samples.map(\.visibility) == expectedVisibility,
              let retained = try proposal.coverage(at: frame(24), read: state.artifact),
              retained.littleEndianBytes.contains(where: { $0 != 0 }) else {
            throw ContractError.invalid("The archived worker result did not reach the expected uncertain visibility interval.")
        }

        var brighter = OpsV1.identity
        brighter.exposureEV = 0.5
        func commit(_ masks: [TrackedMaskReviewRevision], label: String) throws -> UUID {
            let base = try state.clip(id: clip.id)
            var recipe = identity
            recipe.localLayers = masks.map {
                LocalLayerV1(id: UUIDv7.make(), maskTrackID: $0.bundle.maskTrackID, maskRevisionDigest: $0.manifestDigest,
                             sourceRange: $0.sourceRange, opacity: 1, ops: brighter)
            }
            let result = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                clipID: clip.id, baseGradeID: base.workingGradeID, recipe: recipe, label: label)
            guard let grade = result.gradeID else { throw MaskBundleError.invalidReview }
            return grade
        }
        let unresolved = try commit([proposal], label: "Preview unresolved tracking")
        do {
            _ = try state.freezeLocalGrade(gradeID: unresolved, sourceRange: fullRange)
            throw ContractError.invalid("An unresolved tracking proposal could be frozen for export.")
        } catch MaskBundleError.reviewRequired {}

        func approve(_ samples: Range<Int>, markInvisible: Bool) throws -> TrackedMaskReviewRevision {
            let approval = try state.reviewMaskRevision(projectID: project.id,
                expectedRevision: state.project(id: project.id).revision, frame: frame(samples.lowerBound),
                regionID: seed.id, priorManifestDigest: proposal.manifestDigest, sourceRange: range(samples),
                markInvisible: markInvisible, previewSourceURL: source.url)
            guard let accepted = try state.trackedMasks(projectID: project.id, frame: anchor)
                .first(where: { $0.id == approval.maskRevisionID }), accepted.frameRange == samples,
                  accepted.bundle.reviewState == .approved else { throw MaskBundleError.invalidReview }
            return accepted
        }
        let visible = try approve(8..<23, markInvisible: false)
        let invisible = try approve(23..<26, markInvisible: true)
        guard invisible.bundle.samples.allSatisfy({ $0.visibility == .invisible && $0.provenance.kind == .explicitInvisible }) else {
            throw MaskBundleError.invalidReview
        }
        let grade = try commit([visible, invisible], label: "Apply the reviewed visible track")
        let portable = root.appending(path: "ReviewedVisibility.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: portable, mediaPolicy: .includeSources)
        let replay = try ProjectCoordinator(root: root.appending(path: "ArchivedReplay"))
        _ = try replay.importBundle(from: portable)
        try replay.verifyIntegrity()
        let window = try range(7..<27)
        let recipe = try replay.recipe(gradeID: grade)
        let plan = try replay.freezeLocalGrade(gradeID: grade, sourceRange: window)
        guard plan.dependencyDigests.contains(visible.manifestDigest), plan.dependencyDigests.contains(invisible.manifestDigest) else {
            throw MaskBundleError.reviewRequired
        }
        for sample in 7..<27 {
            let layers = try plan.samples(at: frames[sample].pts, sampleIndex: sample)
            guard layers.count == ((8..<26).contains(sample) ? 1 : 0) else { throw MaskBundleError.invalidReview }
            if let layer = layers.first {
                guard layer.coverage.contains(where: { $0 != 0 }) == (8..<23).contains(sample) else {
                    throw MaskBundleError.invalidReview
                }
            }
        }
        let managed = try await VideoMedia.inspect(replay.sourceURL(assetID: input.id), expectedManagedDigest: source.sha256)
        let geometry = try VideoOutputGeometry(sourceWidth: managed.orientedWidth, sourceHeight: managed.orientedHeight, review: false)
        let rate = VideoStudio.exactEncoderRate(managed)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height,
            range: CMTimeRange(start: frames[7].time, end: frames[27].time), preset: .masterProRes422HQ, preserveAudio: false,
            expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1, sourcePixelFormat: managed.decoderPixelFormat)
        let renderer = try ColorRenderer(backend: .cpu)
        let outputs: [(String, RecipeV1, FrozenLocalGrade?)] = [
            ("archived-identity", identity, nil), ("archived-reviewed", recipe, plan),
        ]
        for (name, gradeRecipe, frozen) in outputs {
            let destination = root.appending(path: name + ".mov")
            let result = try await VideoStudio.encodeVideo(source: managed, recipe: gradeRecipe, renderer: renderer, lut: nil,
                destination: destination, options: options, geometry: geometry, localGrade: frozen)
            let output = try await VideoMedia.inspect(destination)
            guard result.frameCount == 20, output.frameIndex.samples.map(\.duration) == frames[7..<27].map(\.duration) else {
                throw ContractError.invalid("The archived motion export changed the selected presentation intervals.")
            }
        }
        guard managed.sha256 == source.sha256, try VideoMedia.sourceIdentity(source.url).digest == source.sha256 else {
            throw ContractError.invalid("The archived source bytes changed.")
        }
        try state.verifyIntegrity()
        print("Archived visibility verified: pending coverage blocked freeze, samples 23–25 were marked invisible, and the reviewed grade reopened from a portable bundle with the exact source.")
    }

    private struct TrackingAssembly {
        let digest: String
        let gradeID: UUID
    }

    private static func verifyApprovedAssembly(_ chunks: [SavedTrackedMask], request: VideoMaskTracking.Request,
                                               state: ProjectCoordinator, source: VideoSource) throws -> TrackingAssembly {
        let anchor = request.anchor
        let original = try state.clip(id: request.clip.id)
        var digests: [String] = []
        for chunk in chunks {
            let proposal = try MaskBundle.decode(state.artifact(digest: chunk.manifestDigest))
            guard let first = proposal.samples.first else { throw MaskBundleError.invalidReview }
            let frame = ManualMaskFrame(clipID: anchor.clipID, mappingID: anchor.mappingID, sourceAssetID: anchor.sourceAssetID,
                sourceMediaDigest: anchor.sourceMediaDigest, frameIndexDigest: anchor.frameIndexDigest,
                orientation: anchor.orientation, orientedWidth: anchor.orientedWidth, orientedHeight: anchor.orientedHeight,
                sampleIndex: first.sampleIndex, pts: first.pts)
            let reviewed = try state.reviewMaskRevision(projectID: request.projectID, expectedRevision: request.expectedRevision,
                frame: frame, regionID: request.regionID, priorManifestDigest: chunk.manifestDigest,
                sourceRange: chunk.sourceRange, previewSourceURL: source.url)
            guard let approved = try state.trackedMasks(projectID: request.projectID, frame: anchor)
                .first(where: { $0.id == reviewed.maskRevisionID }) else { throw MaskBundleError.reviewRequired }
            digests.append(approved.manifestDigest)
        }
        let combined = try state.assembleApprovedMaskChunks(projectID: request.projectID, expectedRevision: request.expectedRevision,
            frame: anchor, regionID: request.regionID, manifestDigests: digests, previewSourceURL: source.url)
        guard let approved = try state.trackedMasks(projectID: request.projectID, frame: anchor)
            .first(where: { $0.id == combined.maskRevisionID }), approved.isAssembly,
              approved.sourceRange == request.sourceRange, approved.frameRange == 2..<7,
              try state.clip(id: request.clip.id) == original else { throw MaskBundleError.invalidReview }
        var recipe = try state.recipe(gradeID: original.workingGradeID)
        var local = OpsV1.identity
        local.exposureEV = 0.5
        recipe.localLayers = [LocalLayerV1(id: UUIDv7.make(), maskTrackID: approved.bundle.maskTrackID,
            maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange, opacity: 1, ops: local)]
        let result = try state.commitManualGrade(projectID: request.projectID, expectedRevision: request.expectedRevision,
            clipID: original.id, baseGradeID: original.workingGradeID, recipe: recipe, label: "Assembled tracked mask grade")
        guard let gradeID = result.gradeID else { throw MaskBundleError.invalidReview }
        return TrackingAssembly(digest: approved.manifestDigest, gradeID: gradeID)
    }

    private static func verifyAssembledExport(_ assembly: TrackingAssembly, request: VideoMaskTracking.Request,
                                              state: ProjectCoordinator, source: VideoSource, destination: URL) async throws {
        let frames = source.frameIndex.samples
        let recipe = try state.recipe(gradeID: assembly.gradeID)
        let plan = try state.freezeLocalGrade(gradeID: assembly.gradeID, sourceRange: request.sourceRange)
        guard plan.dependencyDigests.contains(assembly.digest) else { throw MaskBundleError.reviewRequired }
        for frame in frames[2..<7] {
            let layers = try plan.samples(at: frame.pts, sampleIndex: frame.sampleIndex)
            guard layers.count == 1, layers.first?.operations.exposureEV == 0.5,
                  layers.first?.coverage.contains(where: { $0 != 0 }) == true else { throw MaskBundleError.invalidReview }
        }
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
        let rate = VideoStudio.exactEncoderRate(source)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height,
            range: CMTimeRange(start: frames[2].time, end: frames[7].time), preset: .masterProRes422HQ, preserveAudio: false,
            expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1, sourcePixelFormat: source.decoderPixelFormat)
        let result = try await VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: ColorRenderer(backend: .cpu), lut: nil,
            destination: destination, options: options, geometry: geometry, localGrade: plan)
        let mastered = try await VideoMedia.inspect(destination)
        guard result.frameCount == 5, mastered.sha256 == result.outputSHA256,
              mastered.frameIndex.samples.map(\.duration) == frames[2..<7].map(\.duration),
              try VideoMedia.sourceIdentity(source.url).digest == source.sha256 else {
            throw ContractError.invalid("The master did not preserve the assembled VFR timing or original source bytes.")
        }
    }

    private static func verifyBoundaries(_ chunks: [SavedTrackedMask], expected: [[Int]],
                                         state: ProjectCoordinator) throws {
        let manifests = try chunks.map { try MaskBundle.decode(state.artifact(digest: $0.manifestDigest)) }
        guard manifests.map({ $0.samples.map(\.sampleIndex) }) == expected,
              zip(manifests, manifests.dropFirst()).allSatisfy({ $0.samples.last == $1.samples.first }),
              manifests[0].samples.count > 1, manifests[0].samples.last?.provenance.kind == .propagated else {
            throw ContractError.invalid("Sequential tracking changed an exact cached presentation frame.")
        }
    }

    private static func verifyContinuationRecovery(_ request: VideoMaskTracking.Request, root: URL,
                                                   worker: WorkerClient) async throws {
        let cancellation = CancelSecondCapture()
        let studio = Studio(root: root, persistenceFault: cancellation.inject,
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        guard let state = studio.coordinator else { throw ContractError.invalid("Could not reopen the tracking library.") }
        let before = try state.trackedMasks(projectID: request.projectID, frame: request.anchor)
        studio.selectProject(request.projectID)
        studio.selectClip(request.clip.id)
        let video = VideoStudio(studio: studio)
        video.reopenSelected()
        await video.operation?.value
        video.seek(request.anchor.sampleIndex)
        await video.frameTask?.value
        guard video.readyForMaskDrawing, video.manualMaskFrame == request.anchor, let source = video.source,
              let start = source.frameIndex.samples.firstIndex(where: { $0.pts == request.sourceRange.start }),
              let end = source.frameIndex.samples.firstIndex(where: { $0.pts == request.sourceRange.end }),
              let selected = before.first(where: { $0.frameRange.contains(request.anchor.sampleIndex) }) else {
            throw ContractError.invalid(video.issue ?? "Could not show the tracked range in the video workspace.")
        }
        video.rangeStart = start
        video.rangeStartWasSet = true
        video.rangeEnd = end
        let drawing = VideoMaskEditor()
        drawing.load(request.anchor, from: video)
        drawing.selectedID = request.regionID
        guard drawing.selectedMask?.manifestDigest == request.priorManifestDigest else {
            throw ContractError.invalid("The tracking editor did not reopen the approved anchor.")
        }
        let tracked = VideoTrackedMaskEditor()
        tracked.load(in: video)
        tracked.select(selected.id, in: video)
        let selection = tracked.selection
        let focus = video.focusGeneration
        cancellation.watch(video)
        drawing.track(in: video, tracked: tracked, worker: worker, chunkFrameLimit: 2)
        guard let operation = video.operation else { throw ContractError.invalid("The tracking editor did not start.") }
        await operation.value

        let reopened = try ProjectCoordinator(root: root)
        let prior = Set(before.map(\.id))
        let after = try reopened.trackedMasks(projectID: request.projectID, frame: request.anchor).filter { !prior.contains($0.id) }
        guard video.status == "Cancelled", after.count == 1, let first = after.first,
              let checkpoint = try reopened.trackedMaskChunk(projectID: request.projectID, clipID: request.clip.id,
                                                             regionID: request.regionID, revisionID: first.id),
              try reopened.jobState(checkpoint.job) == .succeeded else {
            throw ContractError.invalid(video.issue ?? "Cancellation did not keep exactly the previously committed chunk.")
        }
        guard tracked.revisions.filter({ !prior.contains($0.id) }).map(\.id) == [checkpoint.revisionID],
              tracked.selectedID == selected.id, tracked.selection == selection, video.focusGeneration == focus,
              video.manualMaskFrame == request.anchor else {
            throw ContractError.invalid("The committed tracking chunk was unavailable to review after cancellation.")
        }
        let retry = VideoMaskTracking.Request(projectID: request.projectID, expectedRevision: request.expectedRevision,
            clip: request.clip, anchor: request.anchor, regionID: request.regionID, priorManifestDigest: request.priorManifestDigest,
            sourceRange: request.sourceRange, revisionID: UUIDv7.make())
        let resumed = try await VideoMaskTracking.run(retry, state: reopened, worker: worker, chunkFrameLimit: 2)
        try verifyBoundaries(resumed, expected: [[2, 3], [3, 4], [4, 5], [5, 6], [6, 7]], state: reopened)
        guard resumed.first == checkpoint else { throw ContractError.invalid("Resume replaced its saved checkpoint.") }
    }

    private static func verifyUncertainBoundary(_ request: VideoMaskTracking.Request, state: ProjectCoordinator,
                                                 worker: WorkerClient) async throws {
        let before = try state.trackedMasks(projectID: request.projectID, frame: request.anchor)
        do {
            let store = VideoMaskTracking.TrackingStore(state: state)
            let verification = Task.detached {
                try await AnalysisWorkflow(state: store.state, worker: worker).trackMaskRange(projectID: request.projectID,
                    expectedRevision: request.expectedRevision, clipID: request.clip.id, regionID: request.regionID,
                    approvedAnchorDigest: request.priorManifestDigest, revisionID: request.revisionID,
                    sourceRange: request.sourceRange, chunkFrameLimit: 4) { frames, _, size in
                        guard frames == 2..<6 else { throw ContractError.invalid("An uncertain boundary reached preparation.") }
                        var blackPixels = [Float](repeating: 0, count: size.width * size.height * 4)
                        for alpha in stride(from: 3, to: blackPixels.count, by: 4) { blackPixels[alpha] = 1 }
                        let black = blackPixels.withUnsafeBytes { Data($0) }
                        let white = [Float](repeating: 1, count: blackPixels.count).withUnsafeBytes { Data($0) }
                        return [black, white, white, white]
                    }
            }
            _ = try await verification.value
            throw ContractError.invalid("Tracking incorrectly continued through an uncertain boundary.")
        } catch {
            let prior = Set(before.map(\.id))
            let added = try state.trackedMasks(projectID: request.projectID, frame: request.anchor).filter { !prior.contains($0.id) }
            guard error.localizedDescription.contains("uncertain boundary"), added.map(\.id) == [request.revisionID],
                  added.first?.bundle.reviewState == .needsReview,
                  added.first?.bundle.samples.last?.visibility == .unknown else { throw error }
        }
    }

    private final class CancelSecondCapture: @unchecked Sendable {
        private let lock = NSLock()
        private var captures = 0
        private var cancel: (@Sendable () -> Void)?

        @MainActor func watch(_ video: VideoStudio) {
            lock.withLock {
                cancel = { [weak video] in
                    DispatchQueue.main.sync { MainActor.assumeIsolated { video?.cancel() } }
                }
            }
        }

        func inject(_ checkpoint: PersistenceCheckpoint) {
            guard checkpoint == .afterTrackingCapture else { return }
            let action = lock.withLock {
                captures += 1
                return captures == 2 ? cancel : nil
            }
            action?()
        }
    }

    private static func verifyReviewAndCorrection(projectID: UUID, clip: ClipRecord, anchor: ManualMaskFrame,
                                                  measuredFrame: ManualMaskFrame, published: SavedTrackedMask,
                                                  state: ProjectCoordinator, worker: WorkerClient) async throws {
        guard let revision = try state.trackedMasks(projectID: projectID, frame: anchor).first(where: { $0.id == published.revisionID }),
              let originalPlane = try revision.coverage(at: measuredFrame, read: state.artifact),
              revision.frameRange == 1..<4, revision.sample(at: anchor)?.visibility == .visible else {
            throw MaskBundleError.sourceMismatch
        }
        let approvedFrame = try revision.sourceRange(for: 2..<3)
        let reviewed = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 3, frame: anchor,
            regionID: revision.regionID, priorManifestDigest: revision.manifestDigest, sourceRange: approvedFrame)
        guard let approved = try state.trackedMasks(projectID: projectID, frame: anchor).first(where: { $0.id == reviewed.maskRevisionID }),
              approved.frameRange == 2..<3, approved.bundle.reviewState == .approved else {
            throw MaskBundleError.reviewRequired
        }
        _ = try state.saveManualMask(projectID: projectID, expectedRevision: 3, frame: measuredFrame, label: revision.label,
            edits: [ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0.2, y: 0.25), to: MaskPoint(x: 0.45, y: 0.55)))],
            viewport: MaskViewRect(x: 0, y: 0, width: 288, height: 512),
            correction: ManualMaskCorrection(regionID: revision.regionID, priorManifestDigest: revision.manifestDigest))
        guard let pending = try state.manualMasks(projectID: projectID, frame: measuredFrame).first,
              pending.id == revision.regionID, pending.reviewState == .proposed else { throw MaskBundleError.invalidReview }
        _ = try state.reviewMaskRevision(projectID: projectID, expectedRevision: 4, frame: measuredFrame,
            regionID: pending.id, priorManifestDigest: pending.manifestDigest, sourceRange: pending.sourceRange)
        guard let newAnchor = try state.manualMasks(projectID: projectID, frame: measuredFrame).first else {
            throw MaskBundleError.reviewRequired
        }
        let plan = try state.planMaskRetrack(projectID: projectID, frame: measuredFrame, regionID: newAnchor.id,
                                             approvedAnchorDigest: newAnchor.manifestDigest)
        let request = VideoMaskTracking.Request(projectID: projectID, expectedRevision: 4, clip: clip,
            anchor: measuredFrame, regionID: newAnchor.id, priorManifestDigest: newAnchor.manifestDigest,
            sourceRange: plan.sourceRange, revisionID: UUIDv7.make(),
            additionalAnchorManifestDigests: plan.additionalAnchorManifestDigests)
        let direct = try await VideoMaskTracking.run(request, state: state, worker: worker)
        guard direct.count == 1, let retracked = direct.first else {
            throw ContractError.invalid("The corrective tracking request must publish one chunk.")
        }
        guard let updated = try state.trackedMasks(projectID: projectID, frame: measuredFrame).first(where: { $0.id == retracked.revisionID }),
              updated.bundle.maskTrackID == revision.bundle.maskTrackID, updated.frameRange == 2..<4,
              updated.bundle.samples.map(\.provenance.kind) == [.manualAnchor, .manualAnchor],
              try updated.coverage(at: measuredFrame, read: state.artifact)?.sha256 == newAnchor.plane.sha256,
              originalPlane.sha256 != newAnchor.plane.sha256, try state.clip(id: clip.id) == clip else {
            throw ContractError.invalid("Correction did not create a new same-track proposal with exact approved anchors.")
        }
        try state.verifyIntegrity()
        print("tracked review passed: exact partial approval and same-track two-anchor correction on the rotated VFR source")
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
#endif
