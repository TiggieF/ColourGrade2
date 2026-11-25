import AppKit
import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

extension VideoStudio {
    func matchSceneExposure() {
        guard let source, let clip, let project, let recipe, let state = studio.coordinator, !cuts.isEmpty else { return }
        stop()
        let partition = [0] + cuts.sorted() + [source.frameIndex.samples.count]
        guard let reference = partition.dropLast().indices.last(where: { partition[$0] <= sample }) else { return }
        let alert = NSAlert()
        alert.messageText = "Match exposure across these shots?"
        alert.informativeText = "Use shot \(reference + 1) as the reference for this clip. This creates a new grade for the reviewed shot group."
        alert.addButton(withTitle: "Match Exposure")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        cancel()
        status = "Measuring source luminance…"
        let work = Task.detached(priority: .userInitiated) {
            try await Self.fitSceneExposure(source: source, recipe: recipe, partition: partition, reference: reference)
        }
        operation = Task { [weak self] in
            guard let self else { return }
            defer { self.operation = nil }
            do {
                let match = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                guard self.studio.project?.id == project.id, self.studio.project?.revision == project.revision,
                      self.clip?.id == clip.id else { throw ContractError.invalid("The clip changed during scene analysis.") }
                _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
                    clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: match.recipe,
                    label: "Scene exposure match")
                _ = try state.putArtifact(CanonicalJSON.encode(match.report), mediaType: "application/json", role: "scene_match")
                try self.studio.refreshProject(choose: clip.id)
                self.recipe = self.studio.recipe
                self.clip = self.studio.clip
                self.status = "Matched \(partition.count - 1) shots to shot \(reference + 1)"
                self.seek(self.sample)
            } catch is CancellationError {
            } catch { self.issue = error.localizedDescription }
        }
    }

    nonisolated static func fitSceneExposure(
        source: VideoSource, recipe: RecipeV1, partition: [Int], reference: Int
    ) async throws -> (recipe: RecipeV1, report: JSONValue) {
        let samples = source.frameIndex.samples
        let shots = Array(zip(partition, partition.dropFirst()))
        let chosen = shots.map { $0 + ($1 - $0 - 1) / 2 }
        guard chosen.indices.contains(reference) else { throw ContractError.invalid("Select a valid reference shot.") }
        let reader = try await VideoMedia.openFrameSource(source)
        var medians: [Double] = []
        var clipping: [Double] = []
        var counts: [Int] = []
        while medians.count < chosen.count, let decoded = try reader.frame() {
            let expected = samples[chosen[medians.count]]
            if decoded.pts < expected.time { continue }
            guard decoded.pts == expected.time else { throw VideoMediaError.read("An exposure reference sample was missed.") }
            let proxy = VideoMedia.preview(decoded.rgba, source: source, maxEdge: 160)
            var values: [Double] = []
            var outside = 0
            for index in stride(from: 0, to: proxy.rgba.count, by: 4) {
                let raw = (Double(proxy.rgba[index]), Double(proxy.rgba[index + 1]), Double(proxy.rgba[index + 2]))
                if !(0...1).contains(raw.0) || !(0...1).contains(raw.1) || !(0...1).contains(raw.2) { outside += 1 }
                func linear(_ n: Double) -> Double { pow(max(0, min(n, 1)), 2.4) }
                values.append(0.2126 * linear(raw.0) + 0.7152 * linear(raw.1) + 0.0722 * linear(raw.2))
            }
            values.sort()
            let middle = values.count / 2
            medians.append(values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle])
            counts.append(values.count)
            clipping.append(Double(outside) / Double(values.count))
        }
        guard medians.count == chosen.count, counts[reference] >= 1024, clipping[reference] <= 0.20,
              medians[reference] >= 0.0001 else {
            throw ContractError.invalid("The selected reference shot has too few valid samples, too much clipping or insufficient light.")
        }
        var output = recipe
        var reports: [JSONValue] = []
        let times = samples.map(\.pts)
        for (index, bounds) in shots.enumerated() {
            let raw = log2(max(medians[reference], 0.0001) / max(medians[index], 0.0001))
            let delta = (min(0.75, max(-0.75, raw)) * 24).rounded(.toNearestOrAwayFromZero) / 24
            var ops = recipe.resolved(at: samples[bounds.0].pts).globalOps
            ops.exposureEV += delta
            try ops.validated()
            let end = try bounds.1 == samples.count ? RationalTime(source.frameIndex.coverage.end) : samples[bounds.1].pts
            let range = try RationalRange(start: samples[bounds.0].pts, end: end)
            output = try output.replacing(range, with: ops, sampleTimes: times)
            reports.append(.object(["sample_index": .number(Double(chosen[index])), "median_linear_y": .number(medians[index]),
                                    "delta_ev": .number(delta), "source_range": try CanonicalJSON.value(range)]))
        }
        return (output, .object(["schema_version": .string("1.0.0"), "source_sha256": .string(source.sha256),
                                 "reference_shot": .number(Double(reference)), "shots": .array(reports)]))
    }
}
