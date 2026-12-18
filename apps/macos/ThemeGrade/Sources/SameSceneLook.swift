import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// The whole look of a reference that is the open photo with a finished grade, as a colour table (N20).
struct SameSceneLook: Sendable {
    let cube: CubeLUT
    /// How far the photo is from the reference at places the table didn't learn from, without the table and with it.
    let before: Double
    let after: Double
    /// The reference also changes by place, with fog, darker edges or other light, so only its overall look was copied.
    let gentle: Bool

    static let version = "same_scene_look_v1"
    /// The same place in other light also lines up, but the same colour then needs different changes in different places.
    /// A detailed look is only used when most of the scene follows it. No look may turn the photo's own light and dark
    /// around, which shows as dark cracks in clouds and patches in skies. Both limits come from looks, retouching, moved
    /// things and light changes put on development photos.
    static let mostUneven = 3.0, mostReversed = 0.012

    /// Nil when the pictures don't show the same scene, or no colour table gets closer without damaging the photo.
    /// `recipe` is what the photo has apart from any table, so the look goes on top of its other adjustments.
    static func find(sample: StillImage, recipe: RecipeV1, plan: StillGradeFramePlan?, reference: StillImage) throws -> SameSceneLook? {
        let target = reference.preview()
        let untouched = recipe.globalOps == .identity && recipe.globalKeyframes.isEmpty && recipe.inputProfileID == .sRGB
            && !recipe.localLayers.contains { $0.placement == .beforeGrade }
        let source = untouched ? sample.rgba : try LookCalibration.lutInput(
            sample, recipe: recipe, time: plan?.time, sampleIndex: 0, plan: plan?.grade, renderer: ColorRenderer(backend: .cpu))
        guard let found = try ReferenceAlignment.estimate(
            source: source, width: sample.width, height: sample.height, reference: target.rgba,
            referenceWidth: target.width, referenceHeight: target.height) else { return nil }
        // Protected places stay as they are, so what the reference has there says nothing about the look.
        let inside = try LookCalibration.protectedPixels(plan, sample: sample).reduce(into: Set<Int>()) { $0.formUnion($1.pixels) }
        func open(_ places: [CalibrationSample]) -> [CalibrationSample] {
            inside.isEmpty ? places : places.filter { !inside.contains(LookCalibration.pixel($0, of: found, in: sample)) }
        }
        let samples = open(found.samples), validation = open(found.validation)
        for gentle in [false, true] {
            guard let result = try CalibratedLUT.fitInOrder(samples: samples, validation: validation, gentle: gentle),
                  gentle || result.uneven <= mostUneven else { continue }
            let cube = try CubeLUT.parse(result.data, inputProfile: .sRGB, outputProfile: .sRGB)
            if try reversed(source, width: sample.width, height: sample.height, by: cube) <= mostReversed {
                return SameSceneLook(cube: cube, before: result.before, after: result.after, gentle: gentle)
            }
        }
        return nil
    }

    /// How much of the picture has visible detail that no longer follows the photo: where it got lighter, the look gets darker.
    static func reversed(_ source: [Float], width: Int, height: Int, by cube: CubeLUT) throws -> Double {
        // Averaged down, so that grain and JPEG noise don't count as detail.
        let block = max(1, Int((Double(max(width, height)) / 320).rounded()))
        let columns = width / block, rows = height / block
        var small = [Float](repeating: 1, count: columns * rows * 4)
        for y in 0..<rows {
            for x in 0..<columns {
                var sum = SIMD3<Float>.zero
                for row in (y * block)..<((y + 1) * block) {
                    for column in (x * block)..<((x + 1) * block) {
                        let i = (row * width + column) * 4
                        sum += SIMD3(source[i], source[i + 1], source[i + 2])
                    }
                }
                let i = (y * columns + x) * 4
                for c in 0..<3 { small[i + c] = sum[c] / Float(block * block) }
            }
        }
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        recipe.globalLUT = try cube.reference()
        let shown = try ColorRenderer(backend: .cpu).render(small, width: columns, height: rows, recipe: recipe,
                                                            lut: cube, viewProfile: .sRGB).rgba
        func luma(_ rgba: [Float]) -> [Double] {
            stride(from: 0, to: rgba.count, by: 4).map { 0.2126 * Double(rgba[$0]) + 0.7152 * Double(rgba[$0 + 1]) + 0.0722 * Double(rgba[$0 + 2]) }
        }
        let a = luma(small), b = luma(shown), tile = 8
        var total = 0, turned = 0
        for top in stride(from: 1, through: rows - 1 - tile, by: tile) {
            for left in stride(from: 1, through: columns - 1 - tile, by: tile) {
                var both = 0.0, photo = 0.0, look = 0.0
                for y in top..<(top + tile) {
                    for x in left..<(left + tile) {
                        let i = y * columns + x
                        for step in [1, columns] {
                            let p = a[i + step] - a[i - step], q = b[i + step] - b[i - step]
                            both += p * q
                            photo += p * p
                            look += q * q
                        }
                    }
                }
                total += 1
                // About four code values at eight bits, which is where a soft edge starts to show.
                if look >= Double(tile * tile) * (4.0 / 255) * (4.0 / 255), both < 0.5 * (photo * look).squareRoot() { turned += 1 }
            }
        }
        return total == 0 ? 0 : Double(turned) / Double(total)
    }

    /// What the job's record keeps about the choice.
    var record: JSONValue {
        .object(["fit_version": .string(Self.version), "fit_status": .string("matched"), "lut_sha256": .string(cube.digest),
                 "gentle": .bool(gentle), "before": .number(before), "after": .number(after)])
    }
}

/// Carries a found look out of the background job that looked for it.
final class SameSceneAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var found: SameSceneLook?
    var look: SameSceneLook? {
        get { lock.withLock { found } }
        set { lock.withLock { found = newValue } }
    }
}

/// A whole look or a copied mood on the open photo before anything is saved (N20, N29).
struct LiveLook {
    enum Kind: Equatable {
        case wholeLook(gentle: Bool)
        case mood(replacesTable: Bool)
    }

    /// The saved recipe the preview started from.
    let base: RecipeV1
    /// The same without what earlier matches added.
    let start: RecipeV1
    var cube: CubeLUT
    var lut: LUTReference
    let kind: Kind
    /// Full strength to begin with, because the reference is the answer here. The saved strength is the ordinary match's.
    var strength = 1.0
    /// A copied mood, measured once so its light and colour can differ (N31).
    var mood: MoodLUT.Mood?
    /// The colour strength of a copied mood once it is moved apart from Light. Then the table is made for both.
    var colour: Double?
    /// The light and colour the table on screen was made for, once they differ.
    var madeFor: SIMD2<Double>?
    /// The table on screen is the one for the strengths on screen.
    var isCurrent: Bool { colour.map { madeFor == SIMD2(strength, $0) } ?? true }

    var recipe: RecipeV1 { recipe(at: strength) }

    static let label = "Full look match", moodLabel = "Mood match"
    var gentle: Bool { kind == .wholeLook(gentle: true) }
    var isMood: Bool { if case .mood = kind { true } else { false } }
    /// The name of the version that Keep Match saves at the strengths on screen.
    var title: String { LiveMatch.label(isMood ? Self.moodLabel : Self.label, strength: strength, colour: colour) }
    var note: String {
        switch kind {
        case .wholeLook(gentle: true):
            "Both pictures show the same scene. The reference also changes by place, such as fog or darker edges, so only its overall look was copied."
        case .wholeLook: "Both pictures show the same scene, so the whole look was copied."
        case .mood(let replaces):
            "The reference’s light and colours, with skin colours changed least." + (replaces ? " This replaces the LUT or style the photo had." : "")
        }
    }

    func recipe(at strength: Double) -> RecipeV1 {
        guard strength > 0 || (colour ?? 0) > 0 else { return start }
        var next = start
        next.globalLUT = lut
        // With its own colour strength the table already holds both strengths.
        next.globalLUT?.strength = colour == nil ? min(1, strength) : 1
        return next
    }

    /// Whether the recipe's table came from a full look match or a copied mood, so that matching again replaces it.
    static func madeTable(of recipe: RecipeV1, gradeID: UUID, state: ProjectCoordinator) throws -> Bool {
        guard var table = recipe.globalLUT?.sha256 else { return false }
        var next: UUID? = gradeID, label = "", steps = 0
        while let id = next, steps < 500 {
            let grade = try state.grade(id: id), current = try state.recipe(gradeID: id).globalLUT?.sha256
            if current != table {
                // Taking local contrast out writes the same colours as a new table.
                guard label == Studio.removedLocalContrast, let current else { break }
                table = current
            }
            (label, next, steps) = (grade.label, grade.parentID, steps + 1)
        }
        return label.hasPrefix(Self.label) || label.hasPrefix(Self.moodLabel)
    }
}

extension Studio {
    nonisolated static let removedLocalContrast = "Remove local contrast"

    /// A match waits for Keep Match or Discard, whichever way it was made.
    var isPreviewingMatch: Bool { isPreviewingLiveMatch || liveLook != nil }

    /// The strength of the match on screen, or the one the next match starts from.
    var shownStrength: Double { liveLook?.strength ?? strength }

    /// What the preview says about the match on screen.
    var matchNote: String? { liveLook?.note ?? (isPreviewingLiveMatch ? liveMatch?.note : nil) }

    /// A whole look replaces the table and changes every aspect, so it is only tried when nothing the person chose is lost.
    func mayCopyWholeLook(from start: RecipeV1) -> Bool {
        start.globalLUT == nil && start.globalKeyframes.isEmpty && start.inputProfileID == .sRGB
            && facets.isSuperset(of: ReferenceInput.allFacets.compactMap(ReferenceFacet.init(rawValue:)))
    }

    /// Shows the copied look. Nothing is saved until Keep Match.
    func preview(_ look: SameSceneLook, base: RecipeV1, start: RecipeV1) throws {
        try preview(LiveLook(base: base, start: start, cube: look.cube, lut: look.cube.reference(), kind: .wholeLook(gentle: look.gentle)))
    }

    func preview(_ look: LiveLook) throws {
        moodTask?.cancel()
        colourStrength = nil
        resetComparison()
        activeCandidate = nil
        liveLook = look
        bypass = false
        if viewerMode == .original || viewerMode == .reference || viewerMode == .approvedExample { viewerMode = .result }
        try renderViewer()
        status = liveLook?.note ?? ""
    }

    /// Saves the previewed look as one new current version at the strength on screen. It never approves.
    func keepLook() {
        guard let live = liveLook, let project, let clip, live.base == recipe, draft == nil, !bypass, !isBusy,
              live.isCurrent else { return }
        let chosen = live.recipe, percent = LiveMatch.amounts(strength: live.strength, colour: live.colour)
        let label = live.title
        guard chosen != live.base else {
            discardLook()
            status = "At \(percent) the match changes nothing, so the current grade stays."
            return
        }
        perform { state in
            try chosen.validated()
            if chosen.globalLUT != nil { try storeLUT(live.cube, in: state) }
            _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                            baseGradeID: clip.workingGradeID, recipe: chosen, label: label)
            closeLookPreviews()
            try refreshProject()
            status = "Kept the match at \(percent)."
        }
    }

    /// Closes the look preview without saving anything.
    func discardLook() {
        guard liveLook != nil else { return }
        closeLookPreviews()
        perform { _ in try renderViewer() }
        status = "Discarded the match. Your grade is unchanged."
    }

    /// Forgets an unsaved style or whole look. The viewer is drawn again by whatever comes next.
    func closeLookPreviews() {
        moodTask?.cancel()
        liveStyle = nil
        liveLook = nil
    }

    /// Makes the copied mood's table again for the light and colour on screen, then shows it. The newest change wins.
    func remakeMood() {
        guard let look = liveLook, let mood = look.mood, let colour = look.colour else { return }
        let light = look.strength
        moodTask?.cancel()
        moodTask = Task { [weak self] in
            do {
                let cube = try await Task.detached(priority: .userInitiated) {
                    try CubeLUT.parse(mood.table(light: light, colour: colour), inputProfile: .sRGB, outputProfile: .sRGB)
                }.value
                guard let self, !Task.isCancelled, self.liveLook?.strength == light, self.liveLook?.colour == colour else { return }
                self.liveLook?.cube = cube
                self.liveLook?.lut = try cube.reference()
                self.liveLook?.madeFor = SIMD2(light, colour)
                try self.renderViewer()
            } catch {
                if !Task.isCancelled { self?.error = error.localizedDescription }
            }
        }
    }
}
