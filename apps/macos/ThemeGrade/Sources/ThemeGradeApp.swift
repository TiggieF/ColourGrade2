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
                Button("Import Still…") { showingSettings = false; studio.pickStill() }.keyboardShortcut("o").disabled(video.drawingMask || studio.importing != nil)
                Button("Import Video…") { showingSettings = false; video.pick() }
                    .disabled(video.operation != nil || video.drawingMask)
                Button("Import Final Cut Timeline…") { showingSettings = false; video.pickFinalCutTimeline() }
                    .disabled(video.operation != nil || video.drawingMask)
                Button("Return Graded Timeline to Final Cut…") { showingSettings = false; video.exportFinalCutTimeline() }
                    .disabled(video.operation != nil || studio.finalCutTimeline == nil || video.projectHasDraft || video.drawingMask)
                Button("Open Sample") { showingSettings = false; studio.openSample() }.disabled(video.drawingMask)
                Button("Open ThemeGrade Bundle…") { showingSettings = false; studio.importProjectBundle() }.disabled(video.drawingMask)
                Menu("Save Project Bundle") {
                    Button("Linked Originals…") { studio.exportProjectBundle(includingSources: false) }
                    Button("Include Original Sources…") { studio.exportProjectBundle(includingSources: true) }
                }.disabled(studio.project == nil || video.projectHasDraft)

            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { showingSettings = true }.keyboardShortcut(",").disabled(video.drawingMask)
            }
            CommandGroup(replacing: .help) {
                Button("ThemeGrade Guide") {
                    showingGuide = true
                    showingSettings = true
                }.disabled(video.drawingMask)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Grade") { studio.history(redo: false) }.keyboardShortcut("z")
                    .disabled(showingSettings || studio.clip == nil || video.drawingMask || video.activeDraft != nil)
                Button("Redo Grade") { studio.history(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(showingSettings || studio.clip == nil || video.drawingMask || video.activeDraft != nil)
            }
            CommandGroup(after: .saveItem) {
                Button("Save Grade") {
                    if studio.asset?.mediaKind == .video { video.applyGrade() }
                    else { studio.commitDraft() }
                }
                .keyboardShortcut("s")
                .disabled(showingSettings || studio.clip == nil ||
                          (studio.asset?.mediaKind == .video && video.activeDraft == nil))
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
    @State private var library = Library.projects
    @State private var showingCameraDevelopment = false
    @State private var name = ""
    @State private var rename: ThemeRecord?
    @State private var inspectedTheme: ThemeRecord?
    @State private var nameAction: NameAction?
    @State private var confirmRemember = false
    @State private var reviewRemember = false
    @State private var showsBrowser = true
    @State private var showsInspector = true
    @State private var search = ""

    enum Library: String, CaseIterable { case projects = "Projects", themes = "Themes" }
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
                if showsBrowser {
                    sidebar.frame(minWidth: 200, idealWidth: 226, maxWidth: 246)
                }
                detail
            }
            if !showsVideo || studio.isBusy || studio.nativeExport != nil || studio.importing != nil {
                Divider()
                statusBar
            }
        }
        .onChange(of: studio.clip?.id, initial: true) { video.synchronizeSelection() }
        .onChange(of: studio.clip?.workingGradeID) { video.synchronizeGrade() }
        .onChange(of: video.operation == nil) { video.resumeDeferredSelection() }
        .onChange(of: showingSettings) { if showingSettings { video.stop() } }
        .onDisappear { video.close() }
        .onExitCommand {
            if showingSettings { showingSettings = false }
            else if !showsVideo { studio.cancelDraft() }
        }
    }

    var body: some View {
        layout
        .draftRecovery(studio: studio, video: video)
        .sheet(isPresented: $showingCameraDevelopment) {
            CameraDevelopmentSheet(studio: studio, video: video)
        }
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
            Button("Declare sRGB") { studio.confirmSRGB() }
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
        .background(Desk.base)
        .preferredColorScheme(.dark)
        .tint(Desk.accent)
        .groupBoxStyle(DeskGroup())
    }

    @ViewBuilder
    private var detail: some View {
        if showingSettings {
            VStack(spacing: 0) {
                HStack {
                    DeskHeader("Settings", "gearshape")
                    Text("ThemeGrade  /  Development build").foregroundStyle(Desk.muted).font(.caption)
                    Spacer()
                    Button("Done") { showingSettings = false }
                }.padding()
                Divider()
                Form {
                    WorkspaceGuide(isExpanded: $showingGuide, capabilities: capabilities)
                    Section("Colour pipeline") {
                        LabeledContent("Renderer", value: studio.renderBackendLabel)
                        LabeledContent("Working space", value: "Linear Rec.709 D65")
                        LabeledContent("Still format", value: "SDR sRGB")
                    }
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
                .formStyle(.grouped).scrollContentBackground(.hidden).frame(maxWidth: 840)
            }.frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        } else if showsVideo {
            #if THEMEGRADE_PROVIDER_UI
            VideoWorkspace(model: video, showsInspector: showsInspector, cloud: cloud)
            #else
            VideoWorkspace(model: video, showsInspector: showsInspector)
            #endif
        } else {
            StillWorkspace(studio: studio, video: video, confirmRemember: $confirmRemember, showsInspector: showsInspector)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            StudioMark()
            Text("ThemeGrade").font(.system(size: 17, weight: .semibold)).tracking(-0.4)
            Divider().frame(height: 22).padding(.horizontal, 4)
            Button { showsBrowser.toggle() } label: { Image(systemName: "sidebar.left") }
                .help("Toggle library").accessibilityLabel("Toggle library")
                .keyboardShortcut("1", modifiers: [.command, .option])
            if let project = studio.project {
                Text(project.name).lineLimit(1).fontWeight(.medium)
                if let asset = studio.asset {
                    Image(systemName: "chevron.right").font(Desk.micro).foregroundStyle(Desk.muted)
                    Text(asset.name).lineLimit(1).truncationMode(.middle).foregroundStyle(Desk.muted)
                }
            }
            Spacer(minLength: 4)
            Menu {
                Button("Import Still…") { showingSettings = false; studio.pickStill() }
                Button("Import Video…") { showingSettings = false; video.pick() }
                    .disabled(video.operation != nil)
                Button("Develop Camera Media…") {
                    showingSettings = false
                    video.stop()
                    showingCameraDevelopment = true
                }
                .disabled(video.operation != nil || studio.importing != nil || studio.isBusy)
                Button("Import Final Cut Timeline…") { showingSettings = false; video.pickFinalCutTimeline() }
                    .disabled(video.operation != nil)
            } label: { Label("Import", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 9).frame(height: 29)
                .background(Desk.raised, in: RoundedRectangle(cornerRadius: 6))
                .disabled(video.drawingMask || studio.importing != nil)
            Button { studio.history(redo: false) } label: { Image(systemName: "arrow.uturn.backward") }
                .help("Undo Grade").accessibilityLabel("Undo Grade").disabled(showingSettings || studio.clip == nil || video.drawingMask || video.activeDraft != nil)
            Button { studio.history(redo: true) } label: { Image(systemName: "arrow.uturn.forward") }
                .help("Redo Grade").accessibilityLabel("Redo Grade").disabled(showingSettings || studio.clip == nil || video.drawingMask || video.activeDraft != nil)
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
                            .disabled(video.projectHasDraft)
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }.modifier(ExportMenuStyle()).disabled(!video.canExportVideo)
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
                        .disabled(!supportsExport("lut_cube_global") || studio.recipe?.hasSpatialEdits == true)
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }.modifier(ExportMenuStyle())
                    .disabled(studio.recipe == nil || studio.photo == nil || studio.nativeExport != nil || video.operationJob?.method == "export"
                              || studio.isBusy || studio.bypass || studio.activeCandidate != nil
                              || studio.draft != nil || studio.pendingStillRegionFit != nil)
            }
            if !showingSettings {
                Button { showsInspector.toggle() } label: { Image(systemName: "sidebar.right") }
                    .help("Toggle inspector").accessibilityLabel("Toggle inspector")
                    .keyboardShortcut("2", modifiers: [.command, .option])
            }
            Button { showingSettings.toggle() } label: { Image(systemName: "gearshape") }
                .help("Settings").accessibilityLabel("Settings").disabled(video.drawingMask)
        }
        .buttonStyle(.plain).padding(.horizontal, 18).frame(height: 56).background(Desk.panel)
    }

    private func supportsExport(_ preset: String) -> Bool {
        capabilities?.supports(preset: preset) == true
    }

    private func visible(_ title: String) -> Bool {
        search.isEmpty || title.localizedCaseInsensitiveContains(search)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Library", selection: $library) {
                ForEach(Library.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).padding(12)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Desk.muted)
                TextField("Search library", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(8).background(Desk.raised, in: RoundedRectangle(cornerRadius: 6)).padding(.horizontal, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if library == .projects {
                        projectRows
                    } else {
                        themeRows
                    }
                }.padding(.horizontal, 11).padding(.vertical, 18)
                    .disabled(video.drawingMask)
            }
            if let theme = studio.currentTheme, library == .projects {
                Divider()
                Button { library = .themes; search = "" } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "swatchpalette").foregroundStyle(Desk.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            DeskCaption("Pinned theme")
                            Text(theme.name).fontWeight(.medium).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(Desk.micro)
                    }.padding(14).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider()
            Button {
                name = ""
                nameAction = library == .projects ? .project : .theme
            } label: {
                Label(library == .projects ? "New Project" : "New Theme", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(DeskButton()).padding(12).disabled(video.drawingMask)
        }.background(Desk.base)
    }

    @ViewBuilder private var projectRows: some View {
        let projects = studio.projects.filter { visible($0.name) }
        DeskCaption("Projects  \(projects.count)").padding(.leading, 5)
        ForEach(projects, id: \.id) { item in
            HStack(spacing: 4) {
                BrowserRow(title: item.name, symbol: "folder", selected: studio.project?.id == item.id,
                           detail: video.hasDraft(in: item.id) ? "Unsaved video adjustments" : nil) {
                    showingSettings = false
                    studio.selectProject(item.id)
                }
                ProjectRemovalButton(studio: studio, project: item,
                    busy: video.hasDraft(in: item.id) || studio.nativeExport?.ticket.projectID == item.id || video.operationJob?.projectID == item.id ||
                        (studio.project?.id == item.id && (studio.isBusy || studio.linkingExternalOriginal || video.operation != nil)))
            }
        }
        if projects.isEmpty {
            Text(search.isEmpty ? "Import media to create your first project." : "No matching projects.")
                .foregroundStyle(Desk.muted).font(.callout).padding(6)
        }
        if let timeline = studio.finalCutTimeline {
            Divider().padding(.vertical, 8)
            DeskCaption("Final Cut timeline")
            ForEach(timeline.items, id: \.elementPath) { item in
                finalCutTimelineRow(item).padding(.vertical, 4)
            }
            if timeline.hasConnectedAudio {
                Text("Preview plays the picture clip’s linked audio. Connected audio stays in the Final Cut timeline.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Locate Original Final Cut Bundle…") { video.chooseFinalCutAudioBundle() }
                    .disabled(video.operation != nil)
            }
        }
        let timelineIDs = Set(studio.finalCutTimeline?.items.compactMap(\.clipInstanceID) ?? [])
        let clips = studio.clips.filter { !timelineIDs.contains($0.id) }
        if !clips.isEmpty {
            Divider().padding(.vertical, 8)
            DeskCaption("Media  \(clips.count)").padding(.leading, 5)
            ForEach(clips, id: \.id) { item in
                if let entry = studio.mediaLibrary[item.sourceAssetID], visible(entry.name) {
                    let selected = studio.clip?.id == item.id
                    let movie = entry.mediaKind == .video
                    let approved = item.acceptedGradeID == item.workingGradeID
                    let info = "\(movie ? "Video" : "Still") · \(entry.width) × \(entry.height)"
                    let unsaved = video.controlDrafts[item.id] != nil
                    BrowserRow(title: entry.name, symbol: movie ? "film" : "photo", selected: selected,
                               detail: unsaved ? "Unsaved adjustments" : (approved ? "Approved · \(movie ? "Video" : "Still")" : info),
                               thumbnail: selected && !movie ? studio.originalImage : nil) {
                        showingSettings = false
                        studio.selectClip(item.id)
                    }
                }
            }
        }
        if let image = studio.referenceImage {
            Divider().padding(.vertical, 8)
            DeskCaption("Reference").padding(.leading, 5)
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 124).background(Desk.canvas)
                .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityLabel("Primary reference")
        }
    }

    @ViewBuilder private var themeRows: some View {
        let items = studio.themes.filter { visible($0.name) }
        DeskCaption("Themes  \(items.count)").padding(.leading, 5)
        if items.isEmpty { Text("No matching themes.").font(.callout).foregroundStyle(Desk.muted) }
        ForEach(items, id: \.id) { item in
            HStack {
                BrowserRow(title: item.name, symbol: item.archived ? "archivebox" : "swatchpalette",
                           selected: item.id == studio.currentTheme?.id) { studio.pinTheme(item.id) }
                    .disabled(item.archived || studio.project == nil)
                Menu {
                    Button("Inspect Versions and Evidence…") { inspectedTheme = item }
                    Button("Rename…") { rename = item; name = item.name; nameAction = .rename }
                    Button(item.archived ? "Unarchive" : "Archive") { studio.archiveTheme(item) }
                    Button("Duplicate Confirmed Rules") { studio.duplicateTheme(item) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Theme actions for \(item.name)")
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
                    if video.controlDrafts[clipID] != nil {
                        Text("Unsaved adjustments").font(.caption).foregroundStyle(Desk.accent)
                    }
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

    private var statusBar: some View {
        HStack(spacing: 9) {
            if studio.importing != nil {
                WorkspaceActivityIndicator()
                Text("Preparing photo…")
                Button("Cancel Import") { studio.cancelImport() }
            }
            if studio.nativeExport != nil {
                WorkspaceActivityIndicator()
                Text("Exporting saved grade…")
                Button("Cancel Export") { studio.cancelExport() }
            }
            if video.operation != nil && !showsVideo {
                WorkspaceActivityIndicator()
                Text(video.status).lineLimit(1)
                Button("Cancel Video Job") { video.cancel() }
            }
            if studio.isBusy || (studio.nativeExport == nil && video.operation == nil && studio.importing == nil) {
                if studio.isBusy || studio.linkingExternalOriginal { WorkspaceActivityIndicator() }
                Text(studio.status.isEmpty ? "Ready" : studio.status).lineLimit(1).help(studio.status)
                if studio.isBusy { Button("Cancel Analysis") { studio.cancelAnalysis() } }
            }
            Spacer()
            if !showsVideo && !studio.diagnosticCounts.isEmpty {
                Text(studio.diagnosticCounts).monospacedDigit()
                Text(studio.fullResolution ? "Source pixels" : "sRGB preview")
            }
            Text(studio.renderBackendLabel)
            Circle().fill(studio.renderer == nil ? Color.orange : Desk.accent).frame(width: 6, height: 6)
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8).background(Desk.panel)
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
        mediaLibrary[item.sourceAssetID]?.name ?? "Media"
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
