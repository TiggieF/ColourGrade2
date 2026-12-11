import AppKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

@main
struct ThemeGradeApp: App {
    @State private var studio: Studio
    @State private var video: VideoStudio
    @State private var showingSettings = false
    @State private var showingGuide = false
    @State private var capabilities: CapabilityManifest?
    @State private var capabilityStatus = "Checking local media capabilities…"
    #if THEMEGRADE_PROVIDER_UI
    @State private var cloud: CloudSettingsModel
    #endif

    init() {
        if ProcessInfo.processInfo.arguments.dropFirst().first == "--verify-portable-bundle" {
            PortableBundleVerification.run()
        }
        if ProcessInfo.processInfo.arguments.dropFirst().first == "--verify-still-regions" {
            StillRegionVerification.run()
        }
        if ProcessInfo.processInfo.arguments.dropFirst().first == "--verify-reference-match" {
            ReferenceMatchVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--probe-capabilities") {
            NativeCapabilities.runCommand()
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-diagnostics-export") {
            DiagnosticsExportVerification.run()
        }
        if ProcessInfo.processInfo.arguments.dropFirst().first == "--verify-still-cpu-fallback" {
            StillCPUFallbackVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-still-workflow") {
            StillWorkflowVerification.run()
        }
        if ProcessInfo.processInfo.arguments.dropFirst().first == "--verify-still-export-safety" {
            StillExportSafetyVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-concurrent-video") {
            ConcurrentVideoVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--benchmark-video-export") {
            ConcurrentVideoVerification.run(exportOnly: true)
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-video-workflow") {
            VideoWorkflowVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-preview-cache") {
            SpatialVideoBenchmark.run(mode: .cache)
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-preview-pressure") {
            SpatialVideoBenchmark.run(mode: .pressure)
        }
        if ProcessInfo.processInfo.arguments.contains("--benchmark-video-spatial") {
            SpatialVideoBenchmark.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--benchmark-video-preview") {
            VideoWorkflowVerification.run(mode: .preview)
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-scene-matching") {
            VideoWorkflowVerification.run(mode: .sceneMatching)
        }
        if ProcessInfo.processInfo.arguments.dropFirst().first == "--verify-analysis-ipc" {
            AnalysisIPCVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-video-tracking") {
            VideoTrackingVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-final-cut-return") {
            FCPEditorExportVerification.run()
        }
        if ProcessInfo.processInfo.arguments.contains("--verify-reopen") {
            StillWorkflowVerification.reopen()
        }
        let studio = if ProcessInfo.processInfo.arguments.dropFirst().first == "--diagnostic-simulate-metal-unavailable" {
            Studio(acquireMetalRenderer: StillCPUFallbackVerification.unavailableMetal)
        } else {
            Studio()
        }
        _studio = State(initialValue: studio)
        _video = State(initialValue: VideoStudio(studio: studio))
        #if THEMEGRADE_PROVIDER_UI
        _cloud = State(initialValue: CloudSettingsModel())
        #endif
    }

    var body: some Scene {
        Window("ThemeGrade", id: "main") {
            workspace
                .frame(minWidth: 1024, minHeight: 700)
                .task {
                    do {
                        capabilities = try await NativeCapabilities.current()
                        capabilityStatus = "Availability reflects this Mac’s experimental media checks."
                    } catch {
                        capabilityStatus = "Some features need a local media capability check."
                    }
                }
        }
        .defaultSize(width: 1380, height: 850)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Still…") { showingSettings = false; studio.pickStill() }.keyboardShortcut("o")
                Button("Import Video…") { showingSettings = false; video.pick() }
                    .disabled(video.operation != nil)
                Button("Import Final Cut Timeline…") { showingSettings = false; video.pickFinalCutTimeline() }
                    .disabled(video.operation != nil)
                Button("Return Graded Timeline to Final Cut…") { showingSettings = false; video.exportFinalCutTimeline() }
                    .disabled(video.operation != nil || studio.finalCutTimeline == nil || video.hasDraftControls)
                Button("Open Sample") { showingSettings = false; studio.openSample() }
                Button("Open ThemeGrade Bundle…") { showingSettings = false; studio.importProjectBundle() }
                Menu("Save Project Bundle") {
                    Button("Linked Originals…") { studio.exportProjectBundle(includingSources: false) }
                    Button("Include Original Sources…") { studio.exportProjectBundle(includingSources: true) }
                }.disabled(studio.project == nil)

            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { showingSettings = true }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Button("ThemeGrade Guide") {
                    showingGuide = true
                    showingSettings = true
                }
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Grade") { studio.history(redo: false) }.keyboardShortcut("z")
                    .disabled(showingSettings || studio.clip == nil)
                Button("Redo Grade") { studio.history(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(showingSettings || studio.clip == nil)
            }
            CommandGroup(after: .saveItem) {
                Button("Save Grade") {
                    if studio.asset?.mediaKind == .video { video.applyGrade() }
                    else { studio.commitDraft() }
                }
                .keyboardShortcut("s")
                .disabled(showingSettings || studio.clip == nil ||
                          (studio.asset?.mediaKind == .video && !video.hasDraftControls))
            }
        }
    }

    private var workspace: some View {
        #if THEMEGRADE_PROVIDER_UI
        Workspace(studio: studio, video: video, showingSettings: $showingSettings, showingGuide: $showingGuide,
                  capabilities: capabilities, capabilityStatus: capabilityStatus, cloud: cloud)
        #else
        Workspace(studio: studio, video: video, showingSettings: $showingSettings, showingGuide: $showingGuide,
                  capabilities: capabilities, capabilityStatus: capabilityStatus)
        #endif
    }
}

struct Workspace: View {
    @Bindable var studio: Studio
    let video: VideoStudio
    @Binding var showingSettings: Bool
    @Binding var showingGuide: Bool
    let capabilities: CapabilityManifest?
    let capabilityStatus: String
    #if THEMEGRADE_PROVIDER_UI
    let cloud: CloudSettingsModel
    #endif
    @State private var section = Inspector.adjustments
    @State private var library = Library.projects
    @State private var name = ""
    @State private var rename: ThemeRecord?
    @State private var inspectedTheme: ThemeRecord?
    @State private var nameAction: NameAction?
    @State private var confirmRemember = false
    @State private var reviewRemember = false
    @State private var showSafeArea = false

    enum Library: String, CaseIterable { case projects = "Projects", themes = "Themes" }
    enum Inspector: String, CaseIterable { case adjustments = "Adjustments", reference = "Reference", history = "History" }
    enum NameAction: String { case project = "New Project", theme = "New Theme", rename = "Rename Theme" }

    private var showsVideo: Bool { studio.asset?.mediaKind == .video && !showingSettings }
    private var errorMessage: String {
        [studio.error, video.issue].compactMap { $0 }.joined(separator: "\n\n")
    }

    private var layout: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if let pending = studio.pendingRemember {
                HStack {
                    Text("Theme update pending · step \(pending.nextStep) · current project pin \(studio.project?.themeVersionID.uuidString.prefix(8) ?? "—")")
                        .font(.caption)
                    Spacer()
                    Button("Review Update…") { reviewRemember = true }
                    Button("Dismiss") { studio.dismissRemember() }
                }.padding(.horizontal, 16).padding(.vertical, 9)
                Divider()
            }
            HSplitView {
                sidebar.frame(minWidth: 190, idealWidth: 222, maxWidth: 290)
                detail
            }
            if !showsVideo {
                Divider()
                if video.operation != nil {
                    HStack {
                        WorkspaceActivityIndicator()
                        Text(video.status)
                        Spacer()
                        Button("Cancel") { video.cancel() }
                    }.padding(.horizontal, 16).padding(.vertical, 9)
                } else {
                    statusBar
                }
            }
        }
        .onChange(of: studio.clip?.id, initial: true) { video.synchronizeSelection() }
        .onChange(of: studio.clip?.workingGradeID) { video.synchronizeGrade() }
        .onChange(of: video.operation == nil) { video.resumeDeferredSelection() }
        .onChange(of: showingSettings) { if showingSettings { video.stop() } }
        .onDisappear { video.close() }
        .onExitCommand {
            if showingSettings { showingSettings = false }
            else if showsVideo && video.hasDraftControls { video.seek(video.sample) }
            else if !showsVideo { studio.cancelDraft() }
        }
    }

    var body: some View {
        layout
        .sheet(isPresented: Binding(get: { inspectedTheme != nil }, set: { if !$0 { inspectedTheme = nil } })) {
            if let inspectedTheme {
                VStack {
                    ThemeEvidenceView(studio: studio, theme: inspectedTheme)
                    Button("Done") { self.inspectedTheme = nil }.padding(.bottom, 12)
                }
            }
        }
        .alert(nameAction?.rawValue ?? "Name", isPresented: Binding(
            get: { nameAction != nil }, set: { if !$0 { nameAction = nil } }
        )) {
            TextField("Name", text: $name)
            Button("Save") { submitName() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Choose the source colour profile before grading", isPresented: Binding(
            get: { studio.profileRequest != nil }, set: { if !$0 { studio.profileRequest = nil } }
        )) {
            Button("Declare sRGB") {
                if let request = studio.profileRequest {
                    studio.profileRequest = nil
                    studio.importStill(request.url, asReference: request.reference, declareSRGB: true,
                                       expectedReferenceProject: request.referenceProject)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Use this declaration only if you know the JPEG is encoded as sRGB.")
        }
        .confirmationDialog("Finish the theme update?", isPresented: $reviewRemember, titleVisibility: .visible) {
            Button("Finish Update") { studio.resumeRemember() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Review the current theme pin and continue from the saved evidence. Existing grades keep their saved recipes.")
        }
        .confirmationDialog("Add to \(studio.currentTheme?.name ?? "theme")?", isPresented: $confirmRemember,
                            titleVisibility: .visible) {
            Button("Add to theme") { studio.rememberWorking() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save this original and result pair as explicit theme evidence for future proposals in this project. Existing grades keep their saved versions.")
        }
        .alert("ThemeGrade", isPresented: Binding(
            get: { !errorMessage.isEmpty }, set: { if !$0 { studio.error = nil; video.issue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if showingSettings {
            VStack(spacing: 0) {
                HStack {
                    Text("Settings").font(.headline)
                    Spacer()
                    Button("Done") { showingSettings = false }
                }.padding()
                Divider()
                Form {
                    WorkspaceGuide(isExpanded: $showingGuide, capabilities: capabilities)
                    Text("ThemeGrade development build")
                    LabeledContent("Renderer", value: studio.renderBackendLabel)
                    LabeledContent("Working space", value: "Linear Rec.709 D65")
                    LabeledContent("Still format", value: "SDR sRGB")
                    WorkspaceMediaCapabilities(manifest: capabilities, status: capabilityStatus)
                    LabeledContent("FCPXML 1.10 schema",
                                   value: (try? FCPWorkspace.reviewedDTD()) == nil ? "Reviewed local schema required" : "Reviewed local schema verified")
                    LabeledContent("Projects", value: studio.root.path).textSelection(.enabled)
                    Section("Preview Cache") {
                        LabeledContent("Cached video buffers",
                                       value: video.previewCacheBufferBytes.formatted(.byteCount(style: .memory)))
                        Button("Clear Preview Cache") { video.clearPreviewCache() }
                        Text("Preview data is stored in memory and rebuilt on demand.").font(.caption)
                    }
                    ManagedCopySettings(studio: studio)
                    DiagnosticsExport(capabilities: capabilities)
                    #if THEMEGRADE_PROVIDER_UI
                    CloudSettings(model: cloud)
                    #endif
                }
                .formStyle(.grouped)
            }.frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        } else if showsVideo {
            #if THEMEGRADE_PROVIDER_UI
            VideoWorkspace(model: video, cloud: cloud)
            #else
            VideoWorkspace(model: video)
            #endif
        } else {
            HSplitView {
                VStack(spacing: 0) {
                    viewerControls
                    viewer
                    if !studio.candidates.isEmpty { candidateTray }
                }.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                inspector.frame(minWidth: 270, idealWidth: 320, maxWidth: 410)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(studio.project?.name ?? "ThemeGrade").font(.headline).lineLimit(1)
                if let theme = studio.currentTheme {
                    Text(theme.name).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button("Import Still…") { showingSettings = false; studio.pickStill() }
                Button("Import Video…") { showingSettings = false; video.pick() }
                    .disabled(video.operation != nil)
                Button("Import Final Cut Timeline…") { showingSettings = false; video.pickFinalCutTimeline() }
                    .disabled(video.operation != nil)
            } label: { Label("Import", systemImage: "plus") }
            Button { studio.history(redo: false) } label: { Image(systemName: "arrow.uturn.backward") }
                .help("Undo Grade").accessibilityLabel("Undo Grade").disabled(showingSettings || studio.clip == nil)
            Button { studio.history(redo: true) } label: { Image(systemName: "arrow.uturn.forward") }
                .help("Redo Grade").accessibilityLabel("Redo Grade").disabled(showingSettings || studio.clip == nil)
            if !showingSettings, studio.asset?.mediaKind == .still {
                Menu("Source") {
                    Button("Link External Original…") { studio.linkExternalStillOriginal() }
                }
                .disabled(studio.isBusy || studio.linkingExternalOriginal)
            }
            if showsVideo {
                Menu {
                    Button("ProRes 422 HQ Master…") { video.exportVideo(.masterProRes422HQ) }
                        .disabled(!supportsExport(VideoEncodePreset.masterProRes422HQ.rawValue))
                    Button("H.264 Review Copy…") { video.exportVideo(.reviewH264) }
                        .disabled(!supportsExport(VideoEncodePreset.reviewH264.rawValue))
                    if studio.finalCutTimeline != nil {
                        Divider()
                        Button("Return Graded Timeline to Final Cut…") { video.exportFinalCutTimeline() }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }.disabled(!video.canExportVideo)
            } else if !showingSettings {
                Menu {
                    Button("16-bit sRGB PNG…") { studio.exportStill(.png) }
                        .disabled(!supportsExport(StillExportPreset.png.rawValue))
                    Button("sRGB JPEG…") { studio.exportStill(.jpeg) }
                        .disabled(!supportsExport(StillExportPreset.jpeg.rawValue))
                    Button("sRGB JPEG on Black…") { studio.exportStill(.jpeg, background: [0, 0, 0]) }
                        .disabled(!supportsExport(StillExportPreset.jpeg.rawValue))
                    Button("sRGB JPEG on White…") { studio.exportStill(.jpeg, background: [1, 1, 1]) }
                        .disabled(!supportsExport(StillExportPreset.jpeg.rawValue))
                    Divider()
                    Button("3D LUT and Manifest…") { studio.exportLUT() }
                        .disabled(!supportsExport("lut_cube_global"))
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }.disabled(studio.recipe == nil || studio.photo == nil)
            }
            Button { showingSettings.toggle() } label: { Image(systemName: "gearshape") }
                .help("Settings").accessibilityLabel("Settings")
        }
        .padding(.horizontal, 18).padding(.vertical, 13)
    }

    private func supportsExport(_ preset: String) -> Bool {
        capabilities?.supports(preset: preset) == true
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Library", selection: $library) {
                ForEach(Library.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).padding(12)
            if library == .projects {
                List {
                    Section("Projects") {
                        ForEach(studio.projects, id: \.id) { item in
                            HStack {
                                Button { showingSettings = false; studio.selectProject(item.id) } label: {
                                    Label(item.name, systemImage: studio.project?.id == item.id ? "folder.fill" : "folder")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain)
                                ProjectRemovalButton(studio: studio, project: item,
                                    busy: studio.project?.id == item.id &&
                                        (studio.isBusy || studio.linkingExternalOriginal || video.operation != nil))
                            }
                        }
                    }
                    if let timeline = studio.finalCutTimeline {
                        Section("Final Cut Timeline") {
                            ForEach(timeline.items, id: \.elementPath) { item in
                                finalCutTimelineRow(item)
                            }
                            if timeline.hasConnectedAudio {
                                Text("Preview plays the picture clip’s linked audio. Connected audio stays in the Final Cut timeline.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("Locate Original Final Cut Bundle…") { video.chooseFinalCutAudioBundle() }
                                    .disabled(video.operation != nil)
                            }
                        }
                    }
                    let timelineClipIDs = Set(studio.finalCutTimeline?.items.compactMap(\.clipInstanceID) ?? [])
                    let otherClips = studio.clips.filter { !timelineClipIDs.contains($0.id) }
                    if !otherClips.isEmpty {
                        Section("Clips") {
                            ForEach(otherClips, id: \.id) { item in
                                Button {
                                    showingSettings = false
                                    studio.selectClip(item.id)
                                } label: {
                                    Label(studio.clipName(item), systemImage: studio.clip?.id == item.id ? "photo.fill" : "photo")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.listStyle(.sidebar)
                Button {
                    name = ""; nameAction = .project
                } label: { Label("New Project", systemImage: "plus.circle") }
                    .buttonStyle(.plain).padding(12)
            } else {
                List(studio.themes, id: \.id) { item in
                    HStack {
                        Button {
                            if !item.archived { studio.pinTheme(item.id) }
                        } label: {
                            Label(item.name, systemImage: item.archived ? "archivebox" : "swatchpalette")
                        }.buttonStyle(.plain)
                            .disabled(item.archived || studio.project == nil)
                        Spacer()
                        Menu {
                            Button("Inspect Versions and Evidence…") { inspectedTheme = item }
                            Button("Rename…") { rename = item; name = item.name; nameAction = .rename }
                            Button(item.archived ? "Unarchive" : "Archive") { studio.archiveTheme(item) }
                            Button("Duplicate Confirmed Rules") { studio.duplicateTheme(item) }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton)
                            .accessibilityLabel("Theme actions for \(item.name)")
                    }
                }.listStyle(.sidebar)
                Button {
                    name = ""; nameAction = .theme
                } label: { Label("New Theme", systemImage: "plus.circle") }
                    .buttonStyle(.plain).padding(12)
            }
        }
    }

    @ViewBuilder
    private func finalCutTimelineRow(_ item: ImportedFCPXMLTimeline.Item) -> some View {
        if let clipID = item.clipInstanceID, let clip = studio.clips.first(where: { $0.id == clipID }) {
            Button {
                showingSettings = false
                studio.selectClip(clipID)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label(item.name.map { String($0.prefix(160)) } ?? studio.clipName(clip),
                          systemImage: studio.clip?.id == clipID ? "film.fill" : "film")
                        .lineLimit(1)
                    Text("Timeline \(finalCutRange(item.timelineRange))")
                        .font(.caption).foregroundStyle(.secondary)
                    if let source = item.nativeSourceRange, let asset = item.xmlAssetID {
                        Text("\(asset) · Source \(finalCutRange(source))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
        } else {
            Label("Gap · \(finalCutRange(item.timelineRange))", systemImage: "rectangle.dashed")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func finalCutRange(_ range: RationalRange) -> String {
        func coordinate(_ time: RationalTime) -> String {
            time.timescale == 1 ? "\(time.ticks)" : "\(time.ticks)/\(time.timescale)"
        }
        return "\(coordinate(range.start))–\(coordinate(range.end)) s"
    }

    private var viewerControls: some View {
        HStack(spacing: 10) {
            Picker("Viewer", selection: $studio.viewerMode) {
                ForEach(Studio.ViewerMode.allCases) { mode in
                    if mode != .approvedExample || studio.approvedExampleImage != nil {
                        Text(mode.rawValue).tag(mode).disabled(mode == .reference && studio.referenceImage == nil)
                    }
                }
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
            Spacer()
            Menu(studio.fullResolution ? "Source pixels" : "Fit") {
                Button("Fit Preview") { studio.showPixels(false) }
                Button("Inspect Source Pixels") { studio.showPixels(true) }
                Toggle("Mobile Safe Area", isOn: $showSafeArea)
            }.fixedSize()
        }.padding(.horizontal, 13).padding(.vertical, 10)
    }

    private var viewer: some View {
        GeometryReader { canvas in
            ZStack {
                Color(nsColor: .black)
                if studio.resultImage != nil || studio.referenceImage != nil ||
                    (studio.viewerMode == .approvedExample && studio.approvedExampleImage != nil) {
                    switch studio.viewerMode {
                    case .original: viewerPhoto(studio.originalImage)
                    case .result: viewerPhoto(studio.resultImage)
                    case .reference: viewerPhoto(studio.referenceImage)
                    case .approvedExample: viewerPhoto(studio.approvedExampleImage)
                    case .split:
                        if let original = studio.originalImage, let result = studio.resultImage {
                            viewerPhoto(result, comparison: .init(original: original, fraction: studio.comparisonPosition))
                            VStack {
                                Spacer()
                                Slider(value: $studio.comparisonPosition, in: 0...1)
                                    .accessibilityLabel("Before and after divider")
                                    .accessibilityValue(Text("\(Int((studio.comparisonPosition * 100).rounded())) percent"))
                                    .frame(maxWidth: 220)
                                    .padding(12)
                            }
                        } else {
                            viewerPhoto(studio.resultImage ?? studio.originalImage)
                        }
                    }
                    if showSafeArea {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                            .frame(width: min(canvas.size.width * 0.8, canvas.size.height * 9 / 16), height: canvas.size.height * 0.88)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: studio.asset == nil ? "photo.on.rectangle.angled" : "link.badge.plus")
                            .font(.system(size: 38, weight: .light)).foregroundStyle(.secondary)
                        Text(studio.asset == nil ? "Choose media to grade" : "The source file is unavailable.")
                            .font(.title2.weight(.medium))
                        HStack(spacing: 12) {
                            if studio.asset == nil {
                                Button("Import Still…") { studio.pickStill() }.buttonStyle(.borderedProminent)
                                Button("Import Video…") { video.pick() }.disabled(video.operation != nil)
                                Button("Open Sample") { studio.openSample() }
                            } else {
                                Button("Locate Original…") { studio.relink() }.buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .environment(\.colorScheme, .dark)
                }
            }
        }
    }

    @ViewBuilder private func viewerPhoto(_ image: CGImage?, comparison: StillPreview.Comparison? = nil) -> some View {
        if let image {
            let preview = StillPreview(image: image, sourcePixels: studio.fullResolution, comparison: comparison)
            if studio.fullResolution {
                ScrollView([.horizontal, .vertical]) {
                    preview
                }
                .defaultScrollAnchor(.center)
            } else {
                preview
            }
        }
    }

    private var inspector: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $section) {
                ForEach(Inspector.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(12)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch section {
                    case .adjustments: adjustments
                    case .reference: referenceControls
                    case .history: history
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 16)
            }
        }
    }

    private var adjustments: some View {
        Group {
            HStack {
                Text("Global grade").font(.headline)
                Spacer()
                Button(studio.bypass ? "Show Grade" : "Bypass") { studio.toggleBypass() }
                Button("Reset") { studio.reset() }
            }
            controls("Exposure", \.exposureEV, in: -4...4, unit: " EV")
            controls("Warmth", \.warmth, in: -1...1)
            controls("Tint", \.tint, in: -1...1)
            controls("Contrast", \.contrast, in: 0.5...1.5)
            controls("Saturation", \.saturation, in: 0...2)
            DisclosureGroup("Tone Curve") {
                ForEach(0..<5) { index in
                    adjustment("Point \(index + 1)", value: studio.visibleOps.curve[index], bounds: 0...1) {
                        let n = $0
                        studio.edit { ops in
                            let lower = index == 0 ? 0 : ops.curve[index - 1]
                            let upper = index == 4 ? 1 : ops.curve[index + 1]
                            ops.curve[index] = min(upper, max(lower, n))
                        }
                    }
                }
            }
            DisclosureGroup("Split Tone") {
                ForEach(0..<3) { index in
                    let channel = ["Red", "Green", "Blue"][index]
                    adjustment("Shadow " + channel, value: studio.visibleOps.shadowRGB[index], bounds: -0.1...0.1) { value in
                        studio.edit { $0.shadowRGB[index] = value }
                    }
                    adjustment("Highlight " + channel, value: studio.visibleOps.highlightRGB[index], bounds: -0.1...0.1) { value in
                        studio.edit { $0.highlightRGB[index] = value }
                    }
                }
            }
            HStack {
                Button("Import 3D LUT…") { studio.importLUT() }
                if studio.recipe?.globalLUT != nil { Button("Remove LUT") { studio.removeLUT() } }
            }
            if let lookup = (studio.draft ?? studio.recipe)?.globalLUT {
                adjustment("LUT Strength", value: lookup.strength, bounds: 0...1, set: studio.setLUTStrength)
            }
            Divider()
            Button("Approve This Grade") { studio.approveWorking() }
            Button("Remember for This Theme…") { confirmRemember = true }
                .disabled(studio.isBusy)
        }.disabled(studio.recipe == nil || studio.photo == nil)
    }

    private func controls(
        _ label: String, _ key: WritableKeyPath<OpsV1, Double>, in range: ClosedRange<Double>, unit: String = ""
    ) -> some View {
        adjustment(label, value: studio.visibleOps[keyPath: key], bounds: range, unit: unit) { value in
            studio.edit { $0[keyPath: key] = value }
        }
    }

    private func adjustment(
        _ label: String, value: Double, bounds: ClosedRange<Double>, unit: String = "", set: @escaping (Double) -> Void
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(value.formatted(.number.precision(.fractionLength(2))) + unit)
                    .monospacedDigit().foregroundStyle(.secondary)
            }.font(.subheadline)
            Slider(value: Binding(get: { value }, set: set), in: bounds, onEditingChanged: { dragging in
                if !dragging { studio.commitDraft(label: label) }
            }).accessibilityLabel(label)
        }
    }

    private var referenceControls: some View {
        Group {
            ReferenceControls(studio: studio, targetScope: "Matches this photo")
            if studio.reference != nil {
                let usesEnhancedFit = studio.facets.contains(.shadowColour) || studio.recipe?.hasSpatialEdits == true
                Button(usesEnhancedFit ? "Match Look (Experimental)" : "Match Reference") {
                    studio.fitSelectedReference()
                }
                    .buttonStyle(.borderedProminent).disabled(!studio.canFitStillReference)
                if !usesEnhancedFit {
                    Button("Match Look (Experimental)") { studio.fitSelectedReference(version: .enhanced) }
                        .disabled(!studio.canFitStillReference)
                }
            }
            if studio.photo != nil { StillReferenceRegionControls(studio: studio) }
            Divider()
            HStack {
                Text("Approved Examples").font(.headline)
                Spacer()
                Button("Find Relevant") { studio.suggestExamples() }.disabled(studio.photo == nil || studio.isBusy)
            }
            if let ranked = studio.relevantOutcomeIDs {
                Button("Show All Approved Examples") { studio.relevantOutcomeIDs = nil }
                approvedOutcomes(ranked.compactMap { id in studio.approvedOutcomes.first { $0.id == id } },
                                 emptyMessage: "No relevant approved examples.")
            } else {
                approvedOutcomes(studio.approvedOutcomes, emptyMessage: "No approved examples in the pinned theme.")
            }
            Divider()
            Button("Compare Treatments") { studio.compareTreatments() }
                .disabled(studio.recipe == nil || studio.isBusy || studio.draft != nil)
        }
    }

    private func approvedOutcomes(_ outcomes: [ApprovedOutcomeDetails], emptyMessage: String) -> some View {
        ApprovedOutcomesView(studio: studio, outcomes: outcomes, themeName: studio.currentTheme?.name ?? "Unavailable",
                             emptyMessage: emptyMessage) { outcome, resultAvailable in
            HStack {
                if outcome.source?.mediaKind == .still {
                    Button("Replay") { studio.replayExample(outcome.example) }
                        .disabled(outcome.grade == nil || studio.isBusy)
                }
                Button("Adapt") { studio.fitApprovedExample(outcome.example) }
                    .disabled(!resultAvailable || !studio.canFitStillReference)
            }
        }
    }

    private var history: some View {
        Group {
            ForEach(studio.versions, id: \.id) { grade in
                VStack(alignment: .leading, spacing: 6) {
                    Text(grade.label).font(.headline)
                    if grade.id == studio.clip?.workingGradeID { Text("Working grade").font(.caption).foregroundStyle(.secondary) }
                    if grade.id == studio.clip?.acceptedGradeID { Text("Approved").font(.caption).foregroundStyle(.secondary) }
                    HStack {
                        Button("Preview") { studio.previewVersion(grade.id) }
                        Button("Apply") { studio.applyVersion(grade.id) }
                    }
                    Divider()
                }
            }
        }
    }

    private var candidateTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ForEach(studio.candidates) { candidate in
                    let side = studio.comparisonLabel(gradeID: candidate.gradeID)
                    Button {
                        studio.showComparisonCandidate(candidate.gradeID)
                    } label: {
                        Text(side.map { "\($0) · \(candidate.label)" } ?? candidate.label)
                    }.accessibilityLabel("Preview \(side.map { "\($0), " } ?? "")\(candidate.label)")
                    Button("Apply") { studio.applyCandidate(candidate) }
                        .accessibilityLabel("Apply \(candidate.label)")
                }
                Spacer()
                Button("Keep Current") { studio.keepCurrentTreatment() }
            }
            if studio.comparisonPair != nil {
                HStack {
                    Button("Prefer A") { studio.compare(.left) }
                    Button("Prefer B") { studio.compare(.right) }
                    Button("Equal") { studio.compare(.tie) }
                    Button("Neither") { studio.compare(.neither) }
                    Button("Skip") { studio.skipComparison() }
                    Spacer()
                    Toggle("Remember for Theme", isOn: $studio.compareForTheme)
                }
                TextField("Optional comparison reason", text: $studio.compareReason)
                    .accessibilityLabel("Comparison reason")
            } else if studio.canCompareAgain {
                Button("Next Comparison") { studio.requestNextComparison() }
            }
        }.padding(12).background(.regularMaterial)
    }

    private var statusBar: some View {
        HStack(spacing: 9) {
            if video.operation != nil {
                WorkspaceActivityIndicator()
                Text(video.status).lineLimit(1)
                Button("Cancel Video Job") { video.cancel() }
            } else {
                if studio.isBusy || studio.linkingExternalOriginal { WorkspaceActivityIndicator() }
                Text(studio.status).lineLimit(1)
                if studio.isBusy { Button("Cancel") { studio.cancelAnalysis() } }
            }
            Spacer()
            if !studio.diagnosticCounts.isEmpty {
                Text(studio.diagnosticCounts).monospacedDigit()
                Text(studio.fullResolution ? "Source pixels" : "sRGB preview")
            }
            Text(studio.renderBackendLabel)
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 7)
    }

    private func submitName() {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        switch nameAction {
        case .project: studio.createProject(value)
        case .theme: studio.createTheme(value)
        case .rename: if let rename { studio.renameTheme(rename, name: value) }
        case nil: break
        }
    }
}

extension Studio {
    func clipName(_ item: ClipRecord) -> String {
        (try? coordinator?.asset(id: item.sourceAssetID).name) ?? "Still"
    }

    func replayExample(_ example: ApprovedExampleRecord) {
        perform { state in
            guard let project, try state.approvedExamples(projectID: project.id).contains(example),
                  try state.asset(id: example.sourceAssetID).mediaKind == .still else {
                throw ContractError.unsupported("Replay needs an approved still in the pinned theme.")
            }
            let grade = try state.grade(id: example.gradeID)
            if let ownClip = clips.first(where: { $0.id == grade.clipID }) {
                selectClip(ownClip.id)
                clearApprovedExampleReplay()
                viewerMode = .result
                previewVersion(example.gradeID)
            } else {
                let replay = try state.recipe(gradeID: example.gradeID)
                let source = try StillMedia.open(state.sourceData(assetID: grade.sourceAssetID), declareSRGB: true).preview()
                guard let renderer else { throw WorkerError.unavailable }
                let plan = try replay.hasSpatialEdits ? StillGradeFramePlan.load(recipe: replay, gradeID: grade.id, state: state) : nil
                let frame = try StillGradeFramePlan.render(source, recipe: replay, lut: lut(for: replay),
                                                           renderer: renderer, plan: plan)
                approvedExampleImage = try StillMedia.displayImage(frame.rgba, width: source.width, height: source.height)
                viewerMode = .approvedExample
                status = "Approved example replayed from its original still"
            }
        }
    }
}
