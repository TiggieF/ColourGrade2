import AppKit
import Foundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

struct ReferenceControls: View {
    @Bindable var studio: Studio
    let targetScope: String
    @State private var pickerProject: ProjectRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu("Choose Reference…") {
                    Button("Photo…") { studio.pickStill(asReference: true) }
                    Button("Video…") { pickerProject = studio.project }
                }.disabled(studio.project == nil)
                if studio.reference != nil { Button("Clear") { studio.removeReference() } }
            }
            if let primary = studio.primaryReference, let picture = studio.referenceImage {
                HStack {
                    Image(decorative: picture, scale: 1).resizable().scaledToFit()
                        .frame(width: 56, height: 48)
                    VStack(alignment: .leading) {
                        if let index = primary.sampleIndex {
                            Text("Video reference · Frame \(index + 1)")
                        } else {
                            Text("Photo reference")
                        }
                        Text(targetScope).foregroundStyle(.secondary)
                    }.font(.caption)
                }
                if studio.selectedReferences.count > 1 {
                    let frames = studio.selectedReferences.compactMap(\.sampleIndex).sorted().map { String($0 + 1) }
                    Text("Selected frames: \(frames.joined(separator: ", ")). Offline matching uses the primary frame.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(ReferenceFacet.allCases) { facet in
                    Toggle(facet.title, isOn: Binding(get: { studio.facets.contains(facet) },
                                         set: { _ in studio.toggleFacet(facet) }))
                }
                Text("Unselected controls stay unchanged. Colour changes can still affect perceived brightness or contrast.")
                    .font(.caption).foregroundStyle(.secondary)
                let strength = studio.strength.formatted(.percent.precision(.fractionLength(0)))
                Text("Strength \(strength)").font(.caption)
                Slider(value: $studio.strength, in: 0...1, onEditingChanged: { editing in
                    if !editing { studio.perform { _ in try studio.saveReferenceOptions() } }
                }).accessibilityLabel("Reference strength").accessibilityValue(strength)
            }
        }
        .sheet(item: $pickerProject) { project in
            VideoReferencePicker(studio: studio, project: project)
        }
    }
}

private struct VideoReferencePicker: View {
    enum Mode: String, CaseIterable, Identifiable {
        case frame = "Single Frame"
        case segment = "Segment"
        var id: Self { self }
    }

    let studio: Studio
    let project: ProjectRecord
    @Environment(\.dismiss) private var dismiss
    @State private var source: VideoSource?
    @State private var picture: CGImage?
    @State private var index = 0
    @State private var mode = Mode.frame
    @State private var inFrame: Int?
    @State private var outFrame: Int?
    @State private var primary: Int?
    @State private var issue: String?
    @State private var work: Task<Void, Never>?
    @State private var runID = UUID()
    @State private var loading = false
    @State private var saving = false

    private var segmentSamples: [Int] {
        guard let source, let inFrame, let outFrame else { return [] }
        return (try? VideoReferenceCapture.representativeSamples(in: source.frameIndex, from: inFrame, through: outFrame)) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Open Reference Video…") { choose() }.disabled(loading)
                if let source { Text(source.url.lastPathComponent).lineLimit(1) }
                if loading {
                    WorkspaceActivityIndicator()
                        .accessibilityLabel(saving ? "Saving reference frames" : "Preparing reference preview")
                }
            }
            ZStack {
                Color.black
                if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFit() }
            }.frame(height: 300)
            if let source {
                frameControls(source).disabled(saving)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { stop(); dismiss() }
                Button(mode == .frame ? "Use Frame" : "Use Segment") { use() }
                    .buttonStyle(.borderedProminent)
                    .disabled(loading || picture == nil || (mode == .segment && primary == nil))
            }
        }.frame(width: 560).padding(16)
            .onDisappear { stop() }
    }

    private func frameControls(_ source: VideoSource) -> some View {
        let count = source.frameIndex.samples.count
        let time = source.frameIndex.samples[index].pts
        return VStack(alignment: .leading, spacing: 8) {
            if count > 1 {
                Picker("Reference selection", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Slider(value: Binding(get: { Double(index) }, set: { seek(Int($0)) }),
                       in: 0...Double(count - 1), step: 1)
                    .accessibilityLabel("Reference presentation frame")
            }
            Text("Frame \(index + 1) of \(count) · \(time.ticks)/\(time.timescale) s").font(.caption)
            if mode == .segment {
                HStack {
                    Button(inFrame.map { "Set In (\($0 + 1))" } ?? "Set In") { inFrame = index; primary = nil }
                    Button(outFrame.map { "Set Out (\($0 + 1))" } ?? "Set Out") { outFrame = index; primary = nil }
                }.disabled(loading || picture == nil)
                let samples = segmentSamples
                if samples.isEmpty {
                    Text("Choose an In frame and a later Out frame. Both are included.").font(.caption)
                } else {
                    Text("Representative frames: \(samples.map { String($0 + 1) }.joined(separator: ", "))").font(.caption)
                    Picker("Offline match frame", selection: Binding(get: { primary }, set: { selected in
                        primary = selected
                        if let selected { seek(selected) }
                    })) {
                        Text("Choose a frame").tag(nil as Int?)
                        ForEach(samples, id: \.self) { sample in
                            Text("Frame \(sample + 1)").tag(Optional(sample))
                        }
                    }
                    Text("Offline matching uses this frame. The planner can use all sampled frames.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func choose() {
        guard let renderer = studio.renderer else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        let opening = runID
        panel.chooseWorkspaceURL { url in
            guard opening == runID else { return }
            source = nil
            picture = nil
            index = 0
            mode = .frame
            inFrame = nil
            outFrame = nil
            primary = nil
            run({
                let source = try await NativeCapabilities.inspectVideoForImport(url)
                let image = try await VideoReferenceCapture.preview(source: source, index: 0, renderer: renderer)
                return (source, image)
            }) { selected, image in
                picture = try StillMedia.displayImage(image.rgba, width: image.width, height: image.height)
                source = selected
            }
        }
    }

    private func seek(_ target: Int) {
        guard index != target, let source, let renderer = studio.renderer else { return }
        index = target
        picture = nil
        run({
            try await VideoReferenceCapture.preview(source: source, index: target, renderer: renderer)
        }) { image in
            picture = try StillMedia.displayImage(image.rgba, width: image.width, height: image.height)
        }
    }

    private func use() {
        guard let source, let renderer = studio.renderer,
              let primary = mode == .frame ? index : primary else { return }
        let indices = mode == .frame ? [index] : segmentSamples
        let mode = mode
        let facets = studio.facets.map(\.rawValue).sorted()
        let strength = studio.strength
        saving = true
        run({
            try await VideoReferenceCapture.prepare(source: source, indices: indices, renderer: renderer)
        }) { capture in
            guard studio.project?.id == project.id, let state = studio.coordinator else {
                throw ContractError.invalid("The project changed. Reopen the reference picker.")
            }
            _ = try capture.publish(in: state, project: project, primary: primary, facets: facets, strength: strength)
            try studio.refreshSavedReference()
            studio.status = mode == .frame ? "Selected exact video reference frame \(primary + 1)"
                                          : "Selected \(indices.count) reference frames. Offline match uses frame \(primary + 1)."
            dismiss()
        }
    }

    private func run<Value: Sendable>(_ operation: @escaping @Sendable () async throws -> Value,
                                      apply: @escaping (Value) throws -> Void) {
        work?.cancel()
        let id = UUID()
        runID = id
        issue = nil
        loading = true
        let background = Task.detached(priority: .userInitiated) { try await operation() }
        work = Task {
            do {
                let result = try await withTaskCancellationHandler {
                    try await background.value
                } onCancel: { background.cancel() }
                guard !Task.isCancelled, runID == id else { return }
                try apply(result)
            } catch {
                guard !Task.isCancelled, runID == id else { return }
                issue = error.localizedDescription
            }
            if runID == id {
                loading = false
                saving = false
            }
        }
    }

    private func stop() {
        runID = UUID()
        work?.cancel()
        work = nil
    }
}
