import AVFoundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

struct VideoShotReferenceSelection: Identifiable {
    let id = UUID()
    let project: ProjectRecord
    let clip: ClipRecord
    let referenceID: UUID
    let shots: [Range<Int>]
    var selected: Set<Int>
}

struct VideoShotReferenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var selection: VideoShotReferenceSelection
    let ready: (VideoShotReferenceSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Match Look Across Shots").font(.headline)
            Text("Choose which shots to fit to the selected reference. Each shot receives one steady grade.")
                .foregroundStyle(.secondary)
            List(selection.shots.indices, id: \.self) { index in
                let frames = selection.shots[index]
                Toggle("Shot \(index + 1), frames \(frames.lowerBound + 1)–\(frames.upperBound)",
                    isOn: Binding(get: { selection.selected.contains(index) }, set: { included in
                        if included { selection.selected.insert(index) }
                        else { selection.selected.remove(index) }
                    }))
            }.frame(minHeight: 180)
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Fit Selected Shots") {
                    ready(selection)
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(selection.selected.isEmpty)
            }
        }.padding(20).frame(width: 420)
    }
}

enum ReferenceShotSamples {
    static func representatives(in shot: Range<Int>) -> [Int] {
        if shot.count < 3 { return Array(shot) }
        return [shot.lowerBound + shot.count / 6, shot.lowerBound + shot.count / 2,
                shot.upperBound - 1 - shot.count / 6]
    }

    /// Choose an actual fitted candidate with minimum distance to the other validated fits.
    static func representativeGrade(_ fits: [OpsV1], requested: Int) -> OpsV1? {
        guard fits.count > requested / 2 else { return nil }
        func distance(_ first: OpsV1, _ second: OpsV1) -> Double {
            abs(first.exposureEV - second.exposureEV) +
                2 * (abs(first.warmth - second.warmth) + abs(first.tint - second.tint)) +
                4 * abs(first.contrast - second.contrast) +
                10 * zip(first.curve, second.curve).reduce(0) { $0 + abs($1.0 - $1.1) } +
                10 * zip(first.shadowRGB, second.shadowRGB).reduce(0) { $0 + abs($1.0 - $1.1) } +
                2 * abs(first.saturation - second.saturation)
        }
        return fits.min { first, second in
            fits.reduce(0) { $0 + distance(first, $1) } < fits.reduce(0) { $0 + distance(second, $1) }
        }
    }
}

extension VideoStudio {
    func prepareOfflineShotMatch() -> VideoShotReferenceSelection? {
        guard canUseSource, operation == nil, !hasDraftControls, let source, let project, let clip,
              let reference = studio.primaryReference, !cuts.isEmpty else { return nil }
        let count = source.frameIndex.samples.count
        let boundaries = [0] + cuts.filter { (1..<count).contains($0) }.sorted() + [count]
        let shots = zip(boundaries, boundaries.dropFirst()).map { $0..<$1 }
        guard let current = shots.firstIndex(where: { $0.contains(sample) }) else { return nil }
        return VideoShotReferenceSelection(project: project, clip: clip, referenceID: reference.id,
                                           shots: shots, selected: [current])
    }

    func fitOfflineShots(
        _ selection: VideoShotReferenceSelection, onReady: @escaping @MainActor (VideoReferenceMatch) -> Void
    ) throws {
        guard let current = prepareOfflineShotMatch(), current.project == selection.project, current.clip == selection.clip,
              current.referenceID == selection.referenceID, current.shots == selection.shots,
              !selection.selected.isEmpty, selection.selected.isSubset(of: Set(current.shots.indices)),
              let source, let recipe, let target = studio.reference, let worker = studio.worker,
              let state = studio.coordinator else {
            throw ContractError.invalid("The source, shots or reference changed. Open the shot selection again.")
        }
        stop()
        let project = current.project
        let clip = current.clip
        let selected = selection.selected.sorted()
        let samples = source.frameIndex.samples
        let times = samples.map(\.pts)
        let facets = studio.facets
        let strength = studio.strength
        let lut = try studio.lut(for: recipe)
        guard lut?.localContrast == nil else { throw LocalContrastRestriction.selectiveMatch }
        let requests = selected.map { index in
            JSONValue.object(["shot": .number(Double(index)),
                              "sample_indices": .array(ReferenceShotSamples.representatives(in: current.shots[index])
                                .map { .number(Double($0)) })])
        }
        let input = try CanonicalJSON.encode(JSONValue.object([
            "fit_version": .string(ReferenceFitVersion.enhanced.rawValue),
            "reference_id": .uuid(current.referenceID), "source_sha256": .string(source.sha256),
            "base_grade_id": .uuid(clip.workingGradeID), "strength": .number(strength),
            "facets": .array(facets.map(\.rawValue).sorted().map(JSONValue.string)), "shots": .array(requests)
        ]))
        let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision,
                                        method: "reference.fit", input: input)

        launchOperation(status: "Matching selected shots…", ticket: ticket) { model, generation in
            var verifier = VideoPreviewSourceVerifier()
            let sourceVersion = try verifier.verify(source)
            var output = recipe
            var report: [JSONValue] = []
            var matched = 0
            var reviewSample: Int?
            for index in selected {
                try model.checkOperation(generation)
                guard model.selectionMatches, try state.project(id: project.id).revision == project.revision else {
                    throw ContractError.invalid("The project changed while matching shots.")
                }
                model.status = "Matching shot \(index + 1) of \(current.shots.count)…"
                let shot = current.shots[index]
                let base = recipe.resolved(at: times[shot.lowerBound])
                let end = try (shot.upperBound < times.count) ? times[shot.upperBound] : RationalTime(source.frameIndex.coverage.end)
                let range = try RationalRange(start: times[shot.lowerBound], end: end)
                if !times[shot].allSatisfy({ recipe.resolved(at: $0).globalOps == base.globalOps }) {
                    report.append(.object(["shot": .number(Double(index)), "status": .string("kept_animated_grade")]))
                    continue
                }
                let spatial: FrozenLocalGrade?
                do {
                    spatial = try recipe.hasSpatialEdits ? state.freezeLocalGrade(gradeID: clip.workingGradeID, sourceRange: range) : nil
                } catch {
                    report.append(.object(["shot": .number(Double(index)), "status": .string("kept_spatial_grade")]))
                    continue
                }
                let indices = ReferenceShotSamples.representatives(in: shot)
                let scope = model.referenceWorkerScope(ticket: ticket, source: source, project: project, clip: clip, range: range)
                let work = Task.detached(priority: .userInitiated) {
                    try await Self.fitShotSamples(source: source, sourceVersion: sourceVersion, samples: indices,
                        base: base, target: target, referenceID: current.referenceID, strength: strength, facets: facets,
                        lut: lut, spatial: spatial, worker: worker, scope: scope)
                }
                let replies = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try model.checkOperation(generation)
                let usable = try replies.compactMap { reply -> OpsV1? in
                    guard let reply, reply["fit_status"] != .string("kept_base_weak_evidence"),
                          Self.doesNotIncreaseClipping(reply) else { return nil }
                    let ops = try ReferenceFitVersion.enhanced.candidate(from: reply)
                    try model.studio.assertValidFacets(base: base.globalOps, fit: ops, allowed: facets)
                    return ops
                }
                let fitted = ReferenceShotSamples.representativeGrade(usable, requested: indices.count)
                if let fitted, fitted != base.globalOps {
                    output = try output.replacing(range, with: fitted, sampleTimes: times)
                    if reviewSample == nil { reviewSample = indices[indices.count / 2] }
                    matched += 1
                }
                report.append(.object(["shot": .number(Double(index)),
                    "status": .string(fitted == nil ? "kept_weak_fit" : (fitted == base.globalOps ? "kept_base" : "matched")),
                    "samples": .array(replies.map { $0 ?? .null })]))
            }
            try sourceVersion.checkCurrent()
            let evidence = try CanonicalJSON.encode(JSONValue.array(report))
            guard try state.finishJob(ticket, output: evidence) == .succeeded else { return }
            let summary = "Matched \(matched) of \(selected.count) selected shots"
            guard let reviewSample else { model.status = summary + ". Existing grades were retained."; return }
            let proposed = ProposedGrade(recipe: output, label: "Match look across shots")
            let receipt = try state.materializeCandidates(projectID: project.id, expectedRevision: project.revision,
                clipID: clip.id, baseGradeID: clip.workingGradeID, candidates: [proposed],
                provenance: ReferenceFitVersion.enhanced.rawValue, referenceFacetsByCandidate: [proposed.id: facets])
            guard let gradeID = receipt.candidateGrades[proposed.id] else { throw WorkerError.protocolFailure }
            onReady(VideoReferenceMatch(project: project, clip: clip, gradeID: gradeID, label: summary,
                                        sourceDigest: source.sha256, reviewSample: reviewSample,
                                        referenceID: selection.referenceID))
            model.status = summary + ". Review the match before applying it."
        }
    }

    nonisolated private static func fitShotSamples(
        source: VideoSource, sourceVersion: VideoSourceVersion, samples: [Int], base: RecipeV1,
        target: StillImage, referenceID: UUID, strength: Double, facets: Set<ReferenceFacet>, lut: CubeLUT?,
        spatial: FrozenLocalGrade?, worker: WorkerClient, scope: WorkerScope
    ) async throws -> [JSONValue?] {
        var replies: [JSONValue?] = []
        for index in samples {
            try Task.checkCancellation()
            try sourceVersion.checkCurrent()
            let frame = source.frameIndex.samples[index]
            let decoder = try await VideoMedia.openFrameSource(source, startingAt: frame.time)
            guard let decoded = try decoder.frame(), decoded.pts == frame.time else {
                throw VideoMediaError.read("A reference-fit sample missed the exact presentation frame.")
            }
            let preview = VideoMedia.preview(decoded.rgba, source: source, maxEdge: 512)
            let prepared: ReferenceFitRegion.Prepared
            do {
                prepared = try ReferenceFitRegion.prepare(sample: preview, resolved: base, frame: frame, plan: spatial)
            } catch {
                replies.append(nil)
                continue
            }
            try sourceVersion.checkCurrent()
            let request = try VideoReferenceFitInput(sourceBytes: prepared.rgba, source: preview, reference: target,
                referenceID: referenceID, recipe: prepared.recipe, time: frame.pts, facets: facets,
                strength: strength, lut: lut, version: .enhanced)
            replies.append(try request.run(worker: worker, scope: scope))
        }
        return replies
    }

    private static func doesNotIncreaseClipping(_ result: JSONValue) -> Bool {
        let metric = "pre_clamp_clipped_pixel_fraction"
        guard let diagnostics = result["diagnostics"],
              case let .number(base)? = diagnostics["base"]?[metric],
              case let .number(final)? = diagnostics["final"]?[metric] else { return false }
        return final <= base
    }
}
