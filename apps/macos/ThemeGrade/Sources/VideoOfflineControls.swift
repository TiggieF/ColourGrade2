import AppKit
import AVFoundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

struct VideoOfflineControls: View {
    let video: VideoStudio
    let reviewedMask: VideoLocalGradeMask?
    @State private var draft: VideoReferenceMatch?
    @State private var reviewing: VideoReferenceMatch?
    @State private var shotSelection: VideoShotReferenceSelection?
    @State private var referencePicker: ReferencePick?
    @State private var referenceRegion: StillReferenceRectangle?
    @State private var confirmRemember = false
    @State private var error: String?

    private struct ReferencePick: Identifiable {
        let id = UUID()
        let clipID: UUID
        let referenceID: UUID
        let picture: CGImage
    }

    var body: some View {
        GroupBox("Offline Grade and Theme") {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Button(usesEnhancedFit ? "Match Look (Experimental)" : "Match Selected Reference") {
                        if let reference = video.studio.reference, let primary = video.studio.primaryReference {
                            fit(reference, referenceID: primary.id, label: "Video reference match")
                        }
                    }.disabled(!video.canUseSource || video.studio.reference == nil || video.sourcePreview == nil || video.operation != nil)
                    if !usesEnhancedFit {
                        Button("Match Look (Experimental)") {
                            if let reference = video.studio.reference, let primary = video.studio.primaryReference {
                                fit(reference, referenceID: primary.id, label: "Video reference match", version: .enhanced)
                            }
                        }.disabled(!video.canUseSource || video.studio.reference == nil || video.sourcePreview == nil || video.operation != nil)
                    }
                    if !video.cuts.isEmpty {
                        Button("Match Look Across Shots (Experimental)…") {
                            shotSelection = video.prepareOfflineShotMatch()
                        }.disabled(!video.canUseSource || video.studio.primaryReference == nil || video.operation != nil)
                    }
                    if let reviewedMask, let picture = video.studio.referenceImage,
                       let clip = video.clip, let reference = video.studio.primaryReference {
                        Button(referenceRegion == nil ? "Select Reference Region…" : "Edit Reference Region…") {
                            referencePicker = ReferencePick(clipID: clip.id, referenceID: reference.id, picture: picture)
                        }.disabled(video.operation != nil)
                        if let referenceRegion {
                            Button("Fit Reviewed Region \(reviewedMask.label)") {
                                do {
                                    draft = nil
                                    try video.fitReviewedRegionToReference(reviewedMask, referenceRegion: referenceRegion) {
                                        draft = $0
                                    }
                                } catch { self.error = error.localizedDescription }
                            }.disabled(!video.canUseSource || video.operation != nil)
                        }
                    }
                }
                if let draft {
                    Text(draft.label).font(.caption)
                    Button("Review Reference Match…") {
                        video.stop()
                        reviewing = draft
                    }.disabled(!video.referenceMatchIsCurrent(draft) || video.operation != nil)
                    Button("Discard Match") { discardMatch() }
                }
                DisclosureGroup("Approved Examples") {
                    ApprovedOutcomesView(studio: video.studio, outcomes: video.studio.approvedOutcomes,
                            themeName: video.studio.currentTheme?.name ?? "Unavailable",
                            emptyMessage: "No approved examples in the pinned theme.") { item, resultAvailable in
                        Button("Adapt Approved Example") {
                            adapt(item.example)
                        }.disabled(!video.canUseSource || !resultAvailable || video.sourcePreview == nil || video.operation != nil)
                    }
                }
                Button("Approve Grade") { approve() }
                Button("Remember for This Theme…") { confirmRemember = true }
                    .disabled(!video.canUseSource || video.operation != nil)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: video.clip?.id) {
            discardMatch()
            referenceRegion = nil
        }
        .onChange(of: video.studio.primaryReference?.id) {
            discardMatch()
            referenceRegion = nil
        }
        .onChange(of: video.project?.revision) { discardMatch() }
        .onChange(of: reviewedMask?.manifestDigest) { discardMatch() }
        .onChange(of: video.source?.sha256) { discardMatch() }
        .onChange(of: video.sourceNeedsRelink) {
            if video.sourceNeedsRelink { discardMatch() }
        }
        .sheet(item: $reviewing) { match in
            VideoReferenceReviewSheet(video: video, match: match) { preview in
                try video.applyOfflineReference(match, reviewed: preview)
                discardMatch()
            }
        }
        .sheet(item: $referencePicker) { selection in
            StillReferenceRegionPicker(image: selection.picture, title: "Reference Region",
                                       protecting: false, initial: referenceRegion) { rect in
                guard video.clip?.id == selection.clipID, video.studio.primaryReference?.id == selection.referenceID else {
                    throw ContractError.invalid("The current reference changed while selecting a region.")
                }
                draft = nil
                referenceRegion = rect
            }
        }
        .sheet(item: $shotSelection) { selection in
            VideoShotReferenceSheet(selection: selection) { selected in
                do {
                    draft = nil
                    try video.fitOfflineShots(selected) { draft = $0 }
                } catch { self.error = error.localizedDescription }
            }
        }
        .confirmationDialog("Add this video grade to the pinned theme?", isPresented: $confirmRemember) {
            Button("Add to Theme") { remember() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stores the source and result at the selected presentation frame with the immutable grade. It updates the theme for future proposals.")
        }
    }

    private var usesEnhancedFit: Bool {
        video.studio.facets.contains(.shadowColour) || video.recipe?.hasSpatialEdits == true
    }

    private func adapt(_ item: ApprovedExampleRecord) {
        guard let project = video.project, let state = video.studio.coordinator else { return }
        do {
            guard try state.approvedExamples(projectID: project.id).contains(item) else {
                throw ContractError.invalid("Choose an approved example from the pinned theme version.")
            }
            let image = try StillMedia.open(state.artifact(digest: item.resultPreviewDigest))
            fit(image, referenceID: item.id, label: "Adapt approved look to shot")
        } catch { self.error = error.localizedDescription }
    }

    private func approve() {
        guard let project = video.project, let clip = video.clip, let state = video.studio.coordinator else { return }
        do {
            _ = try state.approveGrade(projectID: project.id, expectedRevision: project.revision,
                                       clipID: clip.id, gradeID: clip.workingGradeID, scope: .shot)
            try video.studio.refreshProject(choose: clip.id)
            video.clip = video.studio.clip
            video.status = "Video grade approved"
        } catch { self.error = error.localizedDescription }
    }

    private func fit(_ target: StillImage, referenceID: UUID, label: String, version: ReferenceFitVersion = .baseline) {
        error = nil
        do {
            draft = nil
            try video.fitOfflineReference(target, referenceID: referenceID, label: label, version: version) { draft = $0 }
        } catch { self.error = error.localizedDescription }
    }

    private func discardMatch() {
        draft = nil
        reviewing = nil
    }

    private func remember() {
        guard let source = video.source, let recipe = video.recipe, let clip = video.clip, let project = video.project,
              let sample = video.sourcePreview, let renderer = video.studio.renderer, let worker = video.studio.worker,
              let frame = video.currentFrame(source), let state = video.studio.coordinator else { return }
        do {
            let range = try video.currentShot(source)
            let input = video.makeInput("video-descriptor.rgba", sample, role: "source")
            let payload = JSONValue.object(["image": try video.imageInfo(input, sample: sample, time: frame.pts)])
            let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "analysis.describe",
                                            input: CanonicalJSON.encode(payload))
            let scope = video.referenceWorkerScope(ticket: ticket, source: source, project: project, clip: clip, range: range)
            let resolved = recipe.resolved(at: frame.pts)
            let lut = try video.studio.lut(for: resolved)
            video.launchOperation(status: "Preparing the theme evidence…", ticket: ticket) { model, generation in
                let job = Task.detached {
                    var originalRecipe = resolved
                    originalRecipe.globalOps = .identity
                    originalRecipe.globalLUT = nil
                    let before = try renderer.render(sample.rgba, width: sample.width, height: sample.height,
                                                      recipe: originalRecipe, viewProfile: .sRGB)
                    let after = try renderer.render(sample.rgba, width: sample.width, height: sample.height,
                                                     recipe: resolved, lut: lut, viewProfile: .sRGB)
                    let original = try StillMedia.encode(before.rgba, width: sample.width, height: sample.height, preset: .png)
                    let result = try StillMedia.encode(after.rgba, width: sample.width, height: sample.height, preset: .png)
                    let description = try worker.run(method: "analysis.describe", scope: scope, payload: payload, inputs: [input])
                    return (original, result, description)
                }
                let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                try model.checkOperation(generation)
                guard let descriptor = result.2["descriptor"],
                      try state.finishJob(ticket, output: CanonicalJSON.encode(result.2)) == .succeeded else { return }
                let remembered = try state.rememberGrade(projectID: project.id, expectedRevision: project.revision,
                    clipID: clip.id, gradeID: clip.workingGradeID, sourcePreview: result.0, resultPreview: result.1,
                    descriptor: CanonicalJSON.encode(descriptor))
                try model.studio.refreshProject(choose: clip.id)
                model.clip = model.studio.clip
                model.status = remembered.state == .succeeded ? "Theme updated for future proposals" : "Theme evidence saved, update pending"
            }
        } catch { self.error = error.localizedDescription }
    }
}

struct VideoReferenceMatch: Identifiable, Sendable {
    var id: UUID { gradeID }
    let project: ProjectRecord
    let clip: ClipRecord
    let gradeID: UUID
    let label: String
    let sourceDigest: String
    let reviewSample: Int
}

extension VideoStudio {
    func fitOfflineReference(
        _ target: StillImage, referenceID: UUID, label: String,
        version requested: ReferenceFitVersion = .baseline,
        onReady: @escaping @MainActor (VideoReferenceMatch) -> Void
    ) throws {
        guard let source, let recipe, let clip, let project, let sample = sourcePreview,
              let worker = studio.worker, let state = studio.coordinator, let frame = currentFrame(source),
              canUseSource, operation == nil else {
            throw ContractError.invalid("Wait for the current source frame before matching a reference.")
        }
        let range = try currentShot(source)
        let resolved = recipe.resolved(at: frame.pts)
        // A shot-wide replacement writes every global control. Even controls
        // the fit leaves alone must be steady throughout the target shot.
        guard recipe.globalKeyframes.isEmpty || source.frameIndex.samples.lazy
            .drop(while: { $0.pts < range.start })
            .prefix(while: { $0.pts < range.end })
            .allSatisfy({ recipe.resolved(at: $0.pts).globalOps == resolved.globalOps }) else {
            throw ContractError.invalid("This shot's grade changes over time. Choose a shot with a steady grade or adjust this shot manually.")
        }
        let facets = studio.facets
        let version: ReferenceFitVersion = facets.contains(.shadowColour) || recipe.hasSpatialEdits ? .enhanced : requested
        let spatial = try recipe.hasSpatialEdits ? state.freezeLocalGrade(gradeID: clip.workingGradeID, sourceRange: range) : nil
        let prepared = try ReferenceFitRegion.prepare(sample: sample, resolved: resolved, frame: frame, plan: spatial)
        let request = try VideoReferenceFitInput(sourceBytes: prepared.rgba, source: sample, reference: target,
            referenceID: referenceID, recipe: prepared.recipe, time: frame.pts, facets: facets,
            strength: studio.strength, lut: studio.lut(for: resolved), version: version)
        let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "reference.fit",
                                        input: CanonicalJSON.encode(request.payload))
        let scope = referenceWorkerScope(ticket: ticket, source: source, project: project, clip: clip, range: range)
        launchOperation(status: "Matching reference for this shot…", ticket: ticket) { model, generation in
            let job = Task.detached { try request.run(worker: worker, scope: scope) }
            let fitted = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            try model.checkOperation(generation)
            let candidateOps = try version.candidate(from: fitted)
            guard try state.finishJob(ticket, output: CanonicalJSON.encode(fitted)) == .succeeded else { return }
            try model.studio.assertValidFacets(base: resolved.globalOps, fit: candidateOps,
                allowed: facets)
            guard candidateOps != resolved.globalOps else { model.status = version.noChangeMessage(for: fitted); return }
            let adjusted = try recipe.replacing(range, with: candidateOps, sampleTimes: source.frameIndex.samples.map(\.pts))
            let proposed = ProposedGrade(recipe: adjusted, label: label)
            let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                clipID: clip.id, baseGradeID: clip.workingGradeID, candidates: [proposed],
                provenance: version.rawValue, referenceFacetsByCandidate: [proposed.id: facets])
            guard let gradeID = receipt.candidateGrades[proposed.id] else { throw WorkerError.protocolFailure }
            onReady(VideoReferenceMatch(project: project, clip: clip, gradeID: gradeID, label: label,
                                        sourceDigest: source.sha256, reviewSample: frame.sampleIndex))
            model.status = "Reference match ready for review"
        }
    }

    func currentFrame(_ source: VideoSource) -> VideoFrameSample? {
        guard source.frameIndex.samples.indices.contains(sample), !showingPreviousPreview, !preparingPreview else { return nil }
        return source.frameIndex.samples[sample]
    }

    fileprivate func currentShot(_ source: VideoSource) throws -> RationalRange {
        let frameTimes = source.frameIndex.samples
        let start = cuts.filter { $0 <= sample }.max() ?? 0
        let end = cuts.filter { $0 > sample }.min()
        let last = try end.map { frameTimes[$0].pts } ?? RationalTime(source.frameIndex.coverage.end)
        return try RationalRange(start: frameTimes[start].pts, end: last)
    }

    fileprivate func makeInput(_ name: String, _ image: StillImage, role: String) -> WorkerInput {
        WorkerInput(filename: name, bytes: image.floatData, mediaType: "application/x-themegrade-rgbaf32le", role: role)
    }

    fileprivate func imageInfo(_ item: WorkerInput, sample: StillImage, time: RationalTime) throws -> JSONValue {
        let descriptor = item.image(width: sample.width, height: sample.height, profile: .rec709)
        guard case var .object(fields) = descriptor else { throw WorkerError.protocolFailure }
        fields["source_time"] = try CanonicalJSON.value(time)
        return .object(fields)
    }

    func referenceWorkerScope(ticket: JobTicket, source: VideoSource, project: ProjectRecord, clip: ClipRecord,
                       range: RationalRange) -> WorkerScope {
        WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID, projectID: project.id, revision: project.revision,
            sourceAssetID: clip.sourceAssetID, sourceDigest: source.sha256, clipInstanceID: clip.id, mappingID: clip.mappingID,
            gradeID: clip.workingGradeID, themeID: project.themeID, themeVersionID: project.themeVersionID, sourceRange: range)
    }
}
