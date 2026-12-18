import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Copy the Mood: the reference's light and colours on a photo of something else, as a colour table (N29).
enum MoodMatch {
    /// `recipe` is what the photo has apart from any table. The table reads the photo after its other adjustments.
    static func find(sample: StillImage, recipe: RecipeV1, plan: StillGradeFramePlan?, reference: StillImage) throws -> CubeLUT {
        try measure(sample: sample, recipe: recipe, plan: plan, reference: reference).cube
    }

    /// The mood measured once, and its table at full strength.
    static func measure(sample: StillImage, recipe: RecipeV1, plan: StillGradeFramePlan?,
                        reference: StillImage) throws -> (mood: MoodLUT.Mood, cube: CubeLUT) {
        let small = sample.preview(maxEdge: 480), target = reference.preview(maxEdge: 480)
        let source = try LookCalibration.lutInput(small, recipe: recipe, time: plan?.time, sampleIndex: 0, plan: plan?.grade,
                                                  renderer: ColorRenderer(backend: .cpu))
        guard let mood = try MoodLUT.mood(source: source, width: small.width, height: small.height,
                                          reference: target.rgba, referenceWidth: target.width, referenceHeight: target.height) else {
            throw ContractError.invalid("There is too little picture to copy a mood from. Choose another reference.")
        }
        return (mood, try CubeLUT.parse(mood.table(), inputProfile: .sRGB, outputProfile: .sRGB))
    }
}

extension Studio {
    /// Why Copy the Mood is off, or nil when it is available.
    var moodUnavailableReason: String? {
        if let reason = matchUnavailableReason { return reason }
        return recipe?.globalKeyframes.isEmpty == false || recipe?.inputProfileID != .sRGB ? "This works on photos only." : nil
    }

    /// Previews the reference's mood on the open photo. Nothing is saved until Keep Match.
    @discardableResult
    func copyMood() -> Task<Void, Never>? {
        if let reason = moodUnavailableReason { error = reason; return nil }
        guard let base = recipe, let clip, let sample = preview, let reference, let coordinator else { return nil }
        styleTask?.cancel()
        do {
            var start = try LiveMatch.unmatchedRecipe(base, gradeID: clip.workingGradeID, state: coordinator)
            let replaces = start.globalLUT != nil
            start.globalLUT = nil
            let plan = try stillPreviewPlan(for: base, gradeID: clip.workingGradeID)
            let chosen = primaryReference?.id
            status = "Copying the mood…"
            let work = Task { [weak self, start] in
                do {
                    let (mood, cube) = try await Task.detached(priority: .userInitiated) {
                        try MoodMatch.measure(sample: sample, recipe: start, plan: plan, reference: reference)
                    }.value
                    // The photo, its grade or the reference may have changed while this was measured.
                    guard let self, !Task.isCancelled, self.clip?.id == clip.id, self.recipe == base,
                          self.primaryReference?.id == chosen, self.moodUnavailableReason == nil else { return }
                    try self.preview(LiveLook(base: base, start: start, cube: cube, lut: cube.reference(),
                                              kind: .mood(replacesTable: replaces), mood: mood))
                } catch {
                    if !Task.isCancelled { self?.error = error.localizedDescription }
                }
            }
            styleTask = work
            return work
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}
