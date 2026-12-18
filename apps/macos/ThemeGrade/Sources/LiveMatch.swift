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
    /// The worker's fit at strength 1: the reading on screen.
    var full: OpsV1
    let label: String
    let provenance: String
    let facets: Set<ReferenceFacet>
    /// The stored preview candidate and the strength it was stored at.
    let candidateID: UUID
    let storedStrength: Double
    /// What the match could and couldn't tell about the reference.
    var note: String?
    /// The worker's first reading, and other readings to try when one photo of another scene can't decide (N31).
    var first: OpsV1?
    var readings: [Reading] = []
    var reading: Reading.Kind?
    var choiceReason: String?

    /// Another way to read the reference's look, offered when one photo can't settle it.
    struct Reading: Equatable, Identifiable {
        enum Kind: String, CaseIterable {
            case careful, stronger
            case warmthIsLight = "warmth_is_light", warmthIsEdit = "warmth_is_edit"

            var title: String {
                switch self {
                case .careful: "Gentler"
                case .stronger: "Stronger"
                case .warmthIsLight: "Warmth Was the Light"
                case .warmthIsEdit: "Warmth Was the Edit"
                }
            }

            var help: String {
                switch self {
                case .careful: "Half as far as the first answer"
                case .stronger: "The reference’s look read without holding a weak look back"
                case .warmthIsLight: "Keep this photo’s warmth: the reference’s came from its light"
                case .warmthIsEdit: "Bring the reference’s warmth over: it was part of its edit"
                }
            }
        }

        let kind: Kind
        let ops: OpsV1
        var id: Kind { kind }

        /// The readings in a worker result, in the order given. Unknown kinds are left out.
        static func all(in result: JSONValue) throws -> [Reading] {
            guard case let .array(items)? = result["fit_alternatives"] else { return [] }
            return try items.compactMap { item in
                guard let kind = item["kind"]?.stringValue.flatMap(Kind.init(rawValue:)), let ops = item["candidate_ops"] else { return nil }
                return Reading(kind: kind, ops: try CanonicalJSON.decode(OpsV1.self, from: CanonicalJSON.encode(ops)))
            }
        }

        static func reason(in result: JSONValue) -> String? {
            switch result["fit_choice_reason"]?.stringValue {
            case "warmth": "One photo of another scene can’t show whether its warmth came from the light or the edit. Try both."
            case "strength": "One photo of another scene can’t show how strong its look is. Try a gentler or stronger one."
            default: nil
            }
        }
    }

    /// Shows another reading, or the first one again with nil.
    mutating func choose(_ kind: Reading.Kind?) {
        guard let first else { return }
        full = kind.flatMap { kind in readings.first { $0.kind == kind }?.ops } ?? first
        reading = kind == nil || full == first ? nil : kind
    }

    /// The light controls follow `strength`, and the colour controls follow `colour` when it is set (N31).
    func recipe(at strength: Double, colour: Double? = nil) -> RecipeV1 {
        var recipe = base
        recipe.globalOps = Self.blend(base: base.globalOps, full: full, light: strength, colour: colour ?? strength)
        return recipe
    }

    static func blend(base: OpsV1, full: OpsV1, strength: Double) -> OpsV1 {
        blend(base: base, full: full, light: strength, colour: strength)
    }

    /// Light is brightness, contrast and the curve. Colour is warmth, tint, colour strength and the colour of shadows and highlights.
    static func blend(base: OpsV1, full: OpsV1, light: Double, colour: Double) -> OpsV1 {
        // The ends are exact: in floating point `a + 1 × (b − a)` need not equal `b`.
        func mix(_ low: Double, _ high: Double, _ amount: Double) -> Double {
            amount <= 0 ? low : amount >= 1 ? high : low + amount * (high - low)
        }
        func mix(_ low: [Double], _ high: [Double], _ amount: Double) -> [Double] { zip(low, high).map { mix($0, $1, amount) } }
        var ops = base
        ops.exposureEV = mix(base.exposureEV, full.exposureEV, light)
        ops.warmth = mix(base.warmth, full.warmth, colour)
        ops.tint = mix(base.tint, full.tint, colour)
        ops.contrast = mix(base.contrast, full.contrast, light)
        ops.curve = mix(base.curve, full.curve, light)
        ops.shadowRGB = mix(base.shadowRGB, full.shadowRGB, colour)
        ops.highlightRGB = mix(base.highlightRGB, full.highlightRGB, colour)
        ops.saturation = mix(base.saturation, full.saturation, colour)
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

    static func label(_ label: String, strength: Double, colour: Double? = nil) -> String {
        guard let colour, colour != strength else { return "\(label) \(amounts(strength: strength))" }
        return "\(label), \(amounts(strength: strength, colour: colour))"
    }

    /// "70%", or "light 70%, colour 40%" when the two differ.
    static func amounts(strength: Double, colour: Double? = nil) -> String {
        func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
        guard let colour, colour != strength else { return percent(strength) }
        return "light \(percent(strength)), colour \(percent(colour))"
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
        if liveLook?.colour != nil { return remakeMood() }
        if isPreviewingMatch { perform { _ in try renderViewer() } }
    }

    /// The colour strength on screen. It follows Light until it is moved (N31).
    var shownColour: Double { liveLook.map { $0.colour ?? $0.strength } ?? colourStrength ?? strength }

    /// Whether the match on screen has a colour strength of its own: a slider match or a copied mood.
    var hasColourStrength: Bool { liveLook?.isMood ?? isPreviewingLiveMatch }

    /// Moves the colour strength of the match on screen. Nothing is saved until Keep Match.
    func setColourStrength(_ value: Double) {
        let value = min(1, max(0, value))
        guard hasColourStrength, value != shownColour else { return }
        if liveLook != nil {
            liveLook?.colour = value
            return remakeMood()
        }
        colourStrength = value
        perform { _ in try renderViewer() }
    }

    /// Shows another reading of the reference, or the first again with nil. Nothing is saved until Keep Match.
    func chooseReading(_ kind: LiveMatch.Reading.Kind?) {
        guard isPreviewingLiveMatch, liveMatch?.reading != kind else { return }
        liveMatch?.choose(kind)
        perform { _ in try renderViewer() }
    }

    /// Whether the A/B comparison still shows what was stored: the first reading at the strength it was made at.
    var showsStoredMatch: Bool {
        guard let liveMatch else { return false }
        return strength == liveMatch.storedStrength && colourStrength == nil && liveMatch.reading == nil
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
        let chosen = live.recipe(at: strength, colour: colourStrength)
        let keptStrength = strength, keptColour = colourStrength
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
                let proposed = ProposedGrade(recipe: chosen, label: LiveMatch.label(live.label, strength: keptStrength, colour: keptColour))
                let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                    clipID: request.binding.clipID, baseGradeID: request.binding.workingGradeID, candidates: [proposed],
                    provenance: live.provenance, referenceFacetsByCandidate: [proposed.id: live.facets])
                guard let stored = receipt.candidateGrades[proposed.id] else { throw WorkerError.protocolFailure }
                target = stored
            }
            _ = try state.applyCandidate(projectID: project.id, expectedRevision: project.revision, clipID: request.binding.clipID,
                                         baseGradeID: request.binding.workingGradeID, gradeID: target)
            liveMatch = nil
            colourStrength = nil
            try refreshProject()
            if primaryReference != nil, primaryReference?.strength != keptStrength { try saveReferenceOptions() }
            status = "Kept the match at \(LiveMatch.amounts(strength: keptStrength, colour: keptColour))."
        }
    }

    /// Closes the match preview without saving anything, and puts the strength back to the saved value.
    func discardMatch() {
        if liveLook != nil { return discardLook() }
        liveMatch = nil
        colourStrength = nil
        keepCurrentTreatment()
        if let saved = primaryReference?.strength { strength = saved }
        status = "Discarded the match. Your grade is unchanged."
    }
}
