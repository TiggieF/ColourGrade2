import Foundation
import ThemeGradeContracts
import ThemeGradePersistence

/// The global look of one photo or video: its adjustments and LUT. Protected areas and local layers belong to
/// their own picture and are never copied (N12). A video's look is the one at the frame shown (N26).
struct CopiedGrade: Equatable {
    let sourceClipID: UUID
    let name: String
    let ops: OpsV1
    let lut: LUTReference?
}

extension Studio {
    nonisolated static let pastedGradeLabel = "Pasted grade"

    private func isVideo(_ clip: ClipRecord) -> Bool { mediaLibrary[clip.sourceAssetID]?.mediaKind == .video }

    /// The time of the frame the open video shows, when `video` shows this clip.
    private func shownTime(_ clipID: UUID, video: VideoStudio?) -> RationalTime? {
        guard let video, video.clip?.id == clipID, let samples = video.source?.frameIndex.samples,
              samples.indices.contains(video.sample) else { return nil }
        return samples[video.sample].pts
    }

    /// Why the grade of a photo or video can't be copied now, or nil.
    func copyGradeBlocker(_ clipID: UUID? = nil, video: VideoStudio? = nil) -> String? {
        guard let id = clipID ?? clip?.id, clips.contains(where: { $0.id == id }) else { return "Open a photo or video first." }
        if id == clip?.id, draft != nil { return "Let go of the slider or press Esc to finish your unsaved change first." }
        if let video, video.clip?.id == id, video.hasDraftControls { return "Save or discard the video's change first." }
        return nil
    }

    /// Why a copied grade can't be pasted onto a photo or video now, or nil.
    func pasteGradeBlocker(_ clipID: UUID? = nil, video: VideoStudio? = nil) -> String? {
        guard copiedGrade != nil else { return "Copy a grade first (⇧⌘C)." }
        guard let id = clipID ?? clip?.id, clips.contains(where: { $0.id == id }) else { return "Open a photo or video first." }
        if isBusy || nativeExport != nil || isImporting { return "Wait for the current task to finish." }
        if id == clip?.id {
            if draft != nil { return "Let go of the slider or press Esc to finish your unsaved change first." }
            if isPreviewing || pendingStillRegionFit != nil {
                return "Keep or discard the version you're previewing first."
            }
        }
        if let video, video.clip?.id == id {
            if video.hasDraftControls { return "Save or discard the video's change first." }
            if video.operation != nil { return "Wait for the video's current task to finish." }
        }
        return nil
    }

    /// Copies the current adjustments and LUT of a photo or video, the open one by default. A video gives the
    /// adjustments of the frame shown, or of its first change when it isn't open. Nothing is saved.
    func copyGrade(from clipID: UUID? = nil, video: VideoStudio? = nil) {
        if let blocker = copyGradeBlocker(clipID, video: video) { error = blocker; return }
        guard let id = clipID ?? clip?.id, let source = clips.first(where: { $0.id == id }) else { return }
        perform { state in
            let recipe = try state.recipe(gradeID: source.workingGradeID)
            var ops = recipe.globalOps
            if isVideo(source), let time = shownTime(id, video: video) ?? recipe.globalKeyframes.first?.sourceTime {
                ops = recipe.resolved(at: time).globalOps
            }
            let name = clipName(source)
            copiedGrade = CopiedGrade(sourceClipID: id, name: name, ops: ops, lut: recipe.globalLUT)
            status = "Copied the grade of \(name)\(isVideo(source) ? " at this frame" : ""). "
                + "Open another photo or video and choose Paste Grade (⇧⌘V)."
        }
    }

    /// Saves the copied adjustments and LUT as a new current version of a photo or video, the open one by default.
    /// A video gets them for its whole length. Protected areas and local layers stay as they are, and nothing is approved.
    func pasteGrade(to clipID: UUID? = nil, video: VideoStudio? = nil) {
        if let blocker = pasteGradeBlocker(clipID, video: video) { error = blocker; return }
        guard let copied = copiedGrade, let project, let id = clipID ?? clip?.id,
              let target = clips.first(where: { $0.id == id }) else { return }
        perform { state in
            let base = try state.recipe(gradeID: target.workingGradeID)
            var next = base
            next.globalOps = copied.ops
            next.globalLUT = copied.lut
            if isVideo(target) { next.globalKeyframes = [] }
            guard next != base else {
                status = "\(clipName(target)) already has this grade."
                return
            }
            try next.validated()
            if video?.clip?.id == id { video?.stop() }
            let live = try state.project(id: project.id)
            _ = try state.commitManualGrade(projectID: live.id, expectedRevision: live.revision, clipID: target.id,
                                            baseGradeID: target.workingGradeID, recipe: next, label: Self.pastedGradeLabel)
            try refreshProject()
            if video?.clip?.id == id { video?.synchronizeGrade() }
            status = "Pasted the grade of \(copied.name) onto \(isVideo(target) ? "the whole of " : "")\(clipName(target)) as a new version."
        }
    }
}
