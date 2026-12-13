import Foundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

struct ProjectDirectionBatch: Identifiable {
    let id = UUID()
    let projectID: UUID
    let revision: Int64
    let originatingClip: UUID
    let originatingRange: RationalRange
    let before: OpsV1
    let after: OpsV1
}

struct ProjectBatchReview: View {
    let video: VideoStudio
    let request: ProjectDirectionBatch
    @Environment(\.dismiss) private var dismiss
    @State private var targets: [Target] = []
    @State private var selected = Set<String>()
    @State private var issue: String?

    struct Target: Identifiable {
        let id: String
        let name: String
        let clip: ClipRecord
        let range: RationalRange
        let times: [RationalTime]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review project scope").font(.headline)
            Text("Choose the shots that will receive the proposed control changes.")
                .foregroundStyle(.secondary)
            List(targets) { target in
                Toggle(target.name, isOn: Binding(
                    get: { selected.contains(target.id) },
                    set: { enabled in
                        if enabled { selected.insert(target.id) } else { selected.remove(target.id) }
                    }
                ))
            }.frame(minHeight: 230)
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Apply to \(selected.count) Shots") { apply() }
                    .buttonStyle(.borderedProminent).disabled(selected.isEmpty)
            }
        }.padding(18).frame(width: 600)
            .onAppear { load() }
    }

    private func load() {
        guard let state = video.studio.coordinator else { return }
        do {
            for clip in try state.clips(projectID: request.projectID) {
                let asset = try state.asset(id: clip.sourceAssetID)
                guard let digest = asset.frameIndexDigest, let range = asset.sourceRange else { continue }
                let index = try CanonicalJSON.decode(VideoFrameIndex.self, from: state.artifact(digest: digest))
                let times = index.samples.map(\.pts)
                let ranges = try state.currentShotMap(projectID: request.projectID, clipID: clip.id)?.shots.map(\.range) ?? [range]
                for (slot, shot) in ranges.enumerated() {
                    let id = clip.id.uuidString + "/" + String(slot)
                    var targetRange = shot
                    if clip.id == request.originatingClip {
                        let lower = max(shot.start, request.originatingRange.start)
                        let upper = min(shot.end, request.originatingRange.end)
                        if lower < upper {
                            targetRange = try RationalRange(start: lower, end: upper)
                            selected.insert(id)
                        }
                    }
                    targets.append(Target(id: id, name: asset.name + " • Shot \(slot + 1)",
                                          clip: clip, range: targetRange, times: times))
                }
            }
        } catch { issue = error.localizedDescription }
    }

    private func apply() {
        guard let state = video.studio.coordinator else { return }
        do {
            let groups = Dictionary(grouping: targets.filter { selected.contains($0.id) }, by: { $0.clip.id })
            guard groups.keys.allSatisfy({ video.controlDrafts[$0] == nil }) else {
                throw ContractError.invalid("Save or discard adjustments in the selected clips before applying this batch.")
            }
            let updates = try groups.keys.sorted(by: { $0.uuidString < $1.uuidString }).map { clipID in
                let group = groups[clipID]!
                let clip = group[0].clip
                var recipe = try state.recipe(gradeID: clip.workingGradeID)
                for target in group.sorted(by: { $0.range.start < $1.range.start }) {
                    let base = recipe.resolved(at: target.range.start).globalOps
                    let patch = updatedOps(base, before: request.before, after: request.after)
                    recipe = try recipe.replacing(target.range, with: patch, sampleTimes: target.times)
                }
                return ProjectBatchGrade(clipID: clipID, expectedBaseID: clip.workingGradeID, recipe: recipe)
            }
            _ = try state.applyProjectBatch(projectID: request.projectID, expectedRevision: request.revision, selections: updates)
            try video.studio.refreshProject(choose: video.clip?.id)
            video.recipe = video.studio.recipe
            video.clip = video.studio.clip
            video.seek(video.sample)
            video.status = "Applied changes to \(selected.count) reviewed project shots."
            dismiss()
        } catch { issue = error.localizedDescription }
    }

    private func updatedOps(_ base: OpsV1, before: OpsV1, after: OpsV1) -> OpsV1 {
        var result = base
        if before.exposureEV != after.exposureEV { result.exposureEV = after.exposureEV }
        if before.warmth != after.warmth { result.warmth = after.warmth }
        if before.tint != after.tint { result.tint = after.tint }
        if before.contrast != after.contrast { result.contrast = after.contrast }
        if before.curve != after.curve { result.curve = after.curve }
        if before.shadowRGB != after.shadowRGB { result.shadowRGB = after.shadowRGB }
        if before.highlightRGB != after.highlightRGB { result.highlightRGB = after.highlightRGB }
        if before.saturation != after.saturation { result.saturation = after.saturation }
        return result
    }
}
