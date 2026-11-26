import AppKit
import AVFoundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

struct VideoOfflineControls: View {
    let video: VideoStudio
    @State private var draft: Draft?
    @State private var confirmRemember = false
    @State private var error: String?

    private struct Draft {
        let project: ProjectRecord
        let clip: ClipRecord
        let gradeID: UUID
        let label: String
    }

    var body: some View {
        GroupBox("Offline Grade and Theme") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button(video.studio.selectedReferences.count > 1 ? "Match Offline Reference Frame" : "Match Selected Reference") {
                        if let reference = video.studio.reference, let primary = video.studio.primaryReference {
                            fit(reference, referenceID: primary.id, label: "Video reference match")
                        }
                    }.disabled(!video.canUseSource || video.studio.reference == nil || video.sourcePreview == nil || video.operation != nil)
                }
                if let draft {
                    Text(draft.label).font(.caption)
                    Button("Apply Reference Match") { apply(draft) }
                    Button("Dismiss") { self.draft = nil }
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
        .onChange(of: video.clip?.id) { draft = nil }
        .onChange(of: video.project?.activeReferenceSelectionID) { draft = nil }
        .confirmationDialog("Add this video grade to the pinned theme?", isPresented: $confirmRemember) {
            Button("Add to Theme") { remember() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stores the source and result at the selected presentation frame with the immutable grade. It updates the theme for future proposals.")
        }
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

    private func fit(_ target: StillImage, referenceID: UUID, label: String) {
        guard let source = video.source, let recipe = video.recipe, let clip = video.clip, let project = video.project,
              let sample = video.sourcePreview, let worker = video.studio.worker,
              let state = video.studio.coordinator, let frame = currentFrame(source) else { return }
        do {
            let range = try currentShot(source)
            let resolved = recipe.resolved(at: frame.pts)
            let input = makeInput("video-source.rgba", sample, role: "source")
            let ref = makeInput("video-reference.rgba", target, role: "reference")
            let data = try CanonicalJSON.encode(resolved)
            var artifacts = [input, ref]
            var lutValue: JSONValue = .null
            if let lut = try video.studio.lut(for: resolved) {
                let bytes = WorkerInput(filename: "video-lut.rgb", bytes: lut.canonicalVertices,
                    mediaType: "application/x-themegrade-lut-rgbf32le", role: "source")
                artifacts.append(bytes)
                lutValue = .object(["manifest": try CanonicalJSON.decode(JSONValue.self, from: lut.manifest),
                                    "artifact": bytes.reference])
            }
            let facets = video.studio.facets
            let options = facets.map(\.rawValue).sorted()
            let payload = JSONValue.object([
                "source_image": try imageInfo(input, sample: sample, time: frame.pts),
                "reference_image": ref.image(width: target.width, height: target.height, profile: .sRGB),
                "base_recipe": try CanonicalJSON.decode(JSONValue.self, from: data),
                "base_recipe_digest": .string(ContentDigest.sha256(data)), "reference_id": .uuid(referenceID),
                "options": .object(["allowed_facets": .array(options.map(JSONValue.string)), "strength": .number(video.studio.strength)]),
                "fit_bounds": .object([:]), "source_time": try CanonicalJSON.value(frame.pts), "global_lut_vertices": lutValue
            ])
            let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "reference.fit",
                                            input: CanonicalJSON.encode(payload))
            let scope = self.scope(ticket: ticket, source: source, project: project, clip: clip, range: range)
            let inputs = artifacts
            video.launchOperation(status: "Matching reference for this shot…", ticket: ticket) { model, generation in
                let job = Task.detached { try worker.run(method: "reference.fit", scope: scope, payload: payload, inputs: inputs) }
                let fitted = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                try model.checkOperation(generation)
                guard try state.finishJob(ticket, output: CanonicalJSON.encode(fitted)) == .succeeded,
                      let ops = fitted["candidate_ops"] else { return }
                let candidateOps = try CanonicalJSON.decode(OpsV1.self, from: CanonicalJSON.encode(ops))
                try model.studio.assertValidFacets(base: resolved.globalOps, fit: candidateOps,
                    allowed: facets)
                guard candidateOps != resolved.globalOps else { model.status = "Reference fit kept the current grade."; return }
                let adjusted = try recipe.replacing(range, with: candidateOps, sampleTimes: source.frameIndex.samples.map(\.pts))
                let proposed = ProposedGrade(recipe: adjusted, label: label)
                let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                    clipID: clip.id, baseGradeID: clip.workingGradeID, candidates: [proposed],
                    provenance: "deterministic_reference_fit_v1", referenceFacetsByCandidate: [proposed.id: facets])
                guard let gradeID = receipt.candidateGrades[proposed.id] else { throw WorkerError.protocolFailure }
                self.draft = Draft(project: project, clip: clip, gradeID: gradeID, label: label)
                model.status = "Reference match ready for review"
            }
        } catch { self.error = error.localizedDescription }
    }

    private func apply(_ pending: Draft) {
        guard video.clip?.id == pending.clip.id, let state = video.studio.coordinator else { return }
        do {
            _ = try state.applyCandidate(projectID: pending.project.id, expectedRevision: pending.project.revision,
                                         clipID: pending.clip.id, baseGradeID: pending.clip.workingGradeID, gradeID: pending.gradeID)
            try video.studio.refreshProject(choose: pending.clip.id)
            video.clip = video.studio.clip
            video.recipe = video.studio.recipe
            video.seek(video.sample)
            video.status = "Applied the scoped reference match"
            draft = nil
        } catch { self.error = error.localizedDescription }
    }

    private func remember() {
        guard let source = video.source, let recipe = video.recipe, let clip = video.clip, let project = video.project,
              let sample = video.sourcePreview, let renderer = video.studio.renderer, let worker = video.studio.worker,
              let frame = currentFrame(source), let state = video.studio.coordinator else { return }
        do {
            let range = try currentShot(source)
            let input = makeInput("video-descriptor.rgba", sample, role: "source")
            let payload = JSONValue.object(["image": try imageInfo(input, sample: sample, time: frame.pts)])
            let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "analysis.describe",
                                            input: CanonicalJSON.encode(payload))
            let scope = self.scope(ticket: ticket, source: source, project: project, clip: clip, range: range)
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

    private func currentFrame(_ source: VideoSource) -> VideoFrameSample? {
        guard source.frameIndex.samples.indices.contains(video.sample), !video.showingPreviousPreview, !video.preparingPreview else { return nil }
        return source.frameIndex.samples[video.sample]
    }

    private func currentShot(_ source: VideoSource) throws -> RationalRange {
        let frameTimes = source.frameIndex.samples
        let start = video.cuts.filter { $0 <= video.sample }.max() ?? 0
        let end = video.cuts.filter { $0 > video.sample }.min()
        let last = try end.map { frameTimes[$0].pts } ?? RationalTime(source.frameIndex.coverage.end)
        return try RationalRange(start: frameTimes[start].pts, end: last)
    }

    private func makeInput(_ name: String, _ image: StillImage, role: String) -> WorkerInput {
        WorkerInput(filename: name, bytes: image.floatData, mediaType: "application/x-themegrade-rgbaf32le", role: role)
    }

    private func imageInfo(_ item: WorkerInput, sample: StillImage, time: RationalTime) throws -> JSONValue {
        let descriptor = item.image(width: sample.width, height: sample.height, profile: .rec709)
        guard case var .object(fields) = descriptor else { throw WorkerError.protocolFailure }
        fields["source_time"] = try CanonicalJSON.value(time)
        return .object(fields)
    }

    private func scope(ticket: JobTicket, source: VideoSource, project: ProjectRecord, clip: ClipRecord,
                       range: RationalRange) -> WorkerScope {
        WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID, projectID: project.id, revision: project.revision,
            sourceAssetID: clip.sourceAssetID, sourceDigest: source.sha256, clipInstanceID: clip.id, mappingID: clip.mappingID,
            gradeID: clip.workingGradeID, themeID: project.themeID, themeVersionID: project.themeVersionID, sourceRange: range)
    }
}
