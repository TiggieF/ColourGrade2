import AppKit
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

struct StillComparisonRequest {
    struct Binding: Codable, Equatable {
        let projectID: UUID
        let revision: String
        let clipID: UUID
        let mappingID: UUID
        let workingGradeID: UUID
        let sourceAssetID: UUID
        let sourceDigest: String
        let themeID: UUID
        let themeVersionID: UUID

        init(project: ProjectRecord, clip: ClipRecord, sourceDigest: String) {
            projectID = project.id
            revision = String(project.revision)
            clipID = clip.id
            mappingID = clip.mappingID
            workingGradeID = clip.workingGradeID
            sourceAssetID = clip.sourceAssetID
            self.sourceDigest = sourceDigest
            themeID = project.themeID
            themeVersionID = project.themeVersionID
        }
    }

    struct Candidate {
        let row: Studio.CandidateViewModel
        let input: ComparisonCandidate
        let image: CGImage
    }

    let binding: Binding
    let provenance: String
    let sourceRange: RationalRange
    let scopeDigest: String
    let original: CGImage
    let candidates: [Candidate]
    let exampleImage: CGImage?
    let previewOnly: Bool
}

extension Studio {
    var candidates: [CandidateViewModel] {
        guard let comparisonRequest else { return [] }
        if comparisonRequest.previewOnly { return comparisonRequest.candidates.map(\.row) }
        guard let comparisonSelection else { return [] }
        let visibleIDs = Set(comparisonSelection.visibleGradeIDs)
        return comparisonRequest.candidates.map(\.row).filter { visibleIDs.contains($0.gradeID) }
    }

    var comparisonPair: ComparisonPair? { comparisonPending ? comparisonSelection?.pair : nil }

    func comparisonLabel(gradeID: UUID) -> String? {
        guard let pair = comparisonPair else { return nil }
        if pair.leftGradeID == gradeID { return "A" }
        if pair.rightGradeID == gradeID { return "B" }
        return nil
    }

    var canCompareAgain: Bool {
        guard !comparisonPending, comparisonSelection?.pair != nil, let request = comparisonRequest else { return false }
        var turn = comparisonTurn
        return (try? turn.request(in: request.scopeDigest, candidates: request.candidates.map(\.input)))?.pair != nil
    }

    func resetComparison() {
        comparisonRequest = nil
        comparisonSelection = nil
        comparisonTurn = ComparisonTurn()
        clearComparisonResponse()
    }

    var canCompareTreatments: Bool {
        guard let preview, let asset, asset.mediaKind == .still else { return false }
        return preview.sourceDigest == asset.sha256 && recipe != nil && draft == nil && !isBusy
    }

    func compareTreatments() {
        guard canCompareTreatments, let recipe, let project, let clip, let asset else { return }
        let binding = StillComparisonRequest.Binding(project: project, clip: clip, sourceDigest: asset.sha256)
        let provenance = "native_still_contrast_v1"
        if comparisonRequest?.binding == binding && comparisonRequest?.provenance == provenance {
            if comparisonSelection == nil { requestNextComparison() }
            return
        }
        var gentle = recipe, firm = recipe
        gentle.globalOps.contrast = max(0.5, recipe.globalOps.contrast - 0.25)
        firm.globalOps.contrast = min(1.5, recipe.globalOps.contrast + 0.25)
        let options = [ProposedGrade(recipe: recipe, label: "Current treatment"),
                       ProposedGrade(recipe: gentle, label: "Gentler contrast"),
                       ProposedGrade(recipe: firm, label: "Firmer contrast")]
        perform { state in
            try prepareStillComparison(options, provenance: provenance, state: state)
        }
    }

    func prepareStillComparison(_ options: [ProposedGrade], provenance: String, state: ProjectCoordinator,
                                referenceFacetsByCandidate: [UUID: Set<ReferenceFacet>] = [:],
                                exampleImage: CGImage? = nil, previewOnly: Bool = false) throws {
        guard let project, let clip, let asset, let base = recipe, let preview, let renderer,
              let first = options.first, draft == nil, asset.mediaKind == .still,
              preview.sourceDigest == asset.sha256, base.inputProfileID == .sRGB else {
            throw ContractError.invalid("Comparison needs the current oriented still and its saved grade.")
        }
        guard base.globalKeyframes.isEmpty else {
            throw ContractError.unsupported("Still comparison needs a static grade.")
        }
        let binding = StillComparisonRequest.Binding(project: project, clip: clip, sourceDigest: asset.sha256)
        let range = try state.clipSourceRange(clipID: clip.id)
        let sample = preview.preview(maxEdge: 256)
        let original = try StillMedia.displayImage(sample.rgba, width: sample.width, height: sample.height)
        let source = try PreferenceFeatures.sourceContext(encodedRGBA: sample.rgba, profile: base.inputProfileID)
        let rules = try Self.stillThemeRules(project: project, asset: asset, meanLuminance: source.meanLuminance, state: state)
        let anchor = first.recipe
        var sharedRecipe = anchor
        sharedRecipe.globalOps = base.globalOps
        guard sharedRecipe == base else {
            throw ContractError.invalid("Comparison candidates must share the source interpretation and protected recipe state.")
        }
        var accepted: [(option: ProposedGrade, digest: String, features: [Double], image: CGImage)] = []
        var uniqueDigests = Set<String>()
        let lookup = try lut(for: anchor)
        let localPlan = try stillPreviewPlan(for: base, gradeID: clip.workingGradeID)
        for option in options {
            var fixedRecipe = option.recipe
            fixedRecipe.globalOps = anchor.globalOps
            let ops = option.recipe.globalOps
            let matchesTechnicalControls = ops.exposureEV == anchor.globalOps.exposureEV &&
                ops.warmth == anchor.globalOps.warmth && ops.tint == anchor.globalOps.tint
            guard fixedRecipe == anchor, previewOnly || matchesTechnicalControls,
                  try rules.allSatisfy({ try Self.honors($0, operations: ops) }) else { continue }
            let digest = ContentDigest.sha256(try CanonicalJSON.encode(option.recipe))
            guard uniqueDigests.insert(digest).inserted else { continue }
            do {
                let outcome = try StillGradeFramePlan.render(sample, recipe: option.recipe, lut: lookup, renderer: renderer,
                                                             plan: localPlan, preClampWorkingLinear: true)
                let features = try PreferenceFeatures.extract(renderedRGBA: outcome.rgba, source: source,
                                                              outputProfile: option.recipe.outputProfileID)
                let display = try StillGradeFramePlan.render(sample, recipe: option.recipe, lut: lookup, renderer: renderer,
                                                             plan: localPlan)
                let image = try StillMedia.displayImage(display.rgba, width: sample.width, height: sample.height)
                accepted.append((option, digest, features, image))
            } catch {
                // Failed renders and feature checks never become applicable sibling grades.
                continue
            }
        }
        let scope: JSONValue = .object([
            "binding": try CanonicalJSON.value(binding), "source_range": try CanonicalJSON.value(range),
            "sample_time": try CanonicalJSON.value(range.start), "source_proxy_sha256": .string(ContentDigest.sha256(sample.floatData)),
            "width": .number(Double(sample.width)), "height": .number(Double(sample.height)),
            "orientation": .number(Double(sample.orientation)), "input_profile": .string(base.inputProfileID.rawValue),
            "output_profile": .string(anchor.outputProfileID.rawValue), "display_profile": .string(ColorProfile.sRGB.rawValue),
            "renderer_semantics": .string(RecipeV1.engineVersion), "render_backend": .string(renderer.backend.rawValue),
            "anchor_recipe": try CanonicalJSON.value(anchor), "feature_schema": .string(PreferenceFeatures.schemaVersion)
        ])
        let scopeDigest = ContentDigest.sha256(try CanonicalJSON.encode(scope))
        var selected: [StillComparisonRequest.Candidate] = []
        if !accepted.isEmpty {
            let acceptedIDs = Set(accepted.map(\.option.id))
            let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                clipID: clip.id, baseGradeID: clip.workingGradeID, candidates: accepted.map(\.option), provenance: provenance,
                referenceFacetsByCandidate: referenceFacetsByCandidate.filter { acceptedIDs.contains($0.key) })
            var technicalFingerprint: String?
            for item in accepted {
                guard let gradeID = receipt.candidateGrades[item.option.id] else { throw WorkerError.protocolFailure }
                let grade = try state.grade(id: gradeID)
                guard grade.clipID == clip.id, grade.sourceAssetID == asset.id, grade.mappingID == clip.mappingID,
                      grade.themeID == project.themeID, grade.themeVersionID == project.themeVersionID,
                      previewOnly || (technicalFingerprint.map({ $0 == grade.technicalFingerprint }) ?? true),
                      grade.parentID == clip.workingGradeID, grade.recipeDigest == item.digest else {
                    throw ContractError.invalid("Saved comparison candidates differ from the frozen request.")
                }
                technicalFingerprint = grade.technicalFingerprint
                let row = CandidateViewModel(id: item.option.id, gradeID: grade.id, label: grade.label)
                let input = ComparisonCandidate(gradeID: grade.id, recipeDigest: grade.recipeDigest, scopeDigest: scopeDigest,
                                                eligibility: .eligible(features: item.features))
                selected.append(StillComparisonRequest.Candidate(row: row, input: input, image: item.image))
            }
        }
        if comparisonRequest?.binding != binding { resetComparison() }
        comparisonRequest = StillComparisonRequest(binding: binding, provenance: provenance, sourceRange: range, scopeDigest: scopeDigest,
                                                   original: original, candidates: selected, exampleImage: exampleImage,
                                                   previewOnly: previewOnly)
        comparisonSerial += 1
        try presentNextComparison(state: state)
    }

    func requestNextComparison() {
        guard !comparisonPending, draft == nil, !isBusy else { return }
        perform { try presentNextComparison(state: $0) }
    }

    private func presentNextComparison(state: ProjectCoordinator) throws {
        guard let request = comparisonRequest else { return }
        try requireCurrent(request, state: state)
        // Strength changes may include exposure or white balance. Never send
        // these previews to the A/B preference learner.
        if request.previewOnly {
            clearComparisonResponse()
            comparisonSelection = nil
            if let first = candidates.first {
                showComparisonCandidate(first.gradeID)
                status = "\(candidates.count) distinct reference strengths ready"
            } else {
                cancelDraft()
                status = "No eligible reference strengths"
            }
            return
        }
        let selection = try comparisonTurn.request(in: request.scopeDigest, candidates: request.candidates.map(\.input))
        clearComparisonResponse()
        comparisonSelection = selection
        comparisonPending = selection.pair != nil
        if let gradeID = selection.visibleGradeIDs.first {
            showComparisonCandidate(gradeID)
        } else {
            cancelDraft()
        }
        if selection.pair != nil { status = "Comparison ready" }
        else if selection.visibleGradeIDs.isEmpty { status = "No other treatments to compare yet" }
        else { status = "Preview ready. Use This keeps it; Keep Current goes back." }
    }

    func showComparisonCandidate(_ id: UUID) {
        guard let request = comparisonRequest, draft == nil, candidates.contains(where: { $0.gradeID == id }),
              let item = request.candidates.first(where: { $0.row.gradeID == id }) else { return }
        bypass = false
        fullResolution = false
        activeCandidate = id
        viewerMode = .result
        showFrozenComparisonPreview(original: request.original, result: item.image)
    }

    func compare(_ choice: ComparisonChoice) {
        guard let pair = comparisonPair, let request = comparisonRequest, let project, draft == nil else { return }
        perform { state in
            try requireCurrent(request, state: state)
            _ = try state.recordComparison(projectID: project.id, expectedRevision: project.revision,
                clipID: request.binding.clipID, leftGradeID: pair.leftGradeID, rightGradeID: pair.rightGradeID,
                choice: choice, scope: compareForTheme ? .theme : .shot, reason: compareReason.isEmpty ? nil : compareReason)
            clearComparisonResponse()
            status = "Comparison recorded"
        }
    }

    func skipComparison() {
        guard comparisonPair != nil else { return }
        clearComparisonResponse()
        status = "Comparison skipped"
    }

    func keepCurrentTreatment() {
        clearComparisonResponse()
        comparisonSelection = nil
        if comparisonRequest?.previewOnly == true { comparisonRequest = nil }
        cancelDraft()
    }

    func applyCandidate(_ item: CandidateViewModel) {
        guard let request = comparisonRequest, let project, draft == nil,
              candidates.contains(where: { $0.gradeID == item.gradeID }) else { return }
        perform { state in
            try requireCurrent(request, state: state)
            _ = try state.applyCandidate(projectID: project.id, expectedRevision: project.revision,
                clipID: request.binding.clipID, baseGradeID: request.binding.workingGradeID, gradeID: item.gradeID)
            try refreshProject()
            status = "Applied the version you chose"
        }
    }

    private func requireCurrent(_ request: StillComparisonRequest, state: ProjectCoordinator) throws {
        let binding = request.binding
        guard project?.id == binding.projectID, clip?.id == binding.clipID,
              try StillComparisonRequest.Binding(project: state.project(id: binding.projectID), clip: state.clip(id: binding.clipID),
                  sourceDigest: state.asset(id: binding.sourceAssetID).sha256) == binding,
              try state.clipSourceRange(clipID: binding.clipID) == request.sourceRange else {
            resetComparison()
            cancelDraft()
            throw ContractError.invalid("This comparison belongs to an earlier edit.")
        }
    }

    private func clearComparisonResponse() {
        comparisonPending = false
        compareReason = ""
        compareForTheme = false
    }

    /// The pinned theme's rules that apply to this photo's media kind, profile and light.
    static func stillThemeRules(project: ProjectRecord, asset: AssetRecord, meanLuminance: Double,
                                state: ProjectCoordinator) throws -> [ThemeRuleInput] {
        let light = meanLuminance < 0.1 ? "dark" : meanLuminance > 0.55 ? "bright" : "mid"
        let pinnedRules = try state.themeRules(themeID: project.themeID, versionID: project.themeVersionID)
        return pinnedRules.map(\.input).filter { rule in
            let mediaMatches = rule.mediaKind.map { $0 == "still" } ?? true
            let profileMatches = rule.sourceProfileID.map { $0 == asset.profile } ?? true
            let lightMatches = rule.luminance.map { $0 == light } ?? true
            return mediaMatches && profileMatches && lightMatches && rule.tags.isEmpty
        }
    }

    static func honors(_ rule: ThemeRuleInput, operations: OpsV1) throws -> Bool {
        guard let path = rule.parameterPath, let limit = rule.constraintValue else { return true }
        let current: Double
        switch PlannerGradeParameter(rawValue: path) {
        case .exposure: current = operations.exposureEV
        case .warmth: current = operations.warmth
        case .tint: current = operations.tint
        case .contrast: current = operations.contrast
        case .saturation: current = operations.saturation
        default: throw ContractError.invalid("Unsupported comparison constraint.")
        }
        switch rule.constraintOperator {
        case "maximum": return current <= limit
        case "minimum": return current >= limit
        case "equal": return current == limit
        default: throw ContractError.invalid("Unsupported comparison constraint operator.")
        }
    }
}
