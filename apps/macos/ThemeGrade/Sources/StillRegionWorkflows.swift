import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence
import ThemeGradePlanning

enum ProtectionSubject: String, CaseIterable {
    case skin = "Skin tones"
    case brand = "Brand colour"
    case custom = "Custom region"

    var symbol: String {
        switch self {
        case .skin: "person.crop.circle"
        case .brand: "eyedropper"
        case .custom: "rectangle.dashed"
        }
    }
}

struct StillRegionMark {
    let projectID: UUID
    let subjectID: UUID
    let digest: String
    let rect: StillReferenceRectangle
}

struct StillRegionMarks {
    var source: StillRegionMark?
    var reference: StillRegionMark?
}

struct StillRegionFit {
    let gradeID: UUID
    let projectID: UUID
    let projectRevision: Int64
    let clipID: UUID
    let baseGradeID: UUID
    let sourceRegion: StillReferenceRectangle
    let referenceRegion: StillReferenceRectangle
}

extension Studio {
    var stillSourceRegion: StillReferenceRectangle? {
        guard let mark = stillRegionMarks.source, asset?.mediaKind == .still,
              mark.projectID == project?.id, mark.subjectID == clip?.id, mark.digest == asset?.sha256 else { return nil }
        return mark.rect
    }

    var stillReferenceRegion: StillReferenceRectangle? {
        guard let mark = stillRegionMarks.reference, asset?.mediaKind == .still,
              mark.projectID == project?.id, mark.subjectID == primaryReference?.id,
              mark.digest == primaryReference?.imageDigest else { return nil }
        return mark.rect
    }

    var pendingStillRegionFit: StillRegionFit? {
        guard let fit = stagedStillRegionFit, fit.projectID == project?.id, fit.projectRevision == project?.revision,
              fit.clipID == clip?.id, fit.baseGradeID == clip?.workingGradeID,
              fit.sourceRegion == stillSourceRegion, fit.referenceRegion == stillReferenceRegion else { return nil }
        return fit
    }

    func setStillReferenceRegion(_ rect: StillReferenceRectangle?, for target: StillReferenceRegionTarget) {
        guard let project, let clip, let asset, asset.mediaKind == .still,
              rect?.isValid != false else { return }
        cancelAnalysis()
        discardStillRegionFit()
        switch target {
        case .source:
            stillRegionMarks.source = rect.map {
                StillRegionMark(projectID: project.id, subjectID: clip.id, digest: asset.sha256, rect: $0)
            }
        case .reference:
            stillRegionMarks.reference = primaryReference.flatMap { reference in
                rect.map { StillRegionMark(projectID: project.id, subjectID: reference.id, digest: reference.imageDigest, rect: $0) }
            }
        }
    }

    var canProtectStill: Bool {
        photo != nil && resultImage != nil && !preparingStillPreview && !isBusy && !bypass &&
        draft == nil && activeCandidate == nil && pendingStillRegionFit == nil &&
        (recipe?.appearanceLocks.count ?? 4) < 4
    }

    func protectStillRegion(_ rect: StillReferenceRectangle, subject: ProtectionSubject = .custom) throws {
        guard let state = coordinator, let clip, let project, let recipe, asset?.mediaKind == .still,
              draft == nil, !isBusy, recipe.appearanceLocks.count < 4 else {
            throw ContractError.invalid("Select a saved still grade with room for an appearance lock.")
        }
        defer { refreshStillRegionRevision(state: state, projectID: project.id) }
        let mask = try makeReviewedStillMask(rect, label: subject.rawValue, state: state, project: project, clip: clip)
        _ = try state.pinAppearance(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
            clipID: clip.id, baseGradeID: clip.workingGradeID, maskTrackID: mask.trackID,
            maskRevisionDigest: mask.digest, sourceRange: mask.range)
        stagedStillRegionFit = nil
        try refreshProject(choose: clip.id)
        status = "Saved the appearance of the selected region."
    }

    func removeStillProtection(_ lockID: UUID) throws {
        guard let state = coordinator, let clip, let project, asset?.mediaKind == .still, !isBusy, draft == nil else {
            throw ContractError.invalid("Select the saved still grade that owns this protection.")
        }
        _ = try state.unlockAppearance(projectID: project.id, expectedRevision: project.revision,
            clipID: clip.id, baseGradeID: clip.workingGradeID, lockIDs: [lockID])
        stagedStillRegionFit = nil
        try refreshProject(choose: clip.id)
        status = "Removed the appearance lock from the working grade."
    }

    func fitSelectedStillRegions(run: AnalysisRunner? = nil) {
        guard let sourceRegion = stillSourceRegion, let referenceRegion = stillReferenceRegion,
              let image = preview, let target = reference, let referenceID = primaryReference?.id,
              let recipe, let clip, let renderer, draft == nil, !isBusy, recipe.localLayers.count < 8 else {
            error = "Select regions on the current photo and reference, and save pending grade adjustments first."
            return
        }
        discardStillRegionFit()
        resetComparison()
        perform { state in
            let current = try refreshScope()
            let range = try state.clipSourceRange(clipID: clip.id)
            let sample = image.preview(maxEdge: 768)
            let rendered = try StillGradeFramePlan.render(sample, recipe: recipe, lut: lut(for: recipe), renderer: renderer,
                plan: stillPreviewPlan(for: recipe, gradeID: clip.workingGradeID), preClampWorkingLinear: true)
            let allowed = facets
            let request = try PairedReferenceFitInput(linearRGBA: rendered.rgba, source: sample, target: target,
                sourceRegion: sourceRegion, referenceRegion: referenceRegion, referenceID: referenceID,
                recipe: recipe, sourceTime: range.start, facets: allowed, strength: strength)
            launchWorker(method: "reference.fit", scope: current, payload: request.payload, inputs: request.inputs,
                         status: "Matching selected regions…", run: run) { [weak self] output, state, bound in
                guard let self, let project = self.project,
                      self.stillSourceRegion == sourceRegion, self.stillReferenceRegion == referenceRegion,
                      self.primaryReference?.id == referenceID else { return }
                let ops = try request.candidate(from: output)
                try self.assertValidFacets(base: .identity, fit: ops, allowed: allowed)
                guard ops != .identity else {
                    self.status = ReferenceFitVersion.enhanced.noChangeMessage(for: output)
                    return
                }
                defer { self.refreshStillRegionRevision(state: state, projectID: project.id) }
                let mask = try self.makeReviewedStillMask(sourceRegion, label: "Reference match region",
                                                           state: state, project: project, clip: clip)
                let saved = try state.project(id: bound.projectID)
                let scope = try state.regionPlanningScope(projectID: saved.id, expectedRevision: saved.revision,
                    clipID: clip.id, baseGradeID: bound.gradeID, maskRevisionDigest: mask.digest, sourceRange: mask.range)
                guard let layer = scope.target.newLayerID, let id = scope.candidateIDs.first else {
                    throw ContractError.invalid("The still grade has no room for another local layer.")
                }
                let candidate = RegionPlannerCandidate(id: id, label: "Regional reference match", edits: [
                    .addLocalLayer(layerID: layer, maskTrackID: mask.trackID, maskRevisionDigest: mask.digest,
                                   sourceRange: mask.range, opacity: 1, ops: ops)
                ])
                let receipt = try state.materializeRegionCandidates(scope: scope, candidates: [candidate],
                                                                    provenance: ReferenceFitVersion.enhanced.rawValue)
                guard let gradeID = receipt.candidateGrades[id] else { throw WorkerError.protocolFailure }
                try self.refreshProject(choose: clip.id)
                self.stagedStillRegionFit = StillRegionFit(gradeID: gradeID, projectID: saved.id,
                    projectRevision: saved.revision, clipID: clip.id, baseGradeID: bound.gradeID,
                    sourceRegion: sourceRegion, referenceRegion: referenceRegion)
                self.viewerMode = .result
                try self.renderViewer()
                self.status = "Regional reference match ready. Apply to save it."
            }
        }
    }

    func applyStillRegionFit() throws {
        guard let fit = pendingStillRegionFit, let state = coordinator, draft == nil, !isBusy else {
            throw ContractError.invalid("The region fit is no longer current.")
        }
        _ = try state.applyCandidate(projectID: fit.projectID, expectedRevision: fit.projectRevision,
                                     clipID: fit.clipID, baseGradeID: fit.baseGradeID, gradeID: fit.gradeID)
        stagedStillRegionFit = nil
        try refreshProject(choose: fit.clipID)
        status = "Applied the regional reference match."
    }

    func discardStillRegionFit() {
        guard stagedStillRegionFit != nil else { return }
        stagedStillRegionFit = nil
        perform { _ in try renderViewer() }
    }

    private func refreshStillRegionRevision(state: ProjectCoordinator, projectID: UUID) {
        // Saving the rectangle and recording its review are independently durable commands.
        // Refresh the workspace if a later admission step rejects the match or protection.
        guard project?.id == projectID, let live = try? state.project(id: projectID),
              project?.revision != live.revision else { return }
        try? refreshProject()
    }

    /// The box of each protected area, matched by the mask revision its lock pins. An area whose mask
    /// can't be read simply isn't outlined; the list in the Protect panel still shows it.
    static func protectionBoxes(_ locks: [AppearanceLockV1], clip: ClipRecord,
                                state: ProjectCoordinator) -> [UUID: StillReferenceRectangle] {
        guard !locks.isEmpty, let frame = try? state.stillMaskFrame(clipID: clip.id),
              let masks = try? state.manualMasks(projectID: clip.projectID, frame: frame) else { return [:] }
        var boxes: [UUID: StillReferenceRectangle] = [:]
        for lock in locks {
            if let mask = masks.first(where: { $0.manifestDigest == lock.maskRevisionDigest }),
               let box = StillReferenceRectangle.covering(mask.plane) {
                boxes[lock.id] = box
            }
        }
        return boxes
    }

    private func makeReviewedStillMask(
        _ rect: StillReferenceRectangle, label: String, state: ProjectCoordinator, project: ProjectRecord, clip: ClipRecord
    ) throws -> (trackID: UUID, digest: String, range: RationalRange) {
        guard rect.isValid else { throw ContractError.invalid("Select a nonempty rectangle inside the source photo.") }
        let frame = try state.stillMaskFrame(clipID: clip.id)
        let range = try state.clipSourceRange(clipID: clip.id)
        let unit = Double(StillReferenceRectangle.maximum)
        let edit = ManualMaskEdit(operation: .add,
            shape: .box(from: MaskPoint(x: Double(rect.minX) / unit, y: Double(rect.minY) / unit),
                        to: MaskPoint(x: Double(rect.maxX) / unit, y: Double(rect.maxY) / unit)))
        let viewport = MaskViewRect(x: 0, y: 0, width: Double(frame.orientedWidth), height: Double(frame.orientedHeight))
        let receipt = try state.saveManualMask(projectID: project.id, expectedRevision: project.revision,
            frame: frame, label: label, edits: [edit], viewport: viewport)
        guard let regionID = receipt.regionID, let reviewRevision = receipt.afterRevision,
              let proposed = try state.manualMasks(projectID: project.id, frame: frame).first(where: { $0.id == regionID }) else {
            throw ContractError.invalid("The source region could not be saved.")
        }
        _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: reviewRevision, frame: frame,
            regionID: regionID, priorManifestDigest: proposed.manifestDigest, sourceRange: range)
        guard let approved = try state.manualMasks(projectID: project.id, frame: frame).first(where: { $0.id == regionID }),
              approved.reviewState == .approved else {
            throw ContractError.invalid("The saved still region could not be reviewed.")
        }
        let bundle = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))
        return (bundle.maskTrackID, approved.manifestDigest, range)
    }
}
