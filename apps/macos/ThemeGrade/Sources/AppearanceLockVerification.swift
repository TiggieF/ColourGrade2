import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum AppearanceLockVerification {
    static func run(state: ProjectCoordinator, projectID: UUID, clipID: UUID, baselineID: UUID,
                    maskTrackID: UUID, mask: SavedManualMask, source: VideoSource, asset: AssetRecord,
                    exportRange: RationalRange, options: VideoEncodeOptions, geometry: VideoOutputGeometry,
                    output: OutputBinding, destination: URL, inside: Int, outside: Int) async throws {
        let prior = try state.clip(id: clipID)
        _ = try state.pinAppearance(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            clipID: clipID, baseGradeID: prior.workingGradeID, maskTrackID: maskTrackID,
            maskRevisionDigest: mask.manifestDigest, sourceRange: mask.sourceRange, baselineGradeVersionID: baselineID)
        let pinned = try state.clip(id: clipID)
        var edited = try state.recipe(gradeID: pinned.workingGradeID)
        edited.globalOps.exposureEV = -0.75
        edited.globalOps.warmth = 0.35
        edited.globalOps.tint = -0.2
        _ = try state.commitManualGrade(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            clipID: clipID, baseGradeID: pinned.workingGradeID, recipe: edited, label: "Edit globally with a pinned region")
        let saved = try state.clip(id: clipID)
        let locked = try state.recipe(gradeID: saved.workingGradeID)
        guard locked.appearanceLocks.count == 1, let lock = locked.appearanceLocks.first,
              lock.baselineGradeVersionID == baselineID else {
            throw ContractError.invalid("The working grade did not preserve the pinned appearance of its ancestor.")
        }
        let baseline = try state.recipe(gradeID: baselineID)
        let baselinePlan = try state.previewLocalGrade(gradeID: baselineID)
        let frozen = try state.freezeLocalGrade(gradeID: saved.workingGradeID, sourceRange: exportRange)
        guard frozen.dependencyDigests.contains(mask.manifestDigest), frozen.dependencyDigests.contains(lock.baselineRecipeDigest) else {
            throw ContractError.invalid("The native lock snapshot did not retain the reviewed mask and baseline recipe.")
        }
        let width = source.orientedWidth, height = source.orientedHeight
        let cpu = try ColorRenderer(), metal = try ColorRenderer(backend: .metal)
        let sample = source.frameIndex.samples[1]
        let reader = try await VideoMedia.openFrameSource(source, startingAt: sample.time)
        guard let pixels = try reader.frame(), pixels.pts == sample.time else {
            throw ContractError.invalid("The exact appearance-lock verification frame could not be decoded.")
        }
        let expected = try VideoStudio.renderGradedVideoFrame(pixels.rgba, width: width, height: height,
            recipe: baseline.resolved(at: sample.pts), renderer: cpu, lut: nil, frame: sample,
            localGrade: baselinePlan, finalWorkingLinear: true).rgba
        var unlocked = locked.resolved(at: sample.pts)
        unlocked.appearanceLocks = []
        let changed = try cpu.render(pixels.rgba, width: width, height: height, recipe: unlocked,
                                     finalWorkingLinear: true).rgba
        let native = try VideoStudio.renderGradedVideoFrame(pixels.rgba, width: width, height: height,
            recipe: locked.resolved(at: sample.pts), renderer: cpu, lut: nil, frame: sample,
            localGrade: frozen, finalWorkingLinear: true).rgba
        let gpu = try VideoStudio.renderGradedVideoFrame(pixels.rgba, width: width, height: height,
            recipe: locked.resolved(at: sample.pts), renderer: metal, lut: nil, frame: sample,
            localGrade: frozen, finalWorkingLinear: true).rgba
        let maximumCPUAndMetalError = zip(native, gpu).map { abs($0 - $1) }.max() ?? .infinity
        guard maximumCPUAndMetalError <= 0.00002,
              (0..<3).allSatisfy({ native[inside + $0] == expected[inside + $0] && native[outside + $0] == changed[outside + $0] }),
              (0..<3).contains(where: { abs(native[inside + $0] - changed[inside + $0]) > 0.02 }) else {
            throw ContractError.invalid("The appearance lock did not restore the evaluated baseline RGB, preserve the surrounding grade, or stay within backend parity.")
        }

        let project = try state.project(id: projectID)
        let token = UUIDv7.make()
        let proof = try NativeExportSnapshot.prepare(state: state, project: project, clip: saved, asset: asset,
            recipe: locked, output: output, destinationToken: token)
        let job = try state.beginVideoExport(projectID: projectID, expectedRevision: project.revision,
            snapshot: proof.snapshot, destination: destination, destinationToken: token)
        let stage = try state.reserveVideoStage(job)
        let encoded = try VideoStudio.encodeVideo(source: source, recipe: locked, renderer: metal, lut: nil,
            destination: stage.output, options: options, geometry: geometry, localGrade: proof.localGrade)
        try state.completeVideoExport(job, outputSHA256: encoded.outputSHA256,
            receipt: CanonicalJSON.encode(["output_sha256": encoded.outputSHA256]))
        try? state.discardVideoStage(job)
        let replacement = try await VideoMedia.inspect(destination)
        let secondFrame = replacement.frameIndex.samples[1]
        let replacementReader = try await VideoMedia.openFrameSource(replacement, startingAt: secondFrame.time)
        let encodedExpected = try VideoStudio.renderGradedVideoFrame(pixels.rgba, width: width, height: height,
            recipe: locked.resolved(at: sample.pts), renderer: cpu, lut: nil, frame: sample, localGrade: frozen).rgba
        guard let decoded = try replacementReader.frame(), decoded.pts == secondFrame.time,
              encoded.frameCount == 3, (0..<3).allSatisfy({ channel in
                  abs(decoded.rgba[inside + channel] - encodedExpected[inside + channel]) < 0.018 &&
                  abs(decoded.rgba[outside + channel] - encodedExpected[outside + channel]) < 0.018
              }) else {
            throw ContractError.invalid("The reopened ProRes master lost the locked appearance.")
        }
        _ = try state.unlockAppearance(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            clipID: clipID, baseGradeID: saved.workingGradeID, lockIDs: [lock.id])
        let current = try state.clip(id: clipID)
        guard try state.recipe(gradeID: current.workingGradeID).appearanceLocks.isEmpty,
              try state.recipe(gradeID: saved.workingGradeID) == locked else {
            throw ContractError.invalid("Unlock rewrote a historical grade.")
        }
        print("Verified a pinned ancestor with its own local layer, full-RGB restoration in CPU and Metal, ProRes replay, and explicit immutable unlock.")
        print("CPU/Metal maximum absolute channel error \(maximumCPUAndMetalError); locked master \(encoded.outputSHA256)")
    }
}
