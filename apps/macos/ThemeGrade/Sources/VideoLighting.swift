import AVFoundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

struct LightingSelection: Equatable, Sendable {
    let project: ProjectRecord
    let clip: ClipRecord
    let digest: String
    let index: String
    let reference: UUID?
    let shotMap: String?
    let cuts: Set<Int>
    let range: Range<Int>
    let maskDigest: String?
    let maskRange: RationalRange?
}

struct LightingReview: Identifiable, Sendable {
    let id = UUID()
    let selection: LightingSelection
    let proposal: LightingProposal
    let plan: FrozenLocalGrade?

    func editing(_ settings: LightingSettings) throws -> Self {
        Self(selection: selection, proposal: try proposal.analysis.propose(settings), plan: plan)
    }

    struct Comparison: Sendable {
        let reviewID: UUID
        let offset: Int
        let before: CGImage
        let after: CGImage
        let savedClipping: Double
        let proposedClipping: Double
        let savedLUTClipping: UInt64
        let proposedLUTClipping: UInt64
    }
}

extension VideoStudio {
    func lightingSelection(mask: VideoLocalGradeMask?) -> LightingSelection? {
        guard canUseSource, !hasDraftControls, let project, let clip, clip == studio.clip, let source,
              let sourceFrameIndexDigest else { return nil }
        let samples = source.frameIndex.samples
        var start = max(cuts.filter { $0 <= sample }.max() ?? 0, rangeStart)
        var end = min(cuts.filter { $0 > sample }.min() ?? samples.count, rangeEnd ?? samples.count)
        if let mask {
            start = max(start, samples.firstIndex { $0.pts >= mask.sourceRange.start } ?? samples.count)
            end = min(end, samples.firstIndex { $0.pts >= mask.sourceRange.end } ?? samples.count)
        }
        guard start >= 0, end <= samples.count, start < end, (start..<end).contains(sample) else { return nil }
        return LightingSelection(project: project, clip: clip, digest: source.sha256,
            index: sourceFrameIndexDigest, reference: studio.primaryReference?.id, shotMap: shotMapDigest,
            cuts: cuts, range: start..<end, maskDigest: mask?.manifestDigest, maskRange: mask?.sourceRange)
    }

    private func checkLightingSelection(_ selected: LightingSelection, mask: VideoLocalGradeMask?) throws -> ProjectCoordinator {
        guard let state = studio.coordinator, lightingSelection(mask: mask) == selected,
              try state.project(id: selected.project.id).revision == selected.project.revision else {
            throw ContractError.invalid("The shot, saved grade, source or reference changed. Analyse this shot again.")
        }
        if let mask {
            _ = try state.regionPlanningScope(projectID: selected.project.id, expectedRevision: selected.project.revision,
                clipID: selected.clip.id, baseGradeID: selected.clip.workingGradeID,
                maskRevisionDigest: mask.manifestDigest, sourceRange: mask.sourceRange)
        }
        return state
    }

    func prepareLighting(settings: LightingSettings, patch: StillReferenceRectangle?, mask: VideoLocalGradeMask?,
                         onReady: @escaping @MainActor (LightingReview) -> Void) throws {
        guard operation == nil, canFitCurrentFrame, let selection = lightingSelection(mask: mask), let recipe,
              let source, settings.exposure || settings.balance, mask != nil || patch != nil,
              !settings.subjectOnly || mask != nil,
              settings.separateBackground == (mask != nil && patch != nil),
              !settings.separateBackground || settings.subjectOnly,
              !settings.anchors.isEmpty, settings.anchors.allSatisfy(selection.range.contains) else {
            throw ContractError.invalid("Select an anchor and the required patch or reviewed track in this shot.")
        }
        stop()
        let library = Studio.SourceLibrary(try checkLightingSelection(selection, mask: mask))
        launchOperation(status: "Measuring light across \(selection.range.count) source frames…") { video, generation in
            let work = Task.detached(priority: .userInitiated) {
                var track: LightingTrack?
                if let digest = selection.maskDigest {
                    let bundle = try MaskBundle.decode(library.artifact(digest: digest))
                    guard bundle.binding.sourceAssetID == selection.clip.sourceAssetID,
                          bundle.binding.sourceMediaDigest == source.sha256, bundle.binding.frameIndexDigest == selection.index,
                          bundle.reviewState == .approved else { throw MaskBundleError.sourceMismatch }
                    track = LightingTrack(bundle: bundle, digest: digest, library: library)
                }
                let analysis = try await VideoLightingAnalysis.analyse(source: source, base: recipe, frames: selection.range,
                    cuts: selection.cuts, patch: patch, track: track, balance: settings.balance)
                let last = source.frameIndex.samples[selection.range.upperBound - 1]
                let range = try RationalRange(start: source.frameIndex.samples[selection.range.lowerBound].pts,
                                              end: RationalTime(CMTimeAdd(last.time, last.length)))
                let plan = try recipe.hasSpatialEdits ?
                    library.freezeLocalGrade(gradeID: selection.clip.workingGradeID, sourceRange: range) : nil
                return try LightingReview(selection: selection, proposal: analysis.propose(settings), plan: plan)
            }
            let review = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try video.checkOperation(generation)
            _ = try video.checkLightingSelection(selection, mask: mask)
            try review.proposal.analysis.sourceVersion.checkCurrent()
            onReady(review)
            video.status = "Lighting analysis finished. Review before applying."
        }
    }

    func compareLighting(_ review: LightingReview, offset: Int, mask: VideoLocalGradeMask?) async throws -> LightingReview.Comparison {
        guard let renderer = studio.renderer, review.proposal.corrections.indices.contains(offset) else {
            throw ContractError.invalid("This comparison is unavailable.")
        }
        _ = try checkLightingSelection(review.selection, mask: mask)
        let lut = try studio.lut(for: review.proposal.recipe)
        let work = Task.detached(priority: .userInitiated) {
            try await review.proposal.preview(offset: offset, renderer: renderer, lut: lut, plan: review.plan)
        }
        let pair = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        _ = try checkLightingSelection(review.selection, mask: mask)
        return LightingReview.Comparison(reviewID: review.id, offset: offset, before: pair.before.image, after: pair.after.image,
            savedClipping: pair.before.clippedFraction, proposedClipping: pair.after.clippedFraction,
            savedLUTClipping: pair.before.lutDomainClipped, proposedLUTClipping: pair.after.lutDomainClipped)
    }

    func applyLighting(_ review: LightingReview, comparison: LightingReview.Comparison,
                       mask: VideoLocalGradeMask?) throws {
        let selected = review.selection
        let state = try checkLightingSelection(selected, mask: mask)
        guard operation == nil, comparison.reviewID == review.id, review.proposal.changesFrame(at: comparison.offset),
              review.proposal.analysis.base == recipe,
              review.proposal.recipe != recipe else {
            throw ContractError.invalid("Review a changed frame from the current lighting proposal before applying.")
        }
        try review.proposal.analysis.sourceVersion.checkCurrent()
        let label = review.proposal.settings.separateBackground ? "Subject and background lighting"
            : review.proposal.settings.subjectOnly ? "Adaptive subject lighting" : "Adaptive shot lighting"
        _ = try state.commitManualGrade(projectID: selected.project.id, expectedRevision: selected.project.revision,
            clipID: selected.clip.id, baseGradeID: selected.clip.workingGradeID,
            recipe: review.proposal.recipe, label: label)
        try studio.refreshProject(choose: selected.clip.id)
        synchronizeGrade()
        status = "\(label) saved. Undo restores the previous grade."
    }
}
