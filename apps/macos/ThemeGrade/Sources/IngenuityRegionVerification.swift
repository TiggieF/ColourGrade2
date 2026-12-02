import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

// Evidence-only entry point using the archived PIA24583 annotation and pixel-preserving test copy.
extension VideoWorkflowVerification {
    static func verifyIngenuityRegion(
        app: Studio, state: ProjectCoordinator, source: VideoSource, record: AssetRecord, clip: ClipRecord, output: URL
    ) async throws {
        let samples = source.frameIndex.samples
        guard source.sha256 == "925845164c5805225ec558345490212173eb98d0eaff7af6a12272e76bfe85cb",
              samples.count == 66, let worker = app.worker,
              let sourceRange = record.sourceRange, let renderer = app.renderer else {
            throw ContractError.invalid("Supply the verified, tagged Ingenuity fixture with bundled tracking enabled.")
        }
        let video = VideoStudio(studio: app)
        defer { video.close() }
        video.reopenSelected()
        try await waitForPreview(video)
        video.seek(8)
        try await waitForPreview(video)
        guard let anchor = video.manualMaskFrame, anchor.sampleIndex == 8 else {
            throw MaskBundleError.sourceMismatch
        }
        let projectID = clip.projectID
        let box = try ManualMaskEdit(operation: .add, shape: .box(
            from: MaskPoint(x: 242.0 / 512, y: 229.0 / 288),
            to: MaskPoint(x: 258.0 / 512, y: 241.0 / 288)))
        let viewport = MaskViewRect(x: 0, y: 0, width: 512, height: 288)
        _ = try state.saveManualMask(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            frame: anchor, label: "Ingenuity fuselage", edits: [box], viewport: viewport, previewSourceURL: source.url)
        guard let manual = try state.manualMasks(projectID: projectID, frame: anchor).first else {
            throw MaskBundleError.invalidReview
        }
        _ = try state.reviewMaskRevision(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            frame: anchor, regionID: manual.id, priorManifestDigest: manual.manifestDigest,
            sourceRange: manual.sourceRange, previewSourceURL: source.url)
        guard let reviewedAnchor = try state.manualMasks(projectID: projectID, frame: anchor).first else {
            throw MaskBundleError.reviewRequired
        }
        let trackingRange = try RationalRange(start: samples[8].pts, end: samples[26].pts)
        let request = VideoMaskTracking.Request(projectID: projectID, expectedRevision: try state.project(id: projectID).revision,
            clip: clip, anchor: anchor, regionID: reviewedAnchor.id, priorManifestDigest: reviewedAnchor.manifestDigest,
            sourceRange: trackingRange, revisionID: UUIDv7.make())
        let proposals = try await VideoMaskTracking.run(request, state: state, worker: worker)
        guard proposals.count == 1, let proposal = proposals.first,
              let pending = try state.trackedMasks(projectID: projectID, frame: anchor)
                .first(where: { $0.id == proposal.revisionID }),
              pending.frameRange == 8..<26, pending.bundle.size.width == 512, pending.bundle.size.height == 288,
              pending.bundle.samples[24 - 8].visibility == .unknown, pending.bundle.reviewState != .approved else {
            throw ContractError.invalid("The worker did not preserve the indexed motion span and flag the first labelled out-of-frame checkpoint.")
        }
        try state.artifact(digest: pending.manifestDigest).write(to: output.appendingPathComponent("proposed-mask.json"))
        print("Untouched proposal samples and visibility:", pending.bundle.samples.map { "\($0.sampleIndex)=\($0.visibility.rawValue)" }.joined(separator: " "))

        do {
            _ = try state.reviewMaskRevision(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
                frame: anchor, regionID: reviewedAnchor.id, priorManifestDigest: pending.manifestDigest,
                sourceRange: trackingRange, previewSourceURL: source.url)
            throw ContractError.invalid("Review unexpectedly accepted a span with an unresolved sample.")
        } catch MaskBundleError.invalidReview {
            print("Review rejected the unresolved out-of-frame span.")
        }
        var brighter = OpsV1.identity
        brighter.exposureEV = 0.5
        let pendingLayer = LocalLayerV1(id: UUIDv7.make(), maskTrackID: pending.bundle.maskTrackID,
            maskRevisionDigest: pending.manifestDigest, sourceRange: trackingRange, opacity: 1, ops: brighter)

        let preset = VideoEncodePreset.masterProRes422HQ
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
        let rate = VideoStudio.exactEncoderRate(source)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: preset, preserveAudio: false, expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1,
            sourcePixelFormat: source.decoderPixelFormat)
        let binding = OutputBinding(preset: preset.rawValue, outputProfile: .rec709, mediaKind: "video", container: "mov",
            contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight, encodedWidth: geometry.width,
            encodedHeight: geometry.height, alphaPolicy: "opaque", background: nil, imageQuality: nil, video: .object([
                "codec": .string("prores422hq"), "bit_depth": .number(10), "chroma_subsampling": .string("422"),
                "average_bitrate_bps": .null, "gop_frames": .number(1),
                "expected_frame_rate": .object(["numerator": .number(Double(rate.0)), "denominator": .number(Double(rate.1))])
            ]), audio: .null, frameRate: .null,
            platform: .object(["pixel_format": .number(Double(preset.outputPixelFormat)), "colour_tags": .string("BT.709")]),
            sourceRange: sourceRange)
        _ = try await NativeCapabilities.current()

        func publish(_ name: String, maskDigest: String?) async throws {
            guard let currentClip = video.clip, let project = video.project, let recipe = video.recipe else {
                throw ContractError.invalid("The selected grade is unavailable.")
            }
            let token = UUIDv7.make()
            let proof = try NativeExportSnapshot.prepare(state: state, project: project, clip: currentClip, asset: record,
                recipe: recipe, output: binding, destinationToken: token)
            if let maskDigest {
                guard proof.localGrade?.dependencyDigests.contains(maskDigest) == true else { throw MaskBundleError.reviewRequired }
            }
            try proof.snapshot.write(to: output.appendingPathComponent(name + ".snapshot.json"))
            let destination = output.appendingPathComponent(name + ".mov")
            let job = try state.beginVideoExport(projectID: projectID, expectedRevision: project.revision,
                snapshot: proof.snapshot, destination: destination, destinationToken: token)
            let stage = try state.reserveVideoStage(job)
            video.runReservedVideoExport(source: source, recipe: recipe, renderer: renderer, lut: nil, options: options,
                geometry: geometry, job: job, stage: stage, state: state, localGrade: proof.localGrade)
            guard let operation = video.operation else { throw ContractError.invalid("The export operation did not start.") }
            await operation.value
            guard try state.jobState(job) == .succeeded,
                  !FileManager.default.fileExists(atPath: stage.output.deletingLastPathComponent().path) else {
                throw ContractError.invalid(video.issue ?? "The export failed or retained staging.")
            }
            print(name, try VideoMedia.sourceIdentity(destination).digest)
        }

        try app.refreshProject(choose: clip.id)
        video.seek(12)
        try await waitForPreview(video)
        let originalPreview = try previewDigest(video.image)
        try await publish("identity-control", maskDigest: nil)
        try video.saveLocalGrade([pendingLayer], label: "Preview unreviewed Ingenuity track")
        try await waitForPreview(video)
        let proposedPreview = try previewDigest(video.image)
        guard proposedPreview != originalPreview else {
            throw ContractError.invalid("The proposed mask did not affect the selected viewer frame.")
        }
        guard let pendingClip = video.clip, let pendingProject = video.project, let pendingRecipe = video.recipe,
              pendingRecipe.localLayers == [pendingLayer] else {
            throw ContractError.invalid("The proposed mask was missing from the working recipe.")
        }
        do {
            _ = try NativeExportSnapshot.prepare(state: state, project: pendingProject, clip: pendingClip, asset: record,
                recipe: pendingRecipe, output: binding, destinationToken: UUIDv7.make())
            throw ContractError.invalid("The unresolved mask prepared a final export snapshot.")
        } catch MaskBundleError.reviewRequired {
            guard !FileManager.default.fileExists(atPath: output.appendingPathComponent("unresolved.mov").path),
                  !FileManager.default.fileExists(atPath: output.appendingPathComponent("unresolved.snapshot.json").path) else {
                throw ContractError.invalid("Rejected export left an output or a prepared snapshot.")
            }
            print("Unreviewed mask changed preview for sample 12, but freeze refused it before job reservation and publication.")
        }

        let reviewedRange = try RationalRange(start: samples[8].pts, end: samples[13].pts)
        let approved = try state.reviewMaskRevision(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            frame: anchor, regionID: reviewedAnchor.id, priorManifestDigest: pending.manifestDigest,
            sourceRange: reviewedRange, previewSourceURL: source.url)
        guard let accepted = try state.trackedMasks(projectID: projectID, frame: anchor)
            .first(where: { $0.id == approved.maskRevisionID }), accepted.frameRange == 8..<13,
              accepted.bundle.reviewState == .approved, accepted.manifestDigest != pending.manifestDigest else {
            throw MaskBundleError.invalidReview
        }
        try state.artifact(digest: accepted.manifestDigest).write(to: output.appendingPathComponent("approved-mask.json"))
        let acceptedLayer = LocalLayerV1(id: pendingLayer.id, maskTrackID: accepted.bundle.maskTrackID,
            maskRevisionDigest: accepted.manifestDigest, sourceRange: reviewedRange, opacity: 1, ops: brighter)
        try video.saveLocalGrade([acceptedLayer], label: "Apply reviewed Ingenuity track")
        try await waitForPreview(video)
        guard try previewDigest(video.image) == proposedPreview else {
            throw ContractError.invalid("Review changed the accepted sample's preview pixels.")
        }
        try await publish("reviewed-region", maskDigest: accepted.manifestDigest)
        try ProjectCoordinator(root: output).verifyIntegrity()
        guard try VideoMedia.sourceIdentity(source.url).digest == source.sha256 else {
            throw ContractError.invalid("The tagged source bytes changed.")
        }
        print("Reviewed source samples 8 through 12 only. Proposal and final digests:", pending.manifestDigest, accepted.manifestDigest)
        print("Sample 12 preview digests, identity then proposed/reviewed:", originalPreview, proposedPreview)
    }
}
