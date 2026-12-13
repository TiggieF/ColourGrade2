#if THEMEGRADE_VERIFICATION
import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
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
        let pixels: [Float]
        do {
            let reader = try await VideoMedia.openFrameSource(source, startingAt: sample.time)
            guard let frame = try reader.frame(), frame.pts == sample.time else {
                throw ContractError.invalid("The exact appearance-lock verification frame could not be decoded.")
            }
            pixels = frame.rgba
        }
        let expected = try VideoStudio.renderGradedVideoFrame(pixels, width: width, height: height,
            recipe: baseline.resolved(at: sample.pts), renderer: cpu, lut: nil, frame: sample,
            localGrade: baselinePlan, finalWorkingLinear: true).rgba
        var unlocked = locked.resolved(at: sample.pts)
        unlocked.appearanceLocks = []
        let changed = try cpu.render(pixels, width: width, height: height, recipe: unlocked,
                                     finalWorkingLinear: true).rgba
        let native = try VideoStudio.renderGradedVideoFrame(pixels, width: width, height: height,
            recipe: locked.resolved(at: sample.pts), renderer: cpu, lut: nil, frame: sample,
            localGrade: frozen, finalWorkingLinear: true).rgba
        let gpu = try VideoStudio.renderGradedVideoFrame(pixels, width: width, height: height,
            recipe: locked.resolved(at: sample.pts), renderer: metal, lut: nil, frame: sample,
            localGrade: frozen, finalWorkingLinear: true).rgba
        var maximumCPUAndMetalError: Float = 0
        for (cpuChannel, metalChannel) in zip(native, gpu) {
            maximumCPUAndMetalError = max(maximumCPUAndMetalError, abs(cpuChannel - metalChannel))
        }
        var maximumLockedDifference: Float = 0
        for channel in 0..<3 {
            let lockedIndex = inside + channel
            let unlockedIndex = outside + channel
            guard native[lockedIndex] == expected[lockedIndex], native[unlockedIndex] == changed[unlockedIndex] else {
                throw ContractError.invalid("The appearance lock did not restore the evaluated baseline RGB and preserve the surrounding grade.")
            }
            maximumLockedDifference = max(maximumLockedDifference, abs(native[lockedIndex] - changed[lockedIndex]))
        }
        guard maximumCPUAndMetalError <= 0.00002, maximumLockedDifference > 0.02 else {
            throw ContractError.invalid("The protected region was indistinguishable from the global edit or exceeded backend tolerance.")
        }
        let preview = try VideoStudio.renderPreview(pixels, source: source, recipe: locked.resolved(at: sample.pts),
            renderer: cpu, lut: nil, frame: sample, localGrade: state.previewLocalGrade(gradeID: saved.workingGradeID))
        guard let originalDisplay = preview.original.dataProvider?.data, let gradedDisplay = preview.graded.dataProvider?.data,
              (originalDisplay as Data) != (gradedDisplay as Data), preview.graded.width == preview.proxy.width,
              preview.graded.height == preview.proxy.height else {
            throw ContractError.invalid("The native viewer did not display the locked grade at the expected preview size.")
        }

        let project = try state.project(id: projectID)
        let token = UUIDv7.make()
        let proof = try NativeExportSnapshot.prepare(state: state, project: project, clip: saved, asset: asset,
            recipe: locked, output: output, destinationToken: token)
        let job = try state.beginVideoExport(projectID: projectID, expectedRevision: project.revision,
            snapshot: proof.snapshot, destination: destination, destinationToken: token)
        let stage = try state.reserveVideoStage(job)
        let encoded = try await VideoStudio.encodeVideo(source: source, recipe: locked, renderer: metal, lut: nil,
            destination: stage.output, options: options, geometry: geometry, localGrade: proof.localGrade)
        try state.completeVideoExport(job, outputSHA256: encoded.outputSHA256,
            receipt: CanonicalJSON.encode(["output_sha256": encoded.outputSHA256]))
        try? state.discardVideoStage(job)
        let replacement = try await VideoMedia.inspect(destination)
        let secondFrame = replacement.frameIndex.samples[1]
        let replacementReader = try await VideoMedia.openFrameSource(replacement, startingAt: secondFrame.time)
        let encodedExpected = try VideoStudio.renderGradedVideoFrame(pixels, width: width, height: height,
            recipe: locked.resolved(at: sample.pts), renderer: cpu, lut: nil, frame: sample, localGrade: frozen).rgba
        guard let decoded = try replacementReader.frame(), decoded.pts == secondFrame.time, encoded.frameCount == 3 else {
            throw ContractError.invalid("The reopened ProRes master lost the expected presentation samples.")
        }
        for location in [inside, outside] {
            for channel in 0..<3 {
                let index = location + channel
                guard abs(decoded.rgba[index] - encodedExpected[index]) < 0.018 else {
                    throw ContractError.invalid("The reopened ProRes master lost the locked appearance.")
                }
            }
        }
        var gradeToUnlock = saved.workingGradeID
        if ProcessInfo.processInfo.environment["THEMEGRADE_VERIFY_PROTECTED_REFERENCE"] == "1" {
            gradeToUnlock = try await verifyReferenceFit(root: destination.deletingLastPathComponent(), projectID: projectID,
                clipID: clipID, locked: locked, source: source, frame: sample, pixels: pixels, expected: expected,
                prior: native, inside: inside, outside: outside, renderer: cpu)
        }
        if ProcessInfo.processInfo.environment["THEMEGRADE_VERIFY_PAIRED_VIDEO_REFERENCE"] == "1" {
            gradeToUnlock = try await verifyPairedReferenceFit(root: destination.deletingLastPathComponent(), projectID: projectID,
                clipID: clipID, source: source, frame: sample, pixels: pixels, renderer: cpu)
        }
        _ = try state.unlockAppearance(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            clipID: clipID, baseGradeID: gradeToUnlock, lockIDs: [lock.id])
        let current = try state.clip(id: clipID)
        guard try state.recipe(gradeID: current.workingGradeID).appearanceLocks.isEmpty,
              try state.recipe(gradeID: saved.workingGradeID) == locked else {
            throw ContractError.invalid("Unlock rewrote a historical grade.")
        }
        print("Verified a pinned ancestor with its own local layer, native preview, full-RGB restoration in CPU and Metal, ProRes replay, and explicit immutable unlock.")
        print("CPU/Metal maximum absolute channel error \(maximumCPUAndMetalError); locked master \(encoded.outputSHA256)")
    }

    private static func verifyReferenceFit(
        root: URL, projectID: UUID, clipID: UUID, locked: RecipeV1, source: VideoSource, frame: VideoFrameSample,
        pixels: [Float], expected: [Float], prior: [Float], inside: Int, outside: Int, renderer: ColorRenderer
    ) async throws -> UUID {
        let studio = Studio(root: root) { renderer }
        studio.selectProject(projectID)
        studio.selectClip(clipID)
        guard let state = studio.coordinator, let clip = studio.clip else {
            throw ContractError.invalid("Could not reopen the protected reference fixture.")
        }
        let width = source.orientedWidth, height = source.orientedHeight
        var referenceRecipe = locked.resolved(at: frame.pts)
        referenceRecipe.localLayers = []
        referenceRecipe.appearanceLocks = []
        referenceRecipe.globalOps.exposureEV = 0.25
        let referencePixels = try renderer.render(pixels, width: width, height: height, recipe: referenceRecipe,
                                                  viewProfile: .sRGB).rgba
        let referenceURL = root.appending(path: "protected-reference.png")
        try StillMedia.encode(referencePixels, width: width, height: height, preset: .png).write(to: referenceURL)
        studio.facets = [.exposure]
        studio.importStill(referenceURL, asReference: true)
        guard let target = studio.reference, let referenceID = studio.primaryReference?.id else {
            throw ContractError.invalid(studio.error ?? "Could not bind the protected reference.")
        }

        let video = VideoStudio(studio: studio)
        defer { video.close() }
        video.reopenSelected()
        await video.operation?.value
        video.seek(frame.sampleIndex)
        try await waitForReferencePreview(video)
        var pending: VideoReferenceMatch?
        try video.fitOfflineReference(target, referenceID: referenceID, label: "Protected reference", version: .enhanced) {
            pending = $0
        }
        await video.operation?.value
        guard let pending, try state.clip(id: clipID).workingGradeID == clip.workingGradeID else {
            throw ContractError.invalid(video.issue ?? "The protected fit did not produce an unapplied candidate. \(video.status)")
        }
        let review = try await video.reviewOfflineReference(pending)
        try video.applyOfflineReference(pending, reviewed: review)
        let reopened = try ProjectCoordinator(root: root)
        let grade = try reopened.recipe(gradeID: pending.gradeID)
        guard grade.appearanceLocks == locked.appearanceLocks, grade.localLayers == locked.localLayers,
              try reopened.clip(id: clipID).workingGradeID == pending.gradeID else {
            throw ContractError.invalid("The saved reference fit changed the reviewed spatial dependencies.")
        }
        let plan = try reopened.previewLocalGrade(gradeID: pending.gradeID)
        let applied = try VideoStudio.renderGradedVideoFrame(pixels, width: width, height: height,
            recipe: grade.resolved(at: frame.pts), renderer: renderer, lut: nil, frame: frame,
            localGrade: plan, finalWorkingLinear: true).rgba
        guard (0..<3).allSatisfy({ applied[inside + $0] == expected[inside + $0] }),
              abs(applied[outside] - prior[outside]) > 0.02 else {
            throw ContractError.invalid("The fitted grade did not preserve the protected RGB and change the surroundings.")
        }

        try await verifyReferenceMaster(video, destination: root.appending(path: "protected-reference-master.mov"),
            reopened: reopened, source: source, recipe: grade, frame: frame, pixels: pixels,
            renderer: renderer, plan: plan, locations: [inside, outside])
        print("Verified an enhanced reference fit with reviewed protection, exact saved dependencies, RGB replay and ProRes export.")
        return pending.gradeID
    }

    private static func verifyPairedReferenceFit(
        root: URL, projectID: UUID, clipID: UUID, source: VideoSource, frame: VideoFrameSample,
        pixels: [Float], renderer: ColorRenderer
    ) async throws -> UUID {
        let studio = Studio(root: root) { renderer }
        studio.selectProject(projectID)
        studio.selectClip(clipID)
        guard let state = studio.coordinator, let project = studio.project, let clip = studio.clip, let base = studio.recipe else {
            throw ContractError.invalid("Could not reopen the paired video reference fixture.")
        }
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        video.reopenSelected()
        await video.operation?.value
        video.seek(frame.sampleIndex)
        try await waitForReferencePreview(video)
        guard let capture = video.manualMaskFrame else {
            throw ContractError.invalid("The paired match did not reach the indexed source frame.")
        }
        let viewport = MaskViewRect(x: 0, y: 0, width: Double(capture.orientedWidth), height: Double(capture.orientedHeight))
        let area = ManualMaskEdit(operation: .add, shape: .box(
            from: MaskPoint(x: 0.55, y: 0.06), to: MaskPoint(x: 0.97, y: 0.94)))
        let saved = try state.saveManualMask(projectID: project.id, expectedRevision: project.revision, frame: capture,
            label: "Paired reference subject", edits: [area], viewport: viewport, previewSourceURL: source.url)
        guard let regionID = saved.regionID, let revision = saved.afterRevision,
              let proposed = try state.manualMasks(projectID: project.id, frame: capture).first(where: { $0.id == regionID }) else {
            throw ContractError.invalid("The paired match region did not save.")
        }
        _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: revision, frame: capture, regionID: regionID,
            priorManifestDigest: proposed.manifestDigest, sourceRange: proposed.sourceRange, previewSourceURL: source.url)
        guard let reviewed = try state.manualMasks(projectID: project.id, frame: capture).first(where: { $0.id == regionID }),
              let selected = VideoLocalGradeMask(reviewed) else {
            throw ContractError.invalid("The paired match region did not become review-approved.")
        }
        try studio.refreshProject(choose: clipID)
        let reference = root.appending(path: "paired-video-reference.png")
        let side = 96
        let referencePixels: [Float] = (0..<(side * side)).flatMap { index -> [Float] in
            let centre = (24..<72).contains(index % side) && (24..<72).contains(index / side)
            let value: Float = centre ? 0.17 : 0.70
            return [value, value, value, 1]
        }
        try StillMedia.encode(referencePixels, width: side, height: side, preset: .png).write(to: reference)
        studio.facets = [.exposure]
        studio.importStill(reference, asReference: true)
        let referenceRect = StillReferenceRectangle(250_000, 250_000, 750_000, 750_000)
        var pending: VideoReferenceMatch?
        try video.fitReviewedRegionToReference(selected, referenceRegion: referenceRect) { pending = $0 }
        await video.operation?.value
        guard let pending, try state.clip(id: clipID).workingGradeID == clip.workingGradeID else {
            throw ContractError.invalid(video.issue ?? "The paired fit did not produce an unapplied candidate. \(video.status)")
        }
        let review = try await video.reviewOfflineReference(pending)
        try video.applyOfflineReference(pending, reviewed: review)
        let reopened = try ProjectCoordinator(root: root)
        let grade = try reopened.recipe(gradeID: pending.gradeID)
        guard grade.appearanceLocks == base.appearanceLocks, grade.globalOps == base.globalOps,
              grade.globalKeyframes == base.globalKeyframes, grade.localLayers.count == base.localLayers.count + 1,
              let layer = grade.localLayers.last, layer.maskRevisionDigest == reviewed.manifestDigest,
              layer.sourceRange == reviewed.sourceRange, layer.ops.exposureEV < 0,
              try reopened.clip(id: clipID).workingGradeID == pending.gradeID else {
            throw ContractError.invalid("The paired fit did not save a local correction toward the dark reference patch.")
        }
        let plan = try reopened.previewLocalGrade(gradeID: pending.gradeID)
        let basePlan = try reopened.previewLocalGrade(gradeID: clip.workingGradeID)
        let width = source.orientedWidth, height = source.orientedHeight
        let before = try VideoStudio.renderGradedVideoFrame(pixels, width: width, height: height,
            recipe: base.resolved(at: frame.pts), renderer: renderer, lut: nil, frame: frame,
            localGrade: basePlan, finalWorkingLinear: true).rgba
        let after = try VideoStudio.renderGradedVideoFrame(pixels, width: width, height: height,
            recipe: grade.resolved(at: frame.pts), renderer: renderer, lut: nil, frame: frame,
            localGrade: plan, finalWorkingLinear: true).rgba
        let inside = ((height / 2) * width + width * 3 / 4) * 4
        let outside = ((height / 2) * width + width / 8) * 4
        guard (0..<3).allSatisfy({ after[inside + $0] < before[inside + $0] }),
              before[inside] - after[inside] > 0.01 else {
            throw ContractError.invalid("The paired fit did not darken the source area toward the selected patch.")
        }
        for row in 0..<height {
            for column in 0..<width where column < width / 2 || column >= width * 99 / 100
                || row < height * 3 / 100 || row >= height * 97 / 100 {
                let index = (row * width + column) * 4
                guard (0..<4).allSatisfy({ after[index + $0] == before[index + $0] }) else {
                    throw ContractError.invalid("The paired fit changed source pixels outside the reviewed region.")
                }
            }
        }
        let earlier = source.frameIndex.samples[0]
        let unaffectedPixels: [Float]
        do {
            let reader = try await VideoMedia.openFrameSource(source, startingAt: earlier.time)
            guard let original = try reader.frame(), original.pts == earlier.time else {
                throw ContractError.invalid("Could not independently decode the unaffected presentation sample.")
            }
            unaffectedPixels = original.rgba
        }
        let unscoped = try VideoStudio.renderGradedVideoFrame(unaffectedPixels, width: width, height: height,
            recipe: grade.resolved(at: earlier.pts), renderer: renderer, lut: nil, frame: earlier, localGrade: plan).rgba
        let originalUnscoped = try VideoStudio.renderGradedVideoFrame(unaffectedPixels, width: width, height: height,
            recipe: base.resolved(at: earlier.pts), renderer: renderer, lut: nil, frame: earlier, localGrade: basePlan).rgba
        guard unscoped == originalUnscoped else {
            throw ContractError.invalid("The paired fit changed an out-of-range presentation sample.")
        }
        try await verifyReferenceMaster(video, destination: root.appending(path: "paired-video-reference-master.mov"),
            reopened: reopened, source: source, recipe: grade, frame: frame, pixels: pixels,
            renderer: renderer, plan: plan, locations: [inside, outside])
        print("Verified paired video reference fit through a reviewed mask, exact excluded RGB and unchanged time scope, and ProRes.")
        return pending.gradeID
    }

    private static func waitForReferencePreview(_ video: VideoStudio) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while video.sourcePreview == nil || video.showingPreviousPreview || video.preparingPreview {
            guard video.issue == nil, ContinuousClock.now < deadline else {
                throw ContractError.invalid(video.issue ?? "The reference preview timed out.")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func verifyReferenceMaster(
        _ video: VideoStudio, destination: URL, reopened: ProjectCoordinator, source: VideoSource,
        recipe: RecipeV1, frame: VideoFrameSample, pixels: [Float], renderer: ColorRenderer,
        plan: FrozenLocalGrade, locations: [Int]
    ) async throws {
        video.preserveAudio = false
        video.exportVideo(.masterProRes422HQ, to: destination)
        guard let export = video.operationJob else {
            throw ContractError.invalid(video.issue ?? "The reference export did not start.")
        }
        await video.operation?.value
        guard try reopened.jobState(export) == .succeeded else {
            throw ContractError.invalid(video.issue ?? "The reference export did not finish.")
        }
        let output = try await VideoMedia.inspect(destination)
        let index = output.frameIndex.samples
        guard index.count == source.frameIndex.samples.count,
              zip(index, source.frameIndex.samples).allSatisfy({
                  $0.time == $1.time - source.frameIndex.coverage.start && $0.length == $1.length
              }) else { throw ContractError.invalid("The reference export changed presentation intervals.") }
        let reader = try await VideoMedia.openFrameSource(output, startingAt: index[frame.sampleIndex].time)
        guard let decoded = try reader.frame(), decoded.pts == index[frame.sampleIndex].time else {
            throw ContractError.invalid("The fitted master lost the reference match's presentation frame.")
        }
        let encoded = try VideoStudio.renderGradedVideoFrame(pixels, width: source.orientedWidth, height: source.orientedHeight,
            recipe: recipe.resolved(at: frame.pts), renderer: renderer, lut: nil, frame: frame, localGrade: plan).rgba
        guard locations.allSatisfy({ offset in
            (0..<3).allSatisfy { abs(decoded.rgba[offset + $0] - encoded[offset + $0]) < 0.018 }
        }) else { throw ContractError.invalid("The fitted master did not retain the regional treatment.") }
    }
}
#endif
