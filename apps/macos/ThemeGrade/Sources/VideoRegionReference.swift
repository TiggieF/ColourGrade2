import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradePersistence
import ThemeGradePlanning

extension VideoStudio {
    func fitReviewedRegionToReference(
        _ selected: VideoLocalGradeMask, referenceRegion: StillReferenceRectangle,
        onReady: @escaping @MainActor (VideoReferenceMatch) -> Void
    ) throws {
        guard let source, let recipe, let clip, let project, let sample = sourcePreview,
              let frame = currentFrame(source), let target = studio.reference, let reference = studio.primaryReference,
              let state = studio.coordinator, let renderer = studio.renderer, let worker = studio.worker,
              selected.sourceRange.start <= frame.pts, frame.pts < selected.sourceRange.end, canUseSource,
              !hasDraftControls, operation == nil, sample.sourceDigest == source.sha256 else {
            throw ContractError.invalid("Choose a frame within the reviewed region and a current reference area.")
        }
        let regionalScope = try state.regionPlanningScope(projectID: project.id, expectedRevision: project.revision,
            clipID: clip.id, baseGradeID: clip.workingGradeID, maskRevisionDigest: selected.manifestDigest,
            sourceRange: selected.sourceRange)
        guard let layer = regionalScope.target.newLayerID, let candidateID = regionalScope.candidateIDs.first else {
            throw ContractError.invalid("This grade has no room for another local layer.")
        }
        let identity = MaskFrameIdentity(sampleIndex: frame.sampleIndex, pts: frame.pts)
        let bundle = try MaskBundle.decode(state.artifact(digest: selected.manifestDigest))
        guard try bundle.sample(for: identity, forFinalExport: true).visibility == .visible else {
            throw ContractError.invalid("Choose a frame where the reviewed region is visible.")
        }
        let coverage = try bundle.loadPlanes(for: identity, forFinalExport: true, read: { try state.artifact(digest: $0) }).coverage
        let resolved = recipe.resolved(at: frame.pts)
        let lut = try studio.lut(for: resolved)
        let plan = try recipe.hasSpatialEdits
            ? state.freezeLocalGrade(gradeID: clip.workingGradeID, sourceRange: selected.sourceRange)
            : nil
        let linear: RenderedFrame
        if let plan {
            linear = try AppearanceLockFrameRenderer.render(sample.rgba, width: sample.width, height: sample.height,
                recipe: resolved, renderer: renderer, lut: lut, time: frame.pts, sampleIndex: frame.sampleIndex,
                plan: plan, viewProfile: nil, finalWorkingLinear: false, preClampWorkingLinear: true)
        } else {
            linear = try renderer.render(sample.rgba, width: sample.width, height: sample.height, recipe: resolved,
                sourceTime: frame.pts, localLayers: [], appearanceLocks: [], lut: lut,
                preClampWorkingLinear: true, purpose: .analysis)
        }

        // Only use proxy pixels whose sampling footprint is fully covered by the
        // reviewed region. The fitted layer uses the original feathered mask.
        let outside = Data(coverage.littleEndianBytes.map { ~$0 })
        let exclusion = try ReferenceFitRegion.CoveragePlane(width: coverage.size.width, height: coverage.size.height, bytes: outside)
        let isolated = try ReferenceFitRegion.excludingRegions(in: linear.rgba, width: sample.width, height: sample.height,
                                                               planes: [exclusion])
        let fullRegion = StillReferenceRectangle(0, 0, StillReferenceRectangle.maximum, StillReferenceRectangle.maximum)
        let facets = studio.facets
        let input = try PairedReferenceFitInput(linearRGBA: isolated, source: sample, target: target,
            sourceRegion: fullRegion, referenceRegion: referenceRegion, referenceID: reference.id,
            recipe: recipe, sourceTime: frame.pts, facets: facets, strength: studio.strength)
        let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "reference.fit",
                                        input: CanonicalJSON.encode(input.payload))
        let scope = referenceWorkerScope(ticket: ticket, source: source, project: project, clip: clip, range: selected.sourceRange)
        launchOperation(status: "Matching the reviewed video region…", ticket: ticket) { model, generation in
            let work = Task.detached(priority: .userInitiated) {
                try worker.run(method: "reference.fit", scope: scope, payload: input.payload, inputs: input.inputs)
            }
            let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try model.checkOperation(generation)
            let ops = try input.candidate(from: result)
            try model.studio.assertValidFacets(base: .identity, fit: ops, allowed: facets)
            guard try state.finishJob(ticket, output: CanonicalJSON.encode(result)) == .succeeded else { return }
            guard ops != .identity else {
                model.status = ReferenceFitVersion.enhanced.noChangeMessage(for: result)
                return
            }
            let candidate = RegionPlannerCandidate(id: candidateID, label: "Regional reference match", edits: [
                .addLocalLayer(layerID: layer, maskTrackID: bundle.maskTrackID, maskRevisionDigest: selected.manifestDigest,
                               sourceRange: selected.sourceRange, opacity: 1, ops: ops)
            ])
            let receipt = try state.materializeRegionCandidates(scope: regionalScope, candidates: [candidate],
                                                                provenance: ReferenceFitVersion.enhanced.rawValue)
            guard let gradeID = receipt.candidateGrades[candidateID] else { throw WorkerError.protocolFailure }
            onReady(VideoReferenceMatch(project: project, clip: clip, gradeID: gradeID, label: "Match for \(selected.label)",
                                        sourceDigest: source.sha256, reviewSample: frame.sampleIndex))
            model.status = "Regional reference match ready. Apply to save it."
        }
    }
}
