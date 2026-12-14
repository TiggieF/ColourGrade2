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
    @State private var showsOtherMatches = false
    @State private var error: String?
    @AppStorage(Preference.experimental) private var experimental = false

    private struct ReferencePick: Identifiable {
        let id = UUID()
        let clipID: UUID
        let referenceID: UUID
        let picture: CGImage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if video.studio.primaryReference != nil { matchBox }
            decisionsBox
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
        .onChange(of: video.studio.hasLocalContrast) {
            if error == LocalContrastRestriction.selectiveMatch.localizedDescription { error = nil }
        }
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
        .confirmationDialog("Teach \(video.studio.currentTheme?.name ?? "this theme")?", isPresented: $confirmRemember) {
            Button("Teach Theme") { remember() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frame and its saved grade become an example the theme uses for future matches. Teaching also approves this grade.")
        }
    }

    private var matchBox: some View {
        GroupBox("Match") {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    if let reference = video.studio.reference, let primary = video.studio.primaryReference {
                        fit(reference, referenceID: primary.id, label: "Video reference match")
                    }
                } label: {
                    Label("Match to Reference", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                }
                .buttonStyle(DeskButton(primary: true)).disabled(!video.canFitCurrentFrame || video.studio.reference == nil)
                .help("Match this frame's shot to the selected reference, then review it before applying")
                if usesEnhancedFit {
                    DeskHint("Uses the experimental look match because shadow colour or local edits are in use.")
                }
                if let draft {
                    Text(draft.label).font(.caption).foregroundStyle(Desk.muted)
                    HStack {
                        Button("Review Match…") {
                            video.stop()
                            reviewing = draft
                        }.buttonStyle(DeskButton(primary: true))
                            .disabled(!video.referenceMatchIsCurrent(draft) || video.operation != nil)
                        Button("Discard") { discardMatch() }.buttonStyle(DeskButton())
                    }
                    DeskHint("Review the match on a few frames, then apply it to save a new version.")
                }
                DisclosureGroup(isExpanded: $showsOtherMatches) {
                    VStack(alignment: .leading, spacing: 10) {
                        CalibrateLookButton(studio: video.studio, video: video)
                        MultiFrameCalibrationButton(video: video, reviewedMask: reviewedMask)
                        DeskHint("Learn one look from two to five frames of this shot.")
                        ReferenceDriftButton(video: video)
                        DeskHint("Check the saved grade on every frame of this shot against the reference.")
                        if experimental && !usesEnhancedFit {
                            Button("Look Match (Experimental)") {
                                if let reference = video.studio.reference, let primary = video.studio.primaryReference {
                                    fit(reference, referenceID: primary.id, label: "Video reference match", version: .enhanced)
                                }
                            }.buttonStyle(DeskButton()).disabled(!video.canFitCurrentFrame || video.studio.reference == nil)
                        }
                        if experimental && !video.cuts.isEmpty {
                            Button("Match Across Shots (Experimental)…") {
                                shotSelection = video.prepareOfflineShotMatch()
                            }.buttonStyle(DeskButton())
                                .disabled(!video.canUseSource || video.studio.primaryReference == nil || video.operation != nil)
                        }
                        if let reviewedMask, let picture = video.studio.referenceImage,
                           let clip = video.clip, let reference = video.studio.primaryReference {
                            Divider()
                            DeskCaption("Match the selected mask")
                            Button(referenceRegion == nil ? "Select Reference Region…" : "Edit Reference Region…") {
                                referencePicker = ReferencePick(clipID: clip.id, referenceID: reference.id, picture: picture)
                            }.disabled(video.operation != nil)
                            if let referenceRegion {
                                Button("Match Mask \(reviewedMask.label) to Region") {
                                    do {
                                        draft = nil
                                        try video.fitReviewedRegionToReference(reviewedMask, referenceRegion: referenceRegion) {
                                            draft = $0
                                        }
                                    } catch { self.error = error.localizedDescription }
                                }.disabled(!video.canFitCurrentFrame)
                            }
                        }
                    }.padding(.top, 8).disabled(video.drawingMask || video.operation != nil)
                } label: {
                    Text("Other ways to match").font(.system(size: 13, weight: .semibold))
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var decisionsBox: some View {
        GroupBox("Approve and teach") {
            VStack(alignment: .leading, spacing: 8) {
                Button("Approve") { approve() }.buttonStyle(DeskButton())
                DeskHint("Marks the saved grade as final for this shot. Saving or exporting never approves.")
                Button("Teach This Theme…") {
                    video.stop()
                    confirmRemember = true
                }.buttonStyle(DeskButton()).disabled(!video.canRememberWorkingFrame)
                DeskHint("Approves this grade and adds the frame to the current theme as an example for future matches.")
                DisclosureGroup("Theme examples") {
                    ApprovedOutcomesView(studio: video.studio, outcomes: video.studio.approvedOutcomes,
                            themeName: video.studio.currentTheme?.name ?? "Unavailable",
                            emptyMessage: "No examples in this theme yet.") { item, resultAvailable in
                        Button("Adapt to This Shot") {
                            adapt(item.example)
                        }.disabled(!video.canFitCurrentFrame || !resultAvailable)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var usesEnhancedFit: Bool {
        video.studio.facets.contains(.shadowColour) || video.recipe?.hasSpatialEdits == true
    }

    private func adapt(_ item: ApprovedExampleRecord) {
        guard let project = video.project, let state = video.studio.coordinator else { return }
        do {
            guard try state.approvedExamples(projectID: project.id).contains(item) else {
                throw ContractError.invalid("Choose an approved example from the current theme.")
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
        guard let worker = video.studio.worker else { return }
        do {
            try video.rememberWorkingFrame { scope, payload, inputs in
                try worker.run(method: "analysis.describe", scope: scope, payload: payload, inputs: inputs)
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
    let referenceID: UUID
}

extension VideoStudio {
    var canFitCurrentFrame: Bool {
        guard canUseSource, operation == nil, !hasDraftControls, let source,
              let sourcePreview, sourcePreview.sourceDigest == source.sha256 else { return false }
        return currentFrame(source) != nil
    }

    var canRememberWorkingFrame: Bool { canFitCurrentFrame }

    func rememberWorkingFrame(
        describe: @escaping @Sendable (WorkerScope, JSONValue, [WorkerInput]) throws -> JSONValue
    ) throws {
        guard canRememberWorkingFrame, let source, let clip, let project, let sample = sourcePreview,
              let renderer = studio.renderer, let frame = currentFrame(source), let state = studio.coordinator,
              let sourceFrameIndexDigest else {
            throw ContractError.invalid("Select a frame and save any video adjustments before remembering it.")
        }
        stop()
        let recipe = try state.recipe(gradeID: clip.workingGradeID)
        let range = try RationalRange(start: frame.pts, end: RationalTime(frame.time + frame.length))
        let localGrade = try recipe.hasSpatialEdits ? state.freezeLocalGrade(gradeID: clip.workingGradeID, sourceRange: range) : nil
        try localGrade?.validateExport(recipe: recipe, sourceDigest: source.sha256,
                                      frameIndexDigest: sourceFrameIndexDigest, sourceRange: range)
        let resolved = recipe.resolved(at: frame.pts)
        let lut = try studio.lut(for: recipe)
        let input = makeInput("video-descriptor.rgba", sample, role: "source")
        let payload = JSONValue.object(["image": try imageInfo(input, sample: sample, time: frame.pts)])
        let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "analysis.describe",
                                        input: CanonicalJSON.encode(payload))
        let scope = referenceWorkerScope(ticket: ticket, source: source, project: project, clip: clip, range: range)
        issue = nil
        launchOperation(status: "Preparing the theme evidence…", ticket: ticket) { model, generation in
            let job = Task.detached(priority: .userInitiated) {
                var verifier = VideoPreviewSourceVerifier()
                let version = try verifier.verify(source)
                var originalRecipe = resolved
                originalRecipe.globalOps = .identity
                originalRecipe.globalLUT = nil
                originalRecipe.localLayers = []
                originalRecipe.appearanceLocks = []
                let before = try renderer.render(sample.rgba, width: sample.width, height: sample.height,
                                                  recipe: originalRecipe, viewProfile: .sRGB)
                let lockedSource = try await Self.rememberedLockInput(source: source, frame: frame, recipe: resolved)
                let after = try Self.renderVideoPreviewGrade(sample.rgba, width: sample.width, height: sample.height,
                    recipe: resolved, renderer: renderer, lut: lut, frame: frame, localGrade: localGrade,
                    lockedSource: lockedSource)
                let original = try StillMedia.encode(before.rgba, width: sample.width, height: sample.height, preset: .png)
                let result = try StillMedia.encode(after.rgba, width: sample.width, height: sample.height, preset: .png)
                let description = try describe(scope, payload, [input])
                try version.checkCurrent()
                return (original: original, graded: result, description: description, sourceVersion: version)
            }
            let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            try model.checkOperation(generation)
            guard model.selectionMatches, model.clip?.id == clip.id else { throw CancellationError() }
            try result.sourceVersion.checkCurrent()
            guard let descriptor = result.description["descriptor"] else { throw WorkerError.protocolFailure }
            guard try state.finishJob(ticket, output: CanonicalJSON.encode(result.description)) == .succeeded else { return }
            let remembered = try state.rememberGrade(projectID: project.id, expectedRevision: project.revision,
                clipID: clip.id, gradeID: clip.workingGradeID, sourcePreview: result.original, resultPreview: result.graded,
                descriptor: CanonicalJSON.encode(descriptor))
            try model.studio.refreshProject(choose: clip.id)
            model.clip = model.studio.clip
            model.status = remembered.state == .succeeded ? "Theme updated for future proposals" : "Theme evidence saved, update pending"
        }
    }

    nonisolated static func rememberedLockInput(source: VideoSource, frame: VideoFrameSample, recipe: RecipeV1) async throws
        -> (pixels: [Float], source: VideoSource)? {
        guard !recipe.appearanceLocks.isEmpty else { return nil }
        let decoder = try await VideoMedia.openFrameSource(source, startingAt: frame.time)
        while let decoded = try decoder.frame() {
            try Task.checkCancellation()
            if decoded.pts < frame.time { continue }
            if decoded.pts == frame.time { return (decoded.rgba, source) }
            break
        }
        throw VideoMediaError.read("The selected presentation sample is missing.")
    }

    func fitOfflineReference(
        _ target: StillImage, referenceID: UUID, label: String,
        version requested: ReferenceFitVersion = .baseline,
        onReady: @escaping @MainActor (VideoReferenceMatch) -> Void
    ) throws {
        guard !hasDraftControls else {
            throw ContractError.invalid("Save or discard the video adjustments before matching a reference.")
        }
        guard canFitCurrentFrame, let source, let recipe, let clip, let project, let sample = sourcePreview,
              let worker = studio.worker, let state = studio.coordinator, let frame = currentFrame(source) else {
            throw ContractError.invalid("Wait for the current source frame before matching a reference.")
        }
        if studio.hasLocalContrast { throw LocalContrastRestriction.selectiveMatch }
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
                                        sourceDigest: source.sha256, reviewSample: frame.sampleIndex,
                                        referenceID: referenceID))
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
