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
            DeskCaption("How matching works")
            step("rectangle.on.rectangle", "Choose a reference", "Pick a photo or a video frame with the colours you want.")
            step("wand.and.stars", "Match to the reference", "Set the strength, then choose Match to Reference.")
            step("slider.horizontal.3", "Fine-tune", "Adjust exposure, warmth and contrast by hand if you need to.")
            step("shield", "Protect what matters", "Keep skin, logos or other areas exactly as they are.")
            step("square.and.arrow.up", "Export", "Save the finished photo, video or a LUT.")
        }.padding(.top, 4)
    }

    private func step(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Desk.accent).frame(width: 22, height: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                DeskHint(subtitle)
            }
        }.accessibilityElement(children: .combine)
    }
}

/// The reference set, match strength and the caller's match buttons.
struct ReferenceControls<Actions: View>: View {
    @Bindable var studio: Studio
    let targetScope: String
    var video: VideoStudio?
    let actions: Actions
    @State private var pickerProject: ProjectRecord?
    @State private var appendFrame = false

    init(studio: Studio, targetScope: String, video: VideoStudio? = nil, @ViewBuilder actions: () -> Actions) {
        self.studio = studio
        self.targetScope = targetScope
        self.video = video
        self.actions = actions()
    }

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
                        Button("Replace All with Video Frame…") { chooseVideo(appending: false) }
                        Divider()
                        if studio.selectedReferences.count > 1 {
                            Button("Remove Selected") { studio.removeSelectedReference() }
                        }
                        Button("Remove All") { studio.removeReference() }
                    } label: { Label("Change", systemImage: "photo.stack") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("Change references")
                }
                HelpLink(.match)
            }
            if studio.hasLocalContrast {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Local contrast applied", systemImage: "circle.lefthalf.filled").font(.headline)
                    DeskHint("Remove it to change what is matched. The colour table, strength and protected areas stay.")
                    Button("Remove local contrast") { studio.removeLocalContrast(video: video) }
                        .buttonStyle(DeskButton())
                        .disabled(!studio.canRemoveLocalContrast(video: video))
                        .help("Keep the colour table. Undo restores local contrast.")
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Desk.raised, in: RoundedRectangle(cornerRadius: 8))
            }
            if let primary = studio.primaryReference, let picture = studio.referenceImage {
                // Up to six references, three to a row (N26).
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(72), spacing: 7, alignment: .leading), count: 3),
                          alignment: .leading, spacing: 7) {
                    ForEach(studio.selectedReferences) { item in
                        ReferenceTile(studio: studio, reference: item, selectedImage: primary.id == item.id ? picture : nil)
                    }
                    if studio.selectedReferences.count < ProjectCoordinator.referenceLimit {
                        Menu {
                            Button("Add Photo…") { studio.pickStill(asReference: true, appendReference: true) }
                            Button("Add Video Frame…") { chooseVideo(appending: true) }
                        } label: { Image(systemName: "plus.circle").font(.title3) }
                            .menuStyle(.borderlessButton).fixedSize()
                            .accessibilityLabel("Add reference")
                            .help("Add another reference (up to six)")
                            .frame(width: 72, height: 54)
                    }
                }
                DeskHint(studio.selectedReferences.count > 1
                         ? "Matching the highlighted reference. Click another to switch. References stay with this project, so every photo and clip in it can use them."
                         : "This reference stays with the project, so every photo and clip you add can be matched to it.")
                let strength = studio.shownStrength.formatted(.percent.precision(.fractionLength(0)))
                HStack {
                    Text("Strength").fontWeight(.medium)
                    Spacer()
                    Text(strength).font(Desk.mono).foregroundStyle(Desk.accent)
                }
                Slider(value: Binding(get: { studio.shownStrength }, set: { studio.setMatchStrength($0) }), in: 0...1,
                       onEditingChanged: { editing in if !editing { studio.finishStrengthChange() } })
                    .accessibilityLabel("Match strength").accessibilityValue(strength)
                HStack(spacing: 5) {
                    ForEach(MatchIntensity.allCases) { intensity in
                        let selected = studio.shownStrength == intensity.strength
                        Button { studio.selectIntensity(intensity) } label: {
                            Text(intensity.rawValue).frame(maxWidth: .infinity)
                        }.buttonStyle(DeskButton(selected: selected))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .help("Set match strength to \(intensity.strength.formatted(.percent))")
                    }
                }
                actions
            } else {
                VStack(spacing: 13) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28, weight: .light))
                        .foregroundStyle(Desk.accent)
                    Text("Choose the look to match").font(.callout.weight(.medium))
                    HStack(spacing: 8) {
                        Button { studio.pickStill(asReference: true) } label: { Label("Photo…", systemImage: "photo") }
                            .buttonStyle(DeskButton(primary: true))
                        Button { chooseVideo(appending: false) } label: { Label("Video Frame…", systemImage: "film") }
                            .buttonStyle(DeskButton())
                    }
                }
                .padding(.vertical, 22).frame(maxWidth: .infinity)
                .background(Desk.raised, in: RoundedRectangle(cornerRadius: 8))
                .disabled(studio.project == nil)
                DeskHint("Pick a photo or a video frame with the colours and lighting you want. ThemeGrade matches your \(targetScope.lowercased()) to it.")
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
}

extension ReferenceControls where Actions == EmptyView {
    init(studio: Studio, targetScope: String, video: VideoStudio? = nil) {
        self.init(studio: studio, targetScope: targetScope, video: video) { EmptyView() }
    }
}

/// Less common match settings, closed by default.
struct ReferenceOptions<Extra: View>: View {
    @Bindable var studio: Studio
    let extra: Extra
    @State private var showingInputs = false
    @AppStorage("referenceOptionsExpanded") private var expanded = false
    @AppStorage(Preference.experimental) private var experimental = false

    init(studio: Studio, @ViewBuilder extra: () -> Extra) {
        self.studio = studio
        self.extra = extra()
    }

    var body: some View {
        if let primary = studio.primaryReference {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    DeskCaption("What to match")
                    HStack(spacing: 5) {
                        preset("Full look", [.palette, .contrast, .saturation, .exposure, .shadowDepth, .highlightSoftness])
                        preset("Colour", [.palette, .saturation])
                        preset("Tone", [.exposure, .contrast, .shadowDepth, .highlightSoftness])
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                        ForEach(ReferenceFacet.allCases.filter { $0 != .shadowColour }) { facet in facetToggle(facet) }
                    }
                    if experimental || studio.facets.contains(.shadowColour) { facetToggle(.shadowColour) }
                    DeskHint("Unticked items stay as they are. Colour changes can still shift brightness a little.")
                    if let asset = studio.asset, let state = studio.coordinator {
                        Button { showingInputs = true } label: {
                            Label("Check Reference Details…", systemImage: "info.circle")
                        }.buttonStyle(DeskButton())
                            .help("See the exact files, colour settings and frame used for matching")
                            .sheet(isPresented: $showingInputs) {
                                MatchInputSheet(library: state, source: asset, reference: primary)
                                    .id([asset.id, primary.id])
                            }
                    }
                    extra
                }.padding(.top, 10)
            } label: {
                Text("More options").font(.system(size: 13, weight: .semibold))
            }
            .disabled(studio.isBusy)
        }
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

extension ReferenceOptions where Extra == EmptyView {
    init(studio: Studio) { self.init(studio: studio) { EmptyView() } }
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
            Text("Frame \(index + 1) of \(count) · \(time.secondsLabel)").font(.caption)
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
                        .font(.caption).foregroundStyle(Desk.muted)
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

extension RationalTime {
    /// "1.042 s" instead of the exact fraction, which only tools need.
    var secondsLabel: String {
        guard timescale > 0 else { return "0 s" }
        return (Double(ticks) / Double(timescale)).formatted(.number.precision(.fractionLength(3))) + " s"
    }
}
