import Accessibility
import SwiftUI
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
    var canToggleMasks: Bool { canNavigate && !video.playing && video.operation == nil }
    var drawingNotice: String? {
        drawing.hasDrawing ? "Save or discard the mask drawing to change frames, play, or leave Masks." : nil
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
    @State private var sceneMatch: SceneMatchSelection?
    @State private var maskMode = false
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
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Video Grading").font(.headline)
                    Text(video.workspaceClipName ?? "SDR Rec.709").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if video.source != nil && video.selectionMatches {
                    Button("Detect Shots") { video.analyze() }
                        .disabled(!video.canUseSource || video.operation != nil || video.reducesPreviewForMemoryPressure)
                }
            }.padding(14)
            if video.sourceNeedsRelink {
                HStack {
                    Label("Video source unavailable. Locate the original to resume preview and export.",
                          systemImage: "exclamationmark.triangle")
                    Spacer()
                    locateOriginal.disabled(!video.canLocateOriginal)
                }.padding(.horizontal, 14).padding(.bottom, 10)
            }
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    ZStack {
                        Color.black
                        if let image = video.previewing {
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
                    HStack {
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
                        Text(video.currentTimeLabel).monospacedDigit()
                        Picker("Video comparison", selection: $video.previewMode) {
                            Text("Original").tag(VideoStudio.PreviewMode.original)
                            Text("Split").tag(VideoStudio.PreviewMode.split).disabled(maskMode)
                            Text("Result").tag(VideoStudio.PreviewMode.result)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                            .accessibilityLabel("Video comparison")
                        Toggle("Masks", isOn: transport.masksBinding($maskMode)).toggleStyle(.button)
                            .disabled(!transport.canToggleMasks)
                    }.padding(12).disabled(!video.canUseSource)
                    if let notice = transport.drawingNotice {
                        Text(notice).font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 8)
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
                            Picker("Preview zoom", selection: Binding(
                                get: { video.inspectSourcePixels }, set: { video.setSourceInspection($0) }
                            )) {
                                Text("Fit").tag(false)
                                Text("100%").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .fixedSize()
                            .disabled(!video.canUseSource || video.playing || maskMode || video.reducesPreviewForMemoryPressure)
                            if let image = video.previewing {
                                let scaled = image.width != source.orientedWidth || image.height != source.orientedHeight
                                Text("\(scaled ? "Proxy" : "Source") · \(image.width) × \(image.height)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if video.reducesPreviewForMemoryPressure {
                                Text("Reduced preview · memory pressure")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.padding(.horizontal, 12).padding(.bottom, 8)
                    }
                    if video.frameCount > 0 { timeline }
                }.frame(minWidth: 460)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if maskMode {
                            Group {
                                VideoTrackedMaskControls(editor: trackedEditor, drawing: maskEditor, video: video)
                                if trackedEditor.selected == nil || maskEditor.correction != nil {
                                    VideoMaskControls(editor: maskEditor, tracked: trackedEditor, video: video)
                                }
                            }.disabled(!video.canUseSource)
                            Divider()
                        }
                        if maskMode || video.recipe?.localLayers.isEmpty == false {
                            VideoLocalGradeControls(video: video, mask: localGradeMask)
                        }
                        if maskMode || video.recipe?.appearanceLocks.isEmpty == false {
                            VideoAppearanceLockControls(video: video, mask: localGradeMask)
                        }
                        Picker("Adjustment scope", selection: $video.scope) {
                            ForEach(VideoStudio.VideoEditScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        LabeledContent("Exposure", value: video.exposure.formatted(.number.precision(.fractionLength(2))) + " EV")
                        Slider(value: Binding(get: { video.exposure }, set: { video.previewDraft(exposure: $0) }),
                               in: -4...4).accessibilityLabel("Video exposure")
                        LabeledContent("Saturation", value: video.saturation.formatted(.number.precision(.fractionLength(2))))
                        Slider(value: Binding(get: { video.saturation }, set: { video.previewDraft(saturation: $0) }),
                               in: 0...2).accessibilityLabel("Video saturation")
                        Button("Save Scoped Grade") { video.applyGrade() }.buttonStyle(.borderedProminent)
                        if video.hasDraftControls {
                            Text("Unsaved adjustments").font(.caption).foregroundStyle(.secondary)
                            Button("Discard Draft") { video.seek(video.sample) }
                        }
                        if !video.cuts.isEmpty {
                            Button("Match Exposure Across Shots…") { sceneMatch = video.prepareSceneMatch() }
                                .disabled(!video.canUseSource || video.operation != nil)
                        }
                        Divider()
                        Button(video.cuts.contains(video.sample) ? "Remove Cut Here" : "Add Cut Here") { video.setCut() }
                            .disabled(video.sample == 0)
                        HStack {
                            Button("Set In") { video.setRangeStart() }
                            Button("Set Out") { video.setRangeEnd() }
                        }
                        if video.frameCount > 0 {
                            Text("Frames \(video.rangeStart + 1)–\(video.rangeEnd ?? video.frameCount)").font(.caption)
                        }
                        Divider()
                        if video.source?.audio == nil {
                            Text("No source audio").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Toggle("Preserve source audio", isOn: $video.preserveAudio)
                        }
                        Toggle("Review copy at 24 fps CFR", isOn: $video.reviewCFR)
                        if video.reviewCFR { Text("Review export may repeat or drop frames.").font(.caption).foregroundStyle(.secondary) }
                        Divider()
                        VideoExportRecoveryView(video: video)
                        ReferenceControls(studio: video.studio, targetScope: "Matches the current shot")
                        VideoOfflineControls(video: video, reviewedMask: localGradeMask).disabled(video.hasDraftControls)
                        Button("Add Another Occurrence") { video.duplicateOccurrence() }.disabled(video.operation != nil)
                        #if THEMEGRADE_PROVIDER_UI
                        VideoDirectionControls(video: video, cloud: cloud, region: localGradeMask).disabled(video.hasDraftControls)
                        #endif
                    }.padding(14)
                }.frame(minWidth: 250, idealWidth: 300, maxWidth: 360)
                    .disabled(video.source == nil || !video.selectionMatches)
            }
            Divider()
            HStack {
                if video.operation != nil || video.studio.isRelinkingCurrentSource { WorkspaceActivityIndicator() }
                Text(video.studio.isRelinkingCurrentSource ? "Verifying original…" : video.status).foregroundStyle(.secondary)
                Spacer()
                if video.operation != nil { Button("Cancel") { video.cancel() } }
                if !video.diagnostics.isEmpty { Text(video.diagnostics).monospacedDigit() }
                if video.frameCount > 0 {
                    Text("Frame \(video.sample + 1) of \(video.frameCount)").monospacedDigit().foregroundStyle(.secondary)
                }
            }.font(.caption).padding(10)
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
        .onChange(of: maskMode) { if maskMode { trackedEditor.load(in: video, force: true) } }
        .sheet(item: $sceneMatch) { selection in
            SceneMatchSheet(selection: selection, confirm: video.matchSceneExposure)
        }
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
