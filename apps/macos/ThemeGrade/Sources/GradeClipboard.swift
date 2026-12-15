import Foundation
import ThemeGradeContracts
import ThemeGradePersistence

/// The global look of one photo: its adjustments and LUT. Protected areas and local layers belong to
/// their own photo and are never copied (N12).
struct CopiedGrade: Equatable {
    let sourceClipID: UUID
    let name: String
    let ops: OpsV1
    let lut: LUTReference?
}

extension Studio {
    nonisolated static let pastedGradeLabel = "Pasted grade"

    /// Why the grade of a photo can't be copied now, or nil.
    func copyGradeBlocker(_ clipID: UUID? = nil) -> String? {
        guard let id = clipID ?? clip?.id, let target = clips.first(where: { $0.id == id }) else { return "Open a photo first." }
        if mediaLibrary[target.sourceAssetID]?.mediaKind != .still { return "Copy Grade works with photos." }
        if id == clip?.id, draft != nil { return "Let go of the slider or press Esc to finish your unsaved change first." }
        return nil
    }

    /// Why a copied grade can't be pasted onto a photo now, or nil.
    func pasteGradeBlocker(_ clipID: UUID? = nil) -> String? {
        guard copiedGrade != nil else { return "Copy a photo's grade first (⇧⌘C)." }
        guard let id = clipID ?? clip?.id, let target = clips.first(where: { $0.id == id }) else { return "Open a photo first." }
        if mediaLibrary[target.sourceAssetID]?.mediaKind != .still { return "Paste Grade works with photos." }
        if isBusy || nativeExport != nil || importing != nil { return "Wait for the current task to finish." }
        if id == clip?.id {
            if draft != nil { return "Let go of the slider or press Esc to finish your unsaved change first." }
            if activeCandidate != nil || pendingStillRegionFit != nil {
                return "Keep or discard the version you're previewing first."
            }
        }
        return nil
    }

    /// Copies the current adjustments and LUT of a photo, the open one by default. Nothing is saved.
    func copyGrade(from clipID: UUID? = nil) {
        if let blocker = copyGradeBlocker(clipID) { error = blocker; return }
        guard let id = clipID ?? clip?.id, let source = clips.first(where: { $0.id == id }) else { return }
        perform { state in
            let recipe = try state.recipe(gradeID: source.workingGradeID)
            let name = clipName(source)
            copiedGrade = CopiedGrade(sourceClipID: id, name: name, ops: recipe.globalOps, lut: recipe.globalLUT)
            status = "Copied the grade of \(name). Open another photo and choose Paste Grade (⇧⌘V)."
        }
    }

    /// Saves the copied adjustments and LUT as a new current version of a photo, the open one by default.
    /// The photo's protected areas and local layers stay as they are, and nothing is approved.
    func pasteGrade(to clipID: UUID? = nil) {
        if let blocker = pasteGradeBlocker(clipID) { error = blocker; return }
        guard let copied = copiedGrade, let project, let id = clipID ?? clip?.id,
              let target = clips.first(where: { $0.id == id }) else { return }
        perform { state in
            let base = try state.recipe(gradeID: target.workingGradeID)
            var next = base
            next.globalOps = copied.ops
            next.globalLUT = copied.lut
            guard next != base else {
                status = "\(clipName(target)) already has this grade."
                return
            }
            try next.validated()
            let live = try state.project(id: project.id)
            _ = try state.commitManualGrade(projectID: live.id, expectedRevision: live.revision, clipID: target.id,
                                            baseGradeID: target.workingGradeID, recipe: next, label: Self.pastedGradeLabel)
            try refreshProject()
            status = "Pasted the grade of \(copied.name) onto \(clipName(target)) as a new version."
        }
    }
}
