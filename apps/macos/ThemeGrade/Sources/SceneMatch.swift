import AVFoundation
import Foundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

struct SceneMatchSelection: Identifiable, Sendable {
    let id = UUID()
    let clipID: UUID
    let projectID: UUID
    let revision: Int64
    let shotRanges: [Range<Int>]
    var representatives: [Int]
    var included: Set<Int>
    var reference: Int
}

struct SceneMatchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var selection: SceneMatchSelection
    let confirm: (SceneMatchSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Match Exposure Across Shots").font(.headline)
            Text("Choose which shots share a lighting look and select one frame per shot.")
                .foregroundStyle(.secondary)
            Picker("Reference shot", selection: $selection.reference) {
                ForEach(selection.included.sorted(), id: \.self) { index in
                    Text("Shot \(index + 1)").tag(index)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(selection.shotRanges.indices, id: \.self) { index in
                        HStack {
                            Toggle("Shot \(index + 1)", isOn: Binding(
                                get: { selection.included.contains(index) },
                                set: { included in
                                    if included { selection.included.insert(index) }
                                    else { selection.included.remove(index) }
                                }
                            ))
                            .disabled(index == selection.reference)
                            Spacer()
                            let bounds = selection.shotRanges[index]
                            Stepper("Frame \(selection.representatives[index] + 1)",
                                    value: $selection.representatives[index],
                                    in: bounds.lowerBound...(bounds.upperBound - 1))
                                .accessibilityLabel("Representative frame for shot \(index + 1)")
                                .accessibilityValue("Frame \(selection.representatives[index] + 1)")
                                .disabled(!selection.included.contains(index) || bounds.count < 2)
                        }
                    }
                }
            }.frame(maxHeight: 275)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Match Exposure") {
                    let selected = selection
                    dismiss()
                    confirm(selected)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection.included.count < 2)
            }
        }.padding(20).frame(minWidth: 425)
    }
}

extension VideoStudio {
    func prepareSceneMatch() -> SceneMatchSelection? {
        guard selectionMatches, let source, let clip, let project, !cuts.isEmpty else { return nil }
        stop()
        let partition = [0] + cuts.sorted() + [source.frameIndex.samples.count]
        let shots = zip(partition, partition.dropFirst()).map { $0..<$1 }
        guard let reference = shots.firstIndex(where: { $0.contains(sample) }) else { return nil }
        var representatives = shots.map { $0.lowerBound + ($0.count - 1) / 2 }
        representatives[reference] = sample
        return SceneMatchSelection(clipID: clip.id, projectID: project.id, revision: project.revision, shotRanges: shots,
                                   representatives: representatives, included: Set(shots.indices), reference: reference)
    }

    func matchSceneExposure(_ match: SceneMatchSelection) {
        guard selectionMatches, let source, let clip, let project, let recipe, let state = studio.coordinator,
              match.clipID == clip.id, match.projectID == project.id, match.revision == project.revision else {
            issue = "The edit changed while reviewing the scene. Open the shot selection again."
            return
        }
        stop()
        do {
            let input = try CanonicalJSON.encode(JSONValue.object([
                "schema_version": .string("1.0.0"), "source_sha256": .string(source.sha256),
                "reference_shot": .number(Double(match.reference)),
                "representatives": .array(match.included.sorted().map { index in
                    .object(["shot_index": .number(Double(index)),
                             "sample_index": .number(Double(match.representatives[index]))])
                })
            ]))
            let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision,
                                            method: "analysis.scene_exposure", input: input)
            launchOperation(status: "Measuring source luminance…", ticket: ticket) { scoped, generation in
                let work = Task.detached(priority: .userInitiated) {
                    try await Self.fitSceneExposure(source: source, recipe: recipe, match: match)
                }
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try scoped.checkOperation(generation)
                guard scoped.selectionMatches, scoped.project?.revision == project.revision else {
                    throw VideoMediaError.read("The edit changed during scene analysis.")
                }
                guard try state.finishJob(ticket, output: CanonicalJSON.encode(result.report)) == .succeeded else {
                    throw VideoMediaError.read("The exposure measurements are outdated.")
                }
                _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
                    clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: result.recipe,
                    label: "Scene exposure match")
                try scoped.studio.refreshProject(choose: clip.id)
                scoped.recipe = scoped.studio.recipe
                scoped.clip = scoped.studio.clip
                scoped.status = "Matched \(match.included.count) shots to shot \(match.reference + 1)"
                scoped.seek(scoped.sample)
            }
        } catch { issue = error.localizedDescription }
    }

    nonisolated static func fitSceneExposure(
        source: VideoSource, recipe: RecipeV1, match: SceneMatchSelection
    ) async throws -> (recipe: RecipeV1, report: JSONValue) {
        let samples = source.frameIndex.samples
        let members = match.included.sorted()
        guard members.count >= 2, match.included.contains(match.reference) else {
            throw ContractError.invalid("Choose a reference and at least one other shot.")
        }
        var measurements: [Int: LuminanceMeasurement] = [:]
        for index in members {
            try Task.checkCancellation()
            guard match.shotRanges.indices.contains(index), match.representatives.indices.contains(index),
                  match.shotRanges[index].lowerBound >= 0, match.shotRanges[index].upperBound <= samples.count,
                  match.shotRanges[index].contains(match.representatives[index]),
                  samples.indices.contains(match.representatives[index]) else {
                throw ContractError.invalid("Choose a valid presentation sample within each selected shot.")
            }
            let expected = samples[match.representatives[index]]
            let decoder = try await VideoMedia.openFrameSource(source, startingAt: expected.time)
            while let decoded = try decoder.frame() {
                if decoded.pts < expected.time { continue }
                guard decoded.pts == expected.time else { break }
                measurements[index] = try luminanceMeasurement(decoded.rgba)
                break
            }
            guard measurements[index] != nil else {
                throw VideoMediaError.read("An exposure reference sample was missed.")
            }
        }
        guard let reference = measurements[match.reference], reference.count >= 1024,
              reference.clippedFraction <= 0.20, reference.median >= 0.0001 else {
            throw ContractError.invalid("The selected reference shot has too few valid samples, too much clipping or insufficient light.")
        }
        var output = recipe
        var reports: [JSONValue] = []
        let times = samples.map(\.pts)
        for index in members {
            guard let measured = measurements[index] else {
                throw ContractError.invalid("A shot is missing its luminance measurement.")
            }
            let bounds = match.shotRanges[index]
            let raw = log2(max(reference.median, 0.0001) / max(measured.median, 0.0001))
            let delta = (min(0.75, max(-0.75, raw)) * 24).rounded(.toNearestOrAwayFromZero) / 24
            let end = try bounds.upperBound == samples.count
                ? RationalTime(source.frameIndex.coverage.end) : samples[bounds.upperBound].pts
            let range = try RationalRange(start: samples[bounds.lowerBound].pts, end: end)
            if delta != 0 {
                let baseline = recipe.resolved(at: samples[bounds.lowerBound].pts).globalOps
                guard samples[bounds].allSatisfy({ recipe.resolved(at: $0.pts).globalOps == baseline }) else {
                    throw ContractError.invalid("Shot \(index + 1) has animated adjustments. Deselect it or adjust its exposure manually.")
                }
                var ops = baseline
                ops.exposureEV += delta
                guard (-4...4).contains(ops.exposureEV) else {
                    throw ContractError.invalid("Exposure matching would push shot \(index + 1) outside the supported range.")
                }
                output = try output.replacing(range, with: ops, sampleTimes: times)
            }
            let representative = samples[match.representatives[index]]
            reports.append(.object([
                "shot_index": .number(Double(index)), "sample_index": .number(Double(representative.sampleIndex)),
                "source_time": try CanonicalJSON.value(representative.pts), "median_linear_y": .number(measured.median),
                "source_clipped_fraction": .number(measured.clippedFraction), "valid_sample_count": .number(Double(measured.count)),
                "delta_ev": .number(delta), "source_range": try CanonicalJSON.value(range)
            ]))
        }
        return (output, .object([
            "schema_version": .string("1.0.0"), "source_sha256": .string(source.sha256),
            "output_recipe_sha256": .string(ContentDigest.sha256(try CanonicalJSON.encode(output))),
            "reference_shot": .number(Double(match.reference)), "shots": .array(reports)
        ]))
    }

    private struct LuminanceMeasurement {
        let median: Double
        let count: Int
        let clippedFraction: Double
    }

    nonisolated private static func luminanceMeasurement(_ rgba: [Float]) throws -> LuminanceMeasurement {
        var values: [Double] = []
        values.reserveCapacity(rgba.count / 4)
        var outside = 0
        func linear(_ value: Double) -> Double { pow(max(0, min(value, 1)), 2.4) }
        for index in stride(from: 0, to: rgba.count, by: 4) {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard rgba[index + 3] == 1 else { continue }
            let (r, g, b) = (Double(rgba[index]), Double(rgba[index + 1]), Double(rgba[index + 2]))
            if !(0...1).contains(r) || !(0...1).contains(g) || !(0...1).contains(b) { outside += 1 }
            values.append(0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b))
        }
        guard !values.isEmpty else { throw VideoMediaError.read("The representative frame has no opaque samples.") }
        values.sort()
        let middle = values.count / 2
        let median = values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
        return LuminanceMeasurement(median: median, count: values.count,
                                    clippedFraction: Double(outside) / Double(values.count))
    }
}
