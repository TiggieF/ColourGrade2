import Accessibility
import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence

struct VideoWorkspaceSpokenContext: Equatable {
    let clipID: UUID
    let gradeID: UUID
    let message: String
}

@MainActor
struct VideoWorkspaceTransport {
    let video: VideoStudio
    let drawing: VideoMaskEditor

    var canNavigate: Bool { video.canUseSource && !drawing.hasDrawing }
    var canToggleMasks: Bool { canNavigate && !video.playing && video.operation == nil && !video.hasDraftControls }
    var drawingNotice: String? {
        if drawing.hasDrawing { return "Save or discard the mask drawing to change frames, play, or leave Masks." }
        if let draft = video.pendingDraft {
            guard video.activeDraft != nil else { return "Draft belongs to a different saved grade. Restore the original grade or discard." }
            return "Unsaved · frames \(draft.frames.lowerBound + 1)–\(draft.frames.upperBound)"
        }
        return nil
    }

    func seek(_ target: Int) {
        guard canNavigate else { return }
        video.seek(target)
    }

    func play() {
        guard canNavigate else { return }
        video.play()
    }

    func masksBinding(_ enabled: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { enabled.wrappedValue }, set: { showMasks in
            guard canToggleMasks else { return }
            enabled.wrappedValue = showMasks
            if showMasks {
                if video.previewMode == .split { video.previewMode = .result }
                video.setSourceInspection(false)
            }
        })
    }
}

extension VideoStudio {
    var workspaceClipName: String? {
        guard let asset = studio.asset, asset.mediaKind == .video,
              studio.clip?.sourceAssetID == asset.id else { return nil }
        return asset.name
    }

    var workspaceSpokenContext: VideoWorkspaceSpokenContext? {
        guard !playing, !hasDraftControls, !preparingPreview, !showingPreviousPreview,
              selectionMatches, source != nil, let name = workspaceClipName, let clip else { return nil }
        let savedGrade = studio.versions.first { $0.id == clip.workingGradeID }?.label ?? "Current grade"
        let message = "\(name). Frame \(sample + 1) of \(frameCount). " +
            "Source time \(currentTimeLabel). Saved grade \(savedGrade). Scope \(scope.rawValue)."
        return VideoWorkspaceSpokenContext(clipID: clip.id, gradeID: clip.workingGradeID, message: message)
    }
}

struct VideoWorkspace: View {
    let model: VideoStudio
    var showsInspector = true
    @State private var sceneMatch: SceneMatchSelection?
    @State private var maskMode = false
    @State private var resolveDraft = false
    @State private var section = ToolPage.match
    @Environment(WorkspaceUI.self) private var ui
    @AppStorage(Preference.experimental) private var experimental = false
    @AppStorage(Preference.technical) private var technical = false
    @AppStorage(Preference.toneCurveOpen) private var toneCurveOpen = false
    @AppStorage(Preference.splitToneOpen) private var splitToneOpen = false
    @State private var shadowHue = 210.0
    @State private var highlightHue = 40.0

    private var showScopes: Bool {
        get { ui.videoScopes }
        nonmutating set { ui.videoScopes = newValue }
    }

    private var pair: Bool {
        get { ui.videoPair }
        nonmutating set { ui.videoPair = newValue }
    }

    enum ViewerChoice: Hashable {
        case mode(VideoStudio.PreviewMode)
        case sideBySide
    }

    /// The viewer picker's choice: one of the preview modes, or the reference beside the result.
    private var viewerChoice: Binding<ViewerChoice> {
        let video = model
        return Binding(get: { pair && video.studio.referenceImage != nil ? .sideBySide : .mode(video.previewMode) },
                       set: { choice in
            switch choice {
            case .sideBySide:
                pair = true
                video.previewMode = .result
                video.setSourceInspection(false)
            case .mode(let mode):
                pair = false
                video.previewMode = mode
            }
        })
    }
    @State private var maskEditor = VideoMaskEditor()
    @State private var trackedEditor = VideoTrackedMaskEditor()

    private var localGradeMask: VideoLocalGradeMask? {
        guard model.canUseSource, maskMode, !maskEditor.hasDrawing, maskEditor.correction == nil else { return nil }
        if let revision = trackedEditor.selected {
            guard revision.bundle.reviewState == .approved else { return nil }
            return VideoLocalGradeMask(label: revision.label, manifestDigest: revision.manifestDigest,
                                       sourceRange: revision.sourceRange)
        }
        return maskEditor.selectedMask.flatMap(VideoLocalGradeMask.init)
    }

    #if THEMEGRADE_PROVIDER_UI
    let cloud: CloudSettingsModel

    #endif

    var body: some View {
        @Bindable var video = model
        let announcement = video.workspaceSpokenContext
        let transport = VideoWorkspaceTransport(video: video, drawing: maskEditor)
        VStack(spacing: 0) {
            HSplitView {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        // Side by Side is one of the views, as on photos (N13).
                        Picker("Video comparison", selection: viewerChoice) {
                            Text("Original").tag(ViewerChoice.mode(.original))
                            Text("Before / After").tag(ViewerChoice.mode(.split)).disabled(maskMode)
                            Text("Result").tag(ViewerChoice.mode(.result))
                            if video.studio.referenceImage != nil {
                                Text("Side by Side").tag(ViewerChoice.sideBySide)
                                    .disabled(maskMode || video.playing || !video.canUseSource)
                            }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                            .accessibilityLabel("Video comparison")
                        Spacer(minLength: 0)
                        Button { showScopes.toggle() } label: { Image(systemName: "chart.bar.xaxis") }
                            .buttonStyle(DeskButton(selected: showScopes)).disabled(video.playing)
                            .help("Show the colour readout while paused").accessibilityLabel("Colour readout")
                            .accessibilityValue(showScopes ? "Shown" : "Hidden")
                        Menu(video.inspectSourcePixels ? "100%" : "Fit") {
                            Button("Fit to Window") { video.setSourceInspection(false) }
                            Button("Actual Pixels (100%)") { video.setSourceInspection(true) }
                        }.menuStyle(.borderlessButton).fixedSize()
                            .disabled(!video.canUseSource || video.playing || maskMode || pair || video.reducesPreviewForMemoryPressure)
                    }.padding(.horizontal, 13).frame(height: 48)
                    ZStack {
                        Desk.canvas
                        if video.sourceNeedsRelink {
                            VStack(spacing: 12) {
                                Label("Video source unavailable", systemImage: "link.badge.plus")
                                locateOriginal.disabled(!video.canLocateOriginal)
                            }
                        } else if pair, let ref = video.studio.referenceImage, let result = video.image {
                            ReferenceComparison(reference: ref, result: result)
                        } else if let image = video.previewing {
                            if maskMode, let frame = video.manualMaskFrame,
                               !video.preparingPreview, !video.showingPreviousPreview, !video.playing,
                               !video.displayedSourcePixels {
                                VideoMaskPreview(image: image, frame: frame, editor: maskEditor,
                                                 overlay: maskEditor.hasDrawing || trackedEditor.selectedID == nil
                                                    ? maskEditor.overlay : trackedEditor.overlay(at: frame),
                                                 acceptsDrawing: video.readyForMaskDrawing && maskEditor.frame == frame
                                                    && (trackedEditor.selected == nil || maskEditor.correction != nil))
                            } else {
                                previewImage(image)
                            }
                        } else if !video.sourceNeedsRelink && video.canLocateOriginal {
                            locateOriginal
                        }
                        if video.preparingPreview || video.showingPreviousPreview {
                            Label(video.previewing == nil ? "Preparing preview…" : "Showing previous preview",
                                  systemImage: "clock")
                                .padding(8)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                .padding(12)
                                .allowsHitTesting(false)
                        }
                    }
                    if showScopes && !video.playing && !video.showingPreviousPreview && !video.preparingPreview,
                       let result = video.image, !video.sourceNeedsRelink {
                        ScopeStrip(image: result, reference: video.studio.referenceImage)
                    }
                    HStack(spacing: 10) {
                        Group {
                            Button { transport.seek(max(0, video.sample - 1)) } label: { Image(systemName: "backward.end") }
                                .accessibilityLabel("Previous presentation frame")
                            Button { transport.play() } label: { Image(systemName: video.playing ? "pause.fill" : "play.fill") }
                                .accessibilityLabel(video.playing ? "Pause" : "Play")
                            Button { transport.seek(min(video.frameCount - 1, video.sample + 1)) } label: { Image(systemName: "forward.end") }
                                .accessibilityLabel("Next presentation frame")
                            Slider(value: Binding(get: { Double(video.sample) }, set: { transport.seek(Int($0)) }),
                                   in: 0...Double(max(1, video.frameCount - 1)), step: 1)
                                .accessibilityLabel("Presentation frame")
                                .accessibilityValue(video.frameCount == 0 ? "No video loaded" :
                                    "Frame \(video.sample + 1) of \(video.frameCount), \(video.currentTimeLabel)")
                        }.disabled(!transport.canNavigate)
                        Text(video.currentTimeLabel).font(Desk.mono)
                        Toggle("Masks", isOn: transport.masksBinding($maskMode)).toggleStyle(.button)
                            .disabled(!transport.canToggleMasks)
                    }.padding(12).disabled(!video.canUseSource)
                    if let notice = transport.drawingNotice {
                        HStack {
                            Text(notice).font(.caption).foregroundStyle(Desk.muted)
                            Spacer()
                            if let draft = video.activeDraft {
                                if !draft.frames.contains(video.sample) {
                                    Button("Return") { transport.seek(draft.anchor) }
                                }
                                Button("Save") { video.applyGrade() }
                            }
                            if video.hasDraftControls { Button("Discard") { video.discardControlDraft() } }
                        }.padding(.horizontal, 12).padding(.bottom, 8)
                    }
                    if video.previewMode == .split && !maskMode {
                        HStack {
                            Text("Original").font(.caption)
                            Slider(value: $video.comparisonPosition, in: 0...1, step: 0.05)
                                .accessibilityLabel("Before and after divider")
                                .accessibilityValue("\(Int((video.comparisonPosition * 100).rounded())) percent original")
                                .frame(maxWidth: 220)
                                .disabled(video.previewComparison == nil || !video.canUseSource)
                            Text("Result").font(.caption)
                        }.padding(.horizontal, 12).padding(.bottom, 8)
                    }
                    if let source = video.source, video.selectionMatches {
                        HStack {
                            if let image = video.previewing {
                                let scaled = image.width != source.orientedWidth || image.height != source.orientedHeight
                                Text("\(scaled ? "Proxy" : "Source") · \(image.width) × \(image.height)")
                                    .font(.caption).foregroundStyle(Desk.muted)
                            }
                            if video.reducesPreviewForMemoryPressure {
                                Text("Reduced preview · memory pressure")
                                    .font(.caption).foregroundStyle(Desk.muted)
                            }
                            Spacer()
                        }.padding(.horizontal, 12).padding(.bottom, 8)
                    }
                    if video.frameCount > 0 { timeline }
                }.frame(minWidth: 414)
                inspector
                    .frame(minWidth: showsInspector ? 305 : 0, idealWidth: showsInspector ? 332 : 0,
                           maxWidth: showsInspector ? 362 : 0)
                    .clipped().accessibilityHidden(!showsInspector)
                    .disabled(video.source == nil || !video.selectionMatches || !showsInspector)
            }
            Divider()
            HStack {
                if video.operation != nil || video.studio.isRelinkingCurrentSource { WorkspaceActivityIndicator() }
                Text(video.studio.isRelinkingCurrentSource ? "Verifying original…" : video.status).foregroundStyle(Desk.muted)
                Spacer()
                if video.operation != nil { Button("Cancel") { video.cancel() } }
                if technical && !video.diagnostics.isEmpty { Text(video.diagnostics).monospacedDigit() }
                if video.frameCount > 0 {
                    Text("Frame \(video.sample + 1) of \(video.frameCount)").monospacedDigit().foregroundStyle(Desk.muted)
                }
            }.font(.caption).padding(.vertical, 8).padding(.horizontal, 14).background(Desk.panel)
        }
        .task(id: announcement) {
            guard let announcement else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            AccessibilityNotification.Announcement(announcement.message).post()
        }
        .task(id: maskMode && !video.playing ? video.manualMaskFrame : nil) {
            guard !(video.sourceNeedsRelink && video.selectionMatches) else { return }
            maskEditor.load(maskMode && !video.playing ? video.manualMaskFrame : nil, from: video)
            if maskMode && !video.playing { trackedEditor.load(in: video) }
        }
        .onChange(of: maskEditor.hasDrawing, initial: true) { video.drawingMask = maskEditor.hasDrawing }
        .onChange(of: video.activeDraft?.clipID, initial: true) {
            if video.activeDraft != nil { maskMode = false; section = .adjust }
        }
        .onChange(of: maskMode) {
            if maskMode { pair = false; section = .protect; trackedEditor.load(in: video, force: true) }
        }
        .onChange(of: video.studio.primaryReference?.id) {
            pair = video.studio.referenceImage != nil && !maskMode && !video.playing
            if pair { video.previewMode = .result; video.setSourceInspection(false) }
        }
        .onChange(of: video.playing) { if video.playing { pair = false } }
        .onChange(of: video.clip?.id) { pair = false }
        .alert("Finish the previous adjustment before editing a different range", isPresented: $resolveDraft) {
            Button("Save") { video.applyGrade() }
            Button("Discard", role: .destructive) { video.discardControlDraft() }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $sceneMatch) { selection in
            SceneMatchSheet(selection: selection, confirm: video.matchSceneExposure)
        }
    }

    private var inspector: some View {
        @Bindable var video = model
        let transport = VideoWorkspaceTransport(video: video, drawing: maskEditor)
        return VStack(spacing: 0) {
            ToolTabs(selection: Binding(get: { section }, set: { page in
                if page == .protect && !maskMode {
                    video.stop()
                    transport.masksBinding($maskMode).wrappedValue = true
                }
                section = page
            }), video: true)
            .disabled(maskEditor.hasDrawing || video.hasDraftControls)
            Divider()
            UngradedFootageNotice(video: video)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Color.clear.frame(height: 0).id("top")
                        if section == .match {
                            ReferenceControls(studio: video.studio, targetScope: "Current shot", video: video)
                                .disabled(video.hasDraftControls || video.operation != nil)
                            VideoStyleSection(video: video)
                        }
                        // Keep review and direction drafts alive when inspecting another tab.
                        VStack(alignment: .leading, spacing: 14) {
                            VideoOfflineControls(video: video, reviewedMask: localGradeMask)
                            ReferenceOptions(studio: video.studio)
                                .disabled(video.hasDraftControls || video.operation != nil)
                            if experimental || video.recipe?.globalKeyframes.isEmpty == false {
                                VideoLightingControls(video: video, reviewedMask: localGradeMask, openTracking: {
                                    video.stop()
                                    section = .protect
                                    transport.masksBinding($maskMode).wrappedValue = true
                                })
                            }
                            #if THEMEGRADE_PROVIDER_UI
                            VideoDirectionControls(video: video, cloud: cloud, region: localGradeMask)
                            #endif
                        }
                        .frame(height: section == .match ? nil : 0, alignment: .top).clipped()
                        .opacity(section == .match ? 1 : 0)
                        .accessibilityHidden(section != .match)
                        .disabled(section != .match || video.hasDraftControls)
                        if section == .adjust { adjustControls }
                        if section == .protect { protectionControls }
                        if section == .shots { shotControls }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 16)
                }.onChange(of: section) { proxy.scrollTo("top", anchor: .top) }
            }
        }.background(Desk.panel)
    }

    @ViewBuilder private var protectionControls: some View {
        let video = model
        HStack {
            DeskHeader("Protect colours", "shield")
            Spacer()
            HelpLink(.protect)
        }
        DeskHint("Draw around skin, a logo or another detail. Save and approve the mask, then pin its colours. Review the tracking before protecting a moving subject.")
        if maskMode {
            if trackedEditor.selected == nil || maskEditor.correction != nil {
                VideoMaskControls(editor: maskEditor, tracked: trackedEditor, video: video).disabled(!video.canUseSource)
            }
            VideoTrackedMaskControls(editor: trackedEditor, drawing: maskEditor, video: video).disabled(!video.canUseSource)
        } else {
            DeskHint("Pause playback and turn on Masks under the viewer to start drawing.")
        }
        VideoAppearanceLockControls(video: video, mask: localGradeMask)
        VideoLocalGradeControls(video: video, mask: localGradeMask)
        if localGradeMask != nil {
            Button("Match this mask to a reference…") { section = .match }.buttonStyle(DeskButton())
        }
    }

    @ViewBuilder private var adjustControls: some View {
        @Bindable var video = model
        HStack {
            DeskHeader("Adjustments", "slider.horizontal.3")
            Spacer()
            HelpLink(.video)
        }
        OriginalColourControls(video: video)
        DeskHint("Choose what the change covers: this shot, the whole clip or a range.")
        Picker("Adjustment scope", selection: $video.scope) {
            ForEach(VideoStudio.VideoEditScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().disabled(video.hasDraftControls)
        if video.hasDraftControls && video.activeDraft?.frames.contains(video.sample) != true {
            if video.activeDraft != nil {
                Button("Adjust a different range…") { resolveDraft = true }.buttonStyle(DeskButton())
            }
        } else {
            adjustmentSliders
        }
        if !video.cuts.isEmpty {
            Button("Match Exposure Across Shots…") { sceneMatch = video.prepareSceneMatch() }
                .disabled(!video.canUseSource || video.operation != nil || video.hasDraftControls)
        }
    }

    private func previewShape(_ video: VideoStudio, _ change: (inout VideoStudio.ClipShape) -> Void) {
        var shape = video.shapePreview ?? video.shape
        change(&shape)
        video.shapePreview = shape
        video.seek(video.sample)
    }

    @ViewBuilder private var adjustmentSliders: some View {
        let video = model
        // The same controls as photos (N13), and the same habit (N26): letting go saves a version for the chosen range.
        AdjustmentSlider(label: "Exposure", value: video.exposure, scale: .exposure,
                         set: { video.previewDraft(exposure: $0) }, commit: { _ = video.applyGrade() })
        AdjustmentSlider(label: "Warmth", value: video.warmth, scale: .warmth, track: .warmth,
                         set: { video.previewDraft(warmth: $0) }, commit: { _ = video.applyGrade() })
        AdjustmentSlider(label: "Tint", value: video.tint, scale: .tint, track: .tint,
                         set: { video.previewDraft(tint: $0) }, commit: { _ = video.applyGrade() })
        AdjustmentSlider(label: "Contrast", value: video.contrast, scale: .contrast,
                         set: { video.previewDraft(contrast: $0) }, commit: { _ = video.applyGrade() })
        AdjustmentSlider(label: "Saturation", value: video.saturation, scale: .saturation,
                         set: { video.previewDraft(saturation: $0) }, commit: { _ = video.applyGrade() })
        if video.hasDraftControls {
            // Only a change brought back after the app stopped waits here; a slider saves when you let go.
            DeskHint("This change wasn’t saved before ThemeGrade closed.")
            HStack {
                Button("Save Adjustment") { video.applyGrade() }.buttonStyle(DeskButton(primary: true))
                    .help("Save this change as a new version (⌘S)")
                Button("Discard Changes") { video.discardControlDraft() }
            }
        }
        let busy = !video.canUseSource || video.operation != nil || video.hasDraftControls
        // The curve and split tone shape the whole clip, so a shot or range change above keeps its own light.
        DisclosureGroup("Tone Curve", isExpanded: $toneCurveOpen) {
            CurveEditor(curve: video.shape.curve,
                        set: { curve in previewShape(video) { $0.curve = curve } },
                        commit: { video.studio.keepVideoShape(video, label: "Tone Curve") })
                .padding(.top, 6)
            Button("Reset Curve") {
                previewShape(video) { $0.curve = OpsV1.identity.curve }
                video.studio.keepVideoShape(video, label: "Tone Curve")
            }.disabled(video.shape.curve == OpsV1.identity.curve)
        }.disabled(busy)
        DisclosureGroup("Split Tone", isExpanded: $splitToneOpen) {
            VStack(alignment: .leading, spacing: 12) {
                SplitToneControls(title: "Shadows", offsets: video.shape.shadowRGB, lastHue: $shadowHue,
                                  set: { offsets in previewShape(video) { $0.shadowRGB = offsets } },
                                  commit: { video.studio.keepVideoShape(video, label: "Split Tone") })
                SplitToneControls(title: "Highlights", offsets: video.shape.highlightRGB, lastHue: $highlightHue,
                                  set: { offsets in previewShape(video) { $0.highlightRGB = offsets } },
                                  commit: { video.studio.keepVideoShape(video, label: "Split Tone") })
            }.padding(.top, 6)
        }.disabled(busy)
        HStack {
            Button("Apply a LUT File…") { video.studio.importLUT(video: video) }
                .help("Apply a .cube 3D LUT made for Rec. 709 video to this clip")
            if video.recipe?.globalLUT != nil { Button("Remove LUT") { video.studio.removeLUT(video: video) } }
        }.disabled(busy)
        if let lookup = video.recipe?.globalLUT {
            AdjustmentSlider(label: "LUT Strength", value: video.lutStrengthPreview ?? lookup.strength, scale: .lutStrength,
                             set: { video.lutStrengthPreview = $0; video.seek(video.sample) },
                             commit: { video.studio.keepVideoLUTStrength(video) })
                .disabled(busy)
        }
    }

    @ViewBuilder private var shotControls: some View {
        @Bindable var video = model
        DeskHeader("Shots and range", "film")
        DeskHint("Detect Shots finds the cuts in this clip; Add Cut Here marks one by hand. Set In and Set Out limit a This Clip change to a range.")
        HStack {
            Button("Detect Shots") { video.analyze() }
                .disabled(!video.canUseSource || video.operation != nil || video.reducesPreviewForMemoryPressure)
            Button(video.cuts.contains(video.sample) ? "Remove Cut Here" : "Add Cut Here") { video.setCut() }
                .disabled(video.sample == 0)
        }
        HStack {
            Button("Set In") { video.setRangeStart() }
            Button("Set Out") { video.setRangeEnd() }
        }
        if video.frameCount > 0 {
            Text("Frames \(video.rangeStart + 1)–\(video.rangeEnd ?? video.frameCount)").font(Desk.mono)
        }
        Button("Use This Clip Again") { video.duplicateOccurrence() }.disabled(video.operation != nil)
            .help("Add this clip to the project a second time")
        DeskHint("Adds the same clip to the project again, so it can have a second grade. The file isn’t copied.")
        Divider()
        DeskHeader("Export options", "square.and.arrow.up")
        if video.source?.audio == nil {
            Text("No source audio").font(.caption).foregroundStyle(Desk.muted)
        } else {
            Toggle("Preserve source audio", isOn: $video.preserveAudio)
        }
        Toggle("Review copy at a steady 24 fps", isOn: $video.reviewCFR)
        if video.reviewCFR { Text("The review copy may repeat or drop frames to keep 24 fps.").font(.caption).foregroundStyle(Desk.muted) }
        VideoExportRecoveryView(video: video)
    }

    private var locateOriginal: some View {
        Button("Locate Original…") {
            model.studio.relink { model.reopenSelected() }
        }.buttonStyle(.borderedProminent).disabled(model.studio.linkingExternalOriginal)
    }

    @ViewBuilder
    private func previewImage(_ image: CGImage) -> some View {
        let preview = StillPreview(image: image, sourcePixels: model.displayedSourcePixels,
                                   comparison: maskMode ? nil : model.previewComparison)
        if model.displayedSourcePixels {
            ScrollView([.horizontal, .vertical]) {
                preview
            }.defaultScrollAnchor(.center)
        } else {
            preview
        }
    }

    private var timeline: some View {
        GeometryReader { layout in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                if let draft = model.activeDraft {
                    let scale = layout.size.width / CGFloat(model.frameCount)
                    Rectangle().fill(Desk.accent.opacity(0.32))
                        .frame(width: scale * CGFloat(draft.frames.count))
                        .offset(x: scale * CGFloat(draft.frames.lowerBound))
                }
                if maskMode, let revision = trackedEditor.selected {
                    let scale = layout.size.width / CGFloat(model.frameCount)
                    Rectangle().fill(Color.accentColor.opacity(0.24))
                        .frame(width: scale * CGFloat(revision.frameRange.count))
                        .offset(x: scale * CGFloat(revision.frameRange.lowerBound))
                    ForEach(revision.reviewSpans) { span in
                        Rectangle().fill(.orange.opacity(0.8))
                            .frame(width: max(2, scale * CGFloat(span.frames.count)))
                            .offset(x: scale * CGFloat(span.frames.lowerBound))
                    }
                }
                ForEach(model.cuts.sorted(), id: \.self) { cut in
                    Rectangle().fill(.secondary).frame(width: 2)
                        .offset(x: layout.size.width * CGFloat(cut) / CGFloat(model.frameCount))
                }
                Rectangle().fill(Color.accentColor).frame(width: 2)
                    .offset(x: layout.size.width * CGFloat(model.sample) / CGFloat(model.frameCount))
            }
        }.frame(height: 18).padding(.horizontal, 12).padding(.bottom, 10)
            .accessibilityLabel("Shot map, \(model.cuts.count) boundaries, \(maskMode ? trackedEditor.selected?.reviewSpans.count ?? 0 : 0) mask review markers")
    }
}
