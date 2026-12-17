import Foundation
import ThemeGradeContracts
import ThemeGradePersistence
import ThemeGradePlanning

/// A reference match fitted once at full strength and shown at the chosen strength (N11).
///
/// After its search the worker blends every fitted control as `base + strength × (fit − base)`
/// (`services/analysis/themegrade_worker/reference.py`, pinned by `StrengthBlendTests`), so the app
/// applies the same blend to the full-strength fit and can show any strength without another fit.
struct LiveMatch {
    /// The saved recipe the fit started from, without what an earlier match added.
    let base: RecipeV1
    /// The worker's fit at strength 1.
    let full: OpsV1
    let label: String
    let provenance: String
    let facets: Set<ReferenceFacet>
    /// The stored preview candidate and the strength it was stored at.
    let candidateID: UUID
    let storedStrength: Double
    /// What the match could and couldn't tell about the reference.
    var note: String?

    func recipe(at strength: Double) -> RecipeV1 {
        var recipe = base
        recipe.globalOps = Self.blend(base: base.globalOps, full: full, strength: strength)
        return recipe
    }

    static func blend(base: OpsV1, full: OpsV1, strength: Double) -> OpsV1 {
        // The ends are exact: in floating point `a + 1 × (b − a)` need not equal `b`.
        if strength <= 0 { return base }
        if strength >= 1 { return full }
        func mix(_ low: Double, _ high: Double) -> Double { low + strength * (high - low) }
        func mix(_ low: [Double], _ high: [Double]) -> [Double] { zip(low, high).map { mix($0, $1) } }
        var ops = base
        ops.exposureEV = mix(base.exposureEV, full.exposureEV)
        ops.warmth = mix(base.warmth, full.warmth)
        ops.tint = mix(base.tint, full.tint)
        ops.contrast = mix(base.contrast, full.contrast)
        ops.curve = mix(base.curve, full.curve)
        ops.shadowRGB = mix(base.shadowRGB, full.shadowRGB)
        ops.highlightRGB = mix(base.highlightRGB, full.highlightRGB)
        ops.saturation = mix(base.saturation, full.saturation)
        return ops
    }

    /// The whole recipe without what earlier matches added: their slider changes, and the table of a full look (N20).
    static func unmatchedRecipe(_ recipe: RecipeV1, gradeID: UUID, state: ProjectCoordinator) throws -> RecipeV1 {
        var start = recipe
        start.globalOps = try unmatched(recipe, gradeID: gradeID, state: state)
        if try LiveLook.madeTable(of: recipe, gradeID: gradeID, state: state) { start.globalLUT = nil }
        return start
    }

    /// The adjustments without what earlier matches added, so matching again replaces a look instead of adding to it.
    /// A control that was set by hand since keeps that change.
    static func unmatched(_ recipe: RecipeV1, gradeID: UUID, at time: RationalTime? = nil, state: ProjectCoordinator) throws -> OpsV1 {
        func ops(_ recipe: RecipeV1) -> OpsV1 { time.map { recipe.resolved(at: $0).globalOps } ?? recipe.globalOps }
        var chain: [GradeRecord] = [], next: UUID? = gradeID
        while let id = next, chain.count < 500 {
            let grade = try state.grade(id: id)
            chain.append(grade)
            next = grade.parentID
        }
        guard let first = chain.lastIndex(where: { ReferenceFitVersion(rawValue: $0.provenance) != nil }) else { return ops(recipe) }
        guard first + 1 < chain.count else { return ops(recipe) }
        var saved = try ops(state.recipe(gradeID: chain[first + 1].id)), clean = saved
        for grade in chain[...first].reversed() {
            let current = try ops(state.recipe(gradeID: grade.id))
            if ReferenceFitVersion(rawValue: grade.provenance) == nil { clean = carried(current, from: saved, to: clean) }
            saved = current
        }
        let result = carried(ops(recipe), from: saved, to: clean)
        var checked = recipe
        checked.globalOps = result
        checked.globalKeyframes = []
        return (try? checked.validated()) == nil ? ops(recipe) : result
    }

    /// Moves `current` by the difference between `saved` and `clean`, except controls that already went back to `clean`.
    private static func carried(_ current: OpsV1, from saved: OpsV1, to clean: OpsV1) -> OpsV1 {
        func move(_ now: Double, _ saved: Double, _ clean: Double) -> Double {
            if now == saved { return clean }
            return abs(now - saved) < abs(now - clean) ? now - (saved - clean) : now
        }
        func move(_ now: [Double], _ saved: [Double], _ clean: [Double]) -> [Double] { now.indices.map { move(now[$0], saved[$0], clean[$0]) } }
        var ops = current
        ops.exposureEV = move(current.exposureEV, saved.exposureEV, clean.exposureEV)
        ops.warmth = move(current.warmth, saved.warmth, clean.warmth)
        ops.tint = move(current.tint, saved.tint, clean.tint)
        ops.contrast = move(current.contrast, saved.contrast, clean.contrast)
        ops.curve = move(current.curve, saved.curve, clean.curve)
        ops.shadowRGB = move(current.shadowRGB, saved.shadowRGB, clean.shadowRGB)
        ops.highlightRGB = move(current.highlightRGB, saved.highlightRGB, clean.highlightRGB)
        ops.saturation = move(current.saturation, saved.saturation, clean.saturation)
        return ops
    }

    static func label(_ label: String, strength: Double) -> String {
        "\(label) \(strength.formatted(.percent.precision(.fractionLength(0))))"
    }
}

extension Studio {
    /// The stored grade of the live match, while its preview is still open.
    var liveMatchGradeID: UUID? {
        guard let liveMatch, let request = comparisonRequest else { return nil }
        return request.candidates.first { $0.row.id == liveMatch.candidateID }?.row.gradeID
    }

    /// A match preview is waiting for Keep Match or Discard.
    var isPreviewingLiveMatch: Bool {
        guard let id = liveMatchGradeID else { return false }
        return activeCandidate == id
    }

    /// Moves the strength. During a match preview it re-renders the preview at once; otherwise
    /// it only changes the value the next match starts from, which is saved when the change ends.
    func setMatchStrength(_ value: Double) {
        let value = min(1, max(0, value))
        guard value != shownStrength else { return }
        if liveLook != nil { liveLook?.strength = value } else { strength = value }
        if isPreviewingMatch { perform { _ in try renderViewer() } }
    }

    /// Called when a strength drag or preset ends. A match preview saves its strength only on Keep Match.
    func finishStrengthChange() {
        guard !isPreviewingMatch, primaryReference != nil, primaryReference?.strength != strength else { return }
        perform { _ in try saveReferenceOptions() }
    }

    /// Keeps the previewed match at the strength on screen as one new current version. It never approves.
    func keepMatch() {
        if liveLook != nil { return keepLook() }
        guard let live = liveMatch, let gradeID = liveMatchGradeID, let request = comparisonRequest,
              let project, clip?.id == request.binding.clipID, draft == nil, !bypass else { return }
        let chosen = live.recipe(at: strength)
        let keptStrength = strength
        perform { state in
            guard chosen != recipe else {
                keepCurrentTreatment()
                status = keptStrength == 0 ? "At 0% the match changes nothing, so the current grade stays."
                    : "The photo already has this match at \(keptStrength.formatted(.percent.precision(.fractionLength(0))))."
                return
            }
            let target: UUID
            if try state.recipe(gradeID: gradeID) == chosen {
                target = gradeID
            } else {
                // A different strength from the stored preview: store it with the same fit provenance and facets.
                let proposed = ProposedGrade(recipe: chosen, label: LiveMatch.label(live.label, strength: keptStrength))
                let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                    clipID: request.binding.clipID, baseGradeID: request.binding.workingGradeID, candidates: [proposed],
                    provenance: live.provenance, referenceFacetsByCandidate: [proposed.id: live.facets])
                guard let stored = receipt.candidateGrades[proposed.id] else { throw WorkerError.protocolFailure }
                target = stored
            }
            _ = try state.applyCandidate(projectID: project.id, expectedRevision: project.revision, clipID: request.binding.clipID,
                                         baseGradeID: request.binding.workingGradeID, gradeID: target)
            liveMatch = nil
            try refreshProject()
            if primaryReference != nil, primaryReference?.strength != keptStrength { try saveReferenceOptions() }
            status = "Kept the match at \(keptStrength.formatted(.percent.precision(.fractionLength(0))))."
        }
    }

    /// Closes the match preview without saving anything, and puts the strength back to the saved value.
    func discardMatch() {
        if liveLook != nil { return discardLook() }
        liveMatch = nil
        keepCurrentTreatment()
        if let saved = primaryReference?.strength { strength = saved }
        status = "Discarded the match. Your grade is unchanged."
    }
}
