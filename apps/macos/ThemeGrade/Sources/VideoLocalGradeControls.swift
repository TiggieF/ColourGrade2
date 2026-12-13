import SwiftUI
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence

struct VideoLocalGradeMask {
    let label: String
    let manifestDigest: String
    let sourceRange: RationalRange

    init(label: String, manifestDigest: String, sourceRange: RationalRange) {
        self.label = label
        self.manifestDigest = manifestDigest
        self.sourceRange = sourceRange
    }

    init?(_ mask: SavedManualMask) {
        guard mask.reviewState == .approved else { return nil }
        self.init(label: mask.label, manifestDigest: mask.manifestDigest, sourceRange: mask.sourceRange)
    }
}

struct VideoLocalGradeControls: View {
    let video: VideoStudio
    let mask: VideoLocalGradeMask?
    @State private var selectedID: UUID?
    @State private var controls = OpsV1.identity
    @State private var opacity = 1.0
    @State private var linear = false

    private var layers: [LocalLayerV1] { video.recipe?.localLayers ?? [] }
    private var selected: LocalLayerV1? { layers.first { $0.id == selectedID } }
    private var sourceTime: RationalTime? {
        guard let samples = video.source?.frameIndex.samples, samples.indices.contains(video.sample) else { return nil }
        return samples[video.sample].pts
    }

    var body: some View {
        GroupBox("Local Grade") {
            VStack(alignment: .leading, spacing: 8) {
                if let mask {
                    Button("Add Layer for \(mask.label)") { add(mask) }.disabled(layers.count >= 8)
                }
                if !layers.isEmpty {
                    Picker("Layer", selection: $selectedID) {
                        Text("Choose Layer").tag(nil as UUID?)
                        ForEach(Array(layers.enumerated()), id: \.element.id) { index, layer in
                            Text(layer.placement == .beforeGrade ? "Lighting \(index + 1) · before look" : "Layer \(index + 1)")
                                .tag(Optional(layer.id))
                        }
                    }
                }
                if let layer = selected {
                    Slider(value: $opacity, in: 0...1) { Text("Opacity") }
                    Slider(value: $controls.exposureEV, in: -4...4) { Text("Exposure") }
                    Slider(value: $controls.warmth, in: -1...1) { Text("Warmth") }
                    Slider(value: $controls.tint, in: -1...1) { Text("Tint · green ↔ magenta") }
                    if layer.placement == .afterGrade {
                        Slider(value: $controls.contrast, in: 0.5...1.5) { Text("Contrast") }
                        Slider(value: $controls.saturation, in: 0...2) { Text("Saturation") }
                    } else {
                        Text("Lighting runs before the look. Saved pins apply last.").font(.caption)
                    }
                    Button("Save Base Controls") {
                        change(layer.id, label: "Edit local layer") {
                            $0.ops = controls
                            $0.opacity = opacity
                        }
                    }
                    Toggle("Interpolate to Next Keyframe", isOn: $linear)
                    HStack {
                        Button("Save Keyframe at Current Frame") {
                            guard let sourceTime else { return }
                            change(layer.id, label: "Save local grade keyframe") {
                                $0.opacity = opacity
                                $0.keyframes.removeAll { $0.sourceTime == sourceTime }
                                $0.keyframes.append(.init(sourceTime: sourceTime, ops: controls,
                                                         interpolation: linear ? .linear : .hold))
                                $0.keyframes.sort { $0.sourceTime < $1.sourceTime }
                            }
                        }
                        .disabled(sourceTime.flatMap(layer.operations(at:)) == nil || video.showingPreviousPreview)
                        Button("Remove Keyframe") {
                            change(layer.id, label: "Remove local grade keyframe") {
                                $0.keyframes.removeAll { $0.sourceTime == sourceTime }
                            }
                        }
                        .disabled(!layer.keyframes.contains { $0.sourceTime == sourceTime })
                    }
                    HStack {
                        Button("Move Earlier") { move(layer.id, by: -1) }.disabled(neighbour(of: layer, by: -1) == nil)
                        Button("Move Later") { move(layer.id, by: 1) }.disabled(neighbour(of: layer, by: 1) == nil)
                        Button("Remove Layer") {
                            save(layers.filter { $0.id != layer.id }, label: "Remove local layer")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(!video.selectionMatches || video.operation != nil)
        .onChange(of: selectedID) { reloadControls() }
        .onChange(of: video.clip?.workingGradeID) { reloadControls() }
        .onChange(of: sourceTime) { reloadControls() }
    }

    private func reloadControls() {
        guard let layer = selected else {
            selectedID = layers.first?.id
            return
        }
        controls = sourceTime.flatMap(layer.operations(at:)) ?? layer.ops
        opacity = layer.opacity
        linear = layer.keyframes.first { $0.sourceTime == sourceTime }?.interpolation == .linear
    }

    private func add(_ selectedMask: VideoLocalGradeMask) {
        guard let state = video.studio.coordinator else { return }
        do {
            let mask = try MaskBundle.decode(state.artifact(digest: selectedMask.manifestDigest))
            guard mask.reviewState == .approved else { throw MaskBundleError.reviewRequired }
            let id = UUIDv7.make()
            let layer = LocalLayerV1(id: id, maskTrackID: mask.maskTrackID,
                maskRevisionDigest: selectedMask.manifestDigest, sourceRange: selectedMask.sourceRange,
                opacity: 1, ops: .identity)
            save(layers + [layer], label: "Add local layer")
            selectedID = id
        } catch { video.issue = error.localizedDescription }
    }

    private func change(_ id: UUID, label: String, edit: (inout LocalLayerV1) -> Void) {
        var updated = layers
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
        edit(&updated[index])
        save(updated, label: label)
    }

    private func neighbour(of layer: LocalLayerV1, by offset: Int) -> Int? {
        let stage = layers.indices.filter { layers[$0].placement == layer.placement }
        guard let index = stage.firstIndex(where: { layers[$0].id == layer.id }),
              stage.indices.contains(index + offset) else { return nil }
        return stage[index + offset]
    }

    private func move(_ id: UUID, by offset: Int) {
        var updated = layers
        guard let index = updated.firstIndex(where: { $0.id == id }),
              let other = neighbour(of: updated[index], by: offset) else { return }
        updated.swapAt(index, other)
        save(updated, label: "Reorder local layers")
    }

    private func save(_ updated: [LocalLayerV1], label: String) {
        do { try video.saveLocalGrade(updated, label: label) }
        catch { video.issue = error.localizedDescription }
    }
}

extension VideoStudio {
    func saveLocalGrade(_ layers: [LocalLayerV1], label: String) throws {
        guard selectionMatches, let clip, let project, let state = studio.coordinator, var recipe else {
            throw ContractError.invalid("Select the video occurrence for this local grade.")
        }
        stop()
        recipe.localLayers = layers
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
            clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: recipe, label: label)
        try studio.refreshProject(choose: clip.id)
        synchronizeGrade()
        status = label
    }
}
