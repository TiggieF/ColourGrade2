import AppKit
import Foundation
import ImageIO
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

struct MatchGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            DeskCaption("Reference workflow")
            step("rectangle.on.rectangle", "Choose a reference", "Use a photo or pick a frame from a video.")
            step("shield", "Protect key colours", "Mark skin, a logo or another area to keep its saved appearance.")
            step("slider.horizontal.3", "Choose what to match", "Set the strength and choose which colours and tones to borrow.")
            step("rectangle.split.2x1", "Review the result", "Compare the proposed look with your reference before applying it.")
        }.padding(.top, 4)
    }

    private func step(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Desk.accent).frame(width: 22, height: 18)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(subtitle).font(.callout).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ReferenceControls: View {
    @Bindable var studio: Studio
    let targetScope: String
    var video: VideoStudio? = nil
    @State private var pickerProject: ProjectRecord?
    @State private var appendFrame = false
    @State private var showingInputs = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskHeader("Reference", "rectangle.on.rectangle")
                Spacer()
                if studio.reference != nil {
                    Menu {
                        Button("Add Photo…") { studio.pickStill(asReference: true, appendReference: true) }
                            .disabled(studio.selectedReferences.count >= 3)
                        Button("Add Video Frame…") { chooseVideo(appending: true) }
                            .disabled(studio.selectedReferences.count >= 3)
                        Divider()
                        Button("Replace All with Photo…") { studio.pickStill(asReference: true) }
                        Button("Replace All with Video…") { chooseVideo(appending: false) }
                        Divider()
                        if studio.selectedReferences.count > 1 {
                            Button("Remove Selected") { studio.removeSelectedReference() }
                        }
                        Button("Clear All") { studio.removeReference() }
                    } label: { Label("Edit set", systemImage: "photo.stack") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
            }
            if studio.hasLocalContrast {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Local contrast applied", systemImage: "circle.lefthalf.filled").font(.headline)
                    Text("Remove it to use selective matching. This keeps the colour table, strength and protected areas.")
                        .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Remove local contrast") { studio.removeLocalContrast(video: video) }
                        .buttonStyle(DeskButton())
                        .disabled(!studio.canRemoveLocalContrast(video: video))
                        .help("Keep the colour table. Undo restores local contrast.")
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Desk.raised, in: RoundedRectangle(cornerRadius: 8))
            }
            if let primary = studio.primaryReference, let picture = studio.referenceImage {
                HStack(spacing: 7) {
                    ForEach(studio.selectedReferences) { item in
                        ReferenceTile(studio: studio, reference: item, selectedImage: primary.id == item.id ? picture : nil)
                    }
                    if studio.selectedReferences.count < 3 {
                        Menu {
                            Button("Add Photo…") { studio.pickStill(asReference: true, appendReference: true) }
                            Button("Add Video Frame…") { chooseVideo(appending: true) }
                        } label: { Image(systemName: "plus.circle").font(.title3) }
                            .menuStyle(.borderlessButton).fixedSize()
                            .accessibilityLabel("Add reference")
                    }
                    Spacer(minLength: 0)
                }
                let selected = primary.sampleIndex.map { "Frame \($0 + 1)" } ?? "Photo"
                Text("\(selected) → \(targetScope) · \(studio.selectedReferences.count) of 3 saved")
                    .font(.caption).foregroundStyle(Desk.muted)
                Text("Select a thumbnail to compare. Offline matching uses only the selected reference. Each keeps its own settings.")
                    .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
                if let asset = studio.asset, let state = studio.coordinator {
                    Button { showingInputs = true } label: {
                        Label("Inspect Match Inputs…", systemImage: "info.circle")
                    }.buttonStyle(DeskButton())
                        .sheet(isPresented: $showingInputs) {
                            MatchInputSheet(library: state, source: asset, reference: primary)
                                .id([asset.id, primary.id])
                        }
                }
                Divider()
                CalibrateLookButton(studio: studio, video: video)
                Divider()
                DeskCaption("Selective match")
                let strength = studio.strength.formatted(.percent.precision(.fractionLength(0)))
                HStack {
                    Text("Match strength").fontWeight(.medium)
                    Spacer()
                    Text(strength).font(Desk.mono).foregroundStyle(Desk.accent)
                }
                Slider(value: $studio.strength, in: 0...1, onEditingChanged: { editing in
                    if !editing { studio.perform { _ in try studio.saveReferenceOptions() } }
                }).accessibilityLabel("Reference strength").accessibilityValue(strength)
                HStack(spacing: 5) {
                    ForEach(MatchIntensity.allCases) { intensity in
                        let selected = studio.strength == intensity.strength
                        Button { studio.selectIntensity(intensity) } label: {
                            Text(intensity.rawValue).frame(maxWidth: .infinity)
                        }.buttonStyle(DeskButton(selected: selected))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .help("Set match strength to \(intensity.strength.formatted(.percent))")
                    }
                }
                HStack(spacing: 5) {
                    preset("Full look", [.palette, .contrast, .saturation, .exposure, .shadowDepth, .highlightSoftness])
                    preset("Colour", [.palette, .saturation])
                    preset("Tone", [.exposure, .contrast, .shadowDepth, .highlightSoftness])
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                    ForEach(ReferenceFacet.allCases.filter { $0 != .shadowColour }) { facet in facetToggle(facet) }
                }
                facetToggle(.shadowColour)
                Text("Unselected controls stay fixed. Colour shifts can still change perceived brightness and contrast.")
                    .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 13) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28, weight: .light))
                        .foregroundStyle(Desk.accent)
                    Text("Choose the look to match").font(.callout.weight(.medium))
                    HStack(spacing: 8) {
                        Button { studio.pickStill(asReference: true) } label: { Label("Photo…", systemImage: "photo") }
                            .buttonStyle(DeskButton(primary: true))
                        Button { chooseVideo(appending: false) } label: { Label("Video…", systemImage: "film") }
                            .buttonStyle(DeskButton())
                    }
                }
                .padding(.vertical, 22).frame(maxWidth: .infinity)
                .background(Desk.raised, in: RoundedRectangle(cornerRadius: 8))
                .disabled(studio.project == nil)
                Text("Pick a photo or a frame with the colour and lighting you want. You can match the full scene or two selected areas.")
                    .font(.callout).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            }
        }.disabled(studio.isBusy)
        .sheet(item: $pickerProject) { project in
            VideoReferencePicker(studio: studio, project: project, appending: appendFrame)
        }
    }

    private func chooseVideo(appending: Bool) {
        appendFrame = appending
        pickerProject = studio.project
    }

    private func facetToggle(_ facet: ReferenceFacet) -> some View {
        Toggle(facet.title, isOn: Binding(get: { studio.facets.contains(facet) },
                                         set: { _ in studio.toggleFacet(facet) }))
            .toggleStyle(DeskToggle()).disabled(studio.facets == [facet])
    }

    private func preset(_ title: String, _ facets: Set<ReferenceFacet>) -> some View {
        Button {
            guard studio.facets != facets else { return }
            studio.facets = facets
            studio.perform { _ in try studio.saveReferenceOptions() }
        } label: { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(DeskButton(selected: studio.facets == facets))
            .accessibilityAddTraits(studio.facets == facets ? .isSelected : [])
    }
}

private struct ReferenceTile: View {
    let studio: Studio
    let reference: SelectedReferenceRecord
    let selectedImage: CGImage?
    @State private var thumbnail: CGImage?

    var body: some View {
        let selected = selectedImage != nil
        let name = reference.sampleIndex.map { "Video frame \($0 + 1)" } ?? "Photo"
        Button { studio.selectReference(reference.id) } label: {
            ZStack(alignment: .topTrailing) {
                Desk.canvas
                if let image = selectedImage ?? thumbnail {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if selected {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.black, Desk.accent).padding(4)
                }
            }.frame(width: 72, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Desk.accent : Desk.rule, lineWidth: 2))
        }.buttonStyle(.plain)
            .accessibilityLabel("\(name), \(reference.strength.formatted(.percent)) strength")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(selected ? "Matching \(name)" : "Use \(name) for matching")
            .task(id: selected) {
                guard !selected, thumbnail == nil,
                      let data = try? studio.coordinator?.artifact(digest: reference.imageDigest) else { return }
                let image = await Task.detached(priority: .utility) { () -> CGImage? in
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 160
                    ] as CFDictionary)
                }.value
                if !Task.isCancelled { thumbnail = image }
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
    let appending: Bool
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
                if !appending {
                    Picker("Reference selection", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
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
            let retained = try appending ? studio.savedReferenceInputs(project: project, state: state) : []
            _ = try capture.publish(in: state, project: project, primary: primary, facets: facets, strength: strength,
                                    retaining: retained)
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
