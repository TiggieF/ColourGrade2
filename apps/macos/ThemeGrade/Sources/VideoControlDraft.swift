import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

/// A session draft belongs to a single occurrence on a specific source grid.
/// Relative trims keep any authored lighting changes inside its interval.
struct VideoControlDraft: Sendable {
    let projectID: UUID
    let clipID: UUID
    let mappingID: UUID
    let baseGradeID: UUID
    let indexDigest: String
    let scope: VideoStudio.VideoEditScope
    let frames: Range<Int>
    let anchor: Int
    let rangeStart: Int
    let rangeStartWasSet: Bool
    let rangeEnd: Int?
    var exposureTrim = 0.0
    var saturationTrim = 0.0
    var warmthTrim = 0.0
    var tintTrim = 0.0
    var contrastTrim = 0.0
    /// Recorded in the draft journal. A save elsewhere in the project moves it without invalidating the draft.
    var projectRevision: Int64 = 0

    func matches(_ clip: ClipRecord, indexDigest: String?) -> Bool {
        projectID == clip.projectID && clipID == clip.id && mappingID == clip.mappingID &&
            baseGradeID == clip.workingGradeID && self.indexDigest == indexDigest
    }

    private func trimmed(_ original: OpsV1) -> OpsV1 {
        var ops = original
        ops.exposureEV = min(4, max(-4, original.exposureEV + exposureTrim))
        ops.saturation = min(2, max(0, original.saturation + saturationTrim))
        ops.warmth = min(1, max(-1, original.warmth + warmthTrim))
        ops.tint = min(1, max(-1, original.tint + tintTrim))
        ops.contrast = min(1.5, max(0.5, original.contrast + contrastTrim))
        return ops
    }

    /// True when no control has moved, so the draft can be dropped.
    var isUnchanged: Bool {
        exposureTrim == 0 && saturationTrim == 0 && warmthTrim == 0 && tintTrim == 0 && contrastTrim == 0
    }

    func preview(_ saved: RecipeV1, at frame: VideoFrameSample) -> RecipeV1 {
        guard frames.contains(frame.sampleIndex) else { return saved }
        var result = saved
        result.globalOps = trimmed(saved.globalOps)
        return result
    }

    func applying(to recipe: RecipeV1, index: VideoFrameIndex) throws -> RecipeV1 {
        let samples = index.samples
        guard !frames.isEmpty, frames.lowerBound >= 0, frames.upperBound <= samples.count else {
            throw VideoMediaError.read("The draft no longer fits this clip.")
        }
        let start = samples[frames.lowerBound].pts
        let end = try frames.upperBound == samples.count ? RationalTime(index.coverage.end) : samples[frames.upperBound].pts
        let range = try RationalRange(start: start, end: end)
        let initial = trimmed(recipe.resolved(at: start).globalOps)
        var next = try recipe.replacing(range, with: initial, sampleTimes: samples.map(\.pts))
        guard !recipe.globalKeyframes.isEmpty else { return next }

        // Preserve all other animated fields. A held key is needed only where
        // the actual sample changes. Validation rejects an oversized edit.
        var previous = initial
        var anchors = next.globalKeyframes
        for frame in samples[frames].dropFirst() {
            let desired = trimmed(recipe.resolved(at: frame.pts).globalOps)
            if desired != previous {
                anchors.append(.init(sourceTime: frame.pts, ops: desired, interpolation: .hold))
                previous = desired
            }
        }
        next.globalKeyframes = anchors.sorted { $0.sourceTime < $1.sourceTime }
        try next.validated()
        return next
    }
}

extension VideoStudio {
    var pendingDraft: VideoControlDraft? {
        guard let selected = studio.clip else { return nil }
        return controlDrafts[selected.id]
    }

    var activeDraft: VideoControlDraft? {
        guard let pendingDraft, let clip, selectionMatches,
              pendingDraft.matches(clip, indexDigest: sourceFrameIndexDigest),
              let selected = studio.clip, pendingDraft.matches(selected, indexDigest: studio.asset?.frameIndexDigest)
        else { return nil }
        return pendingDraft
    }

    var hasDraftControls: Bool { pendingDraft != nil }

    func hasDraft(in projectID: UUID) -> Bool {
        controlDrafts.values.contains { $0.projectID == projectID }
    }

    var projectHasDraft: Bool { project.map { hasDraft(in: $0.id) } ?? false }

    func discardControlDraft() {
        guard let pendingDraft else { return }
        controlDrafts[pendingDraft.clipID] = nil
        if selectionMatches { seek(sample) }
    }

    func initialControlDraft() -> VideoControlDraft? {
        guard let clip, let digest = sourceFrameIndexDigest, !hasDraftControls,
              clip.workingGradeID == studio.clip?.workingGradeID,
              clip.mappingID == studio.clip?.mappingID else { return nil }
        let left = scope == .shot ? (cuts.filter { $0 <= sample }.max() ?? 0) : rangeStart
        let right = scope == .shot ? (cuts.filter { $0 > sample }.min() ?? frameCount) : (rangeEnd ?? frameCount)
        guard left >= 0, left <= sample, sample < right, right <= frameCount else {
            issue = "Move to a frame inside the selected range to start an adjustment."
            return nil
        }
        return VideoControlDraft(projectID: clip.projectID, clipID: clip.id, mappingID: clip.mappingID,
                                 baseGradeID: clip.workingGradeID, indexDigest: digest, scope: scope,
                                 frames: left..<right, anchor: sample, rangeStart: rangeStart,
                                 rangeStartWasSet: rangeStartWasSet, rangeEnd: rangeEnd,
                                 projectRevision: studio.project?.revision ?? 0)
    }
}
