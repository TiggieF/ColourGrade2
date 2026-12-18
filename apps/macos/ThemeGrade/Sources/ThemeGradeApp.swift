import AppKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

@main
struct ThemeGradeApp: App {
    @NSApplicationDelegateAdaptor(ThemeGradeAppDelegate.self) private var appDelegate
    @State private var studio: Studio
    @State private var video: VideoStudio
    @State private var ui = WorkspaceUI()
    @State private var capabilityStatus = "Checking local media capabilities…"
    #if THEMEGRADE_PROVIDER_UI
    @State private var cloud: CloudSettingsModel
    #endif

    init() {
        let studio = LaunchModes.studio()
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
                .environment(ui)
                .environment(\.colourVision, ui.colourVision)
                .onAppear {
                    // Finder's Open With and the Dock icon import through the same path as a drop (N12).
                    appDelegate.opened.attach { [studio, video] urls in studio.openFiles(urls, video: video) }
                    appDelegate.quitting.unfinishedWork = { [studio, video] in studio.unfinishedWork(video: video) }
                }
                .background(WindowReader { [quitting = appDelegate.quitting] window in quitting.watch(window) })
                .task {
                    // Not while the window is still opening.
                    try? await Task.sleep(for: .seconds(30))
                    while !Task.isCancelled {
                        await studio.tidyLibrary()
                        try? await Task.sleep(for: .seconds(3 * 3600))
                    }
                }
                .task {
                    do {
                        ui.capabilities = try await NativeCapabilities.current()
                        capabilityStatus = "Availability reflects this Mac’s experimental media checks."
                    } catch {
                        capabilityStatus = "Some features need a local media capability check."
                    }
                }
        }
        .defaultSize(width: 1380, height: 850)
        .commands { ThemeGradeCommands(studio: studio, video: video, ui: ui) }

        Settings {
            settings.environment(ui)
        }

        Window("ThemeGrade Guide", id: "guide") {
            GuideView().environment(ui)
        }
        .defaultSize(width: 760, height: 620)

        Window("Keyboard Shortcuts", id: "shortcuts") {
            ShortcutsView()
        }
        .windowResizability(.contentSize)
    }

    private var workspace: some View {
        #if THEMEGRADE_PROVIDER_UI
        Workspace(studio: studio, video: video, cloud: cloud)
        #else
        Workspace(studio: studio, video: video)
        #endif
    }

    private var settings: some View {
        #if THEMEGRADE_PROVIDER_UI
        SettingsView(studio: studio, video: video, capabilityStatus: capabilityStatus, cloud: cloud)
        #else
        SettingsView(studio: studio, video: video, capabilityStatus: capabilityStatus)
        #endif
    }
}

struct Workspace: View {
    @Bindable var studio: Studio
    let video: VideoStudio
    #if THEMEGRADE_PROVIDER_UI
    let cloud: CloudSettingsModel
    #endif
    @Environment(WorkspaceUI.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Preference.experimental) private var experimental = false
    @AppStorage(Preference.technical) private var technical = false
    @State private var library = Library.projects
    @State private var name = ""
    @State private var rename: ThemeRecord?
    @State private var renamingProject: ProjectRecord?
    @State private var inspectedTheme: ThemeRecord?
    @State private var exportingTheme: ThemeRecord?
    @State private var nameAction: NameAction?
    @State private var reviewRemember = false
    @State private var search = ""
    @State private var windowDrop = false
    @State private var keys = ViewerKeys()

    enum Library: String, CaseIterable { case projects = "Projects", themes = "Themes" }
    enum NameAction: String {
        case project = "New Project", theme = "New Theme", rename = "Rename Theme", renameProject = "Rename Project"
    }

    private var showsVideo: Bool { studio.asset?.mediaKind == .video }
    private var errorMessage: String {
        [studio.error, video.issue].compactMap { $0 }.joined(separator: "\n\n")
    }

    private var layout: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if studio.pendingRemember != nil {
                HStack {
                    Label("A theme update didn’t finish.", systemImage: "exclamationmark.circle")
                        .font(.callout)
                    Spacer()
                    Button("Review…") { reviewRemember = true }
                    Button("Dismiss") { studio.dismissRemember() }
                }.padding(.horizontal, 16).padding(.vertical, 9)
                Divider()
            }
            HSplitView {
                if ui.showsLibrary {
                    sidebar.frame(minWidth: 200, idealWidth: 226, maxWidth: 246)
                }
                detail
            }
            if !showsVideo || studio.isBusy || studio.nativeExport != nil || studio.isImporting {
                Divider()
                statusBar
            }
        }
        .background { GeometryReader { proxy in
            Color.clear.onAppear { fitLibrary(to: proxy.size.width) }
                .onChange(of: proxy.size.width) { _, width in fitLibrary(to: width) }
        } }
        .onChange(of: ui.showsLibrary) { _, shown in if shown { ui.libraryAutoHidden = false } }
        // Photos and videos dropped anywhere on the window import like Import Photo or Import Video (N12).
        .dropDestination(for: URL.self) { urls, _ in
            studio.openFiles(urls, video: video)
        } isTargeted: { windowDrop = $0 }
        .modifier(DropHighlight(active: windowDrop, label: "Drop photos or a video to import"))
        .onAppear { keys.start(ui: ui, studio: studio) }
        .onDisappear { keys.stop() }
        .onChange(of: studio.clip?.id, initial: true) { video.synchronizeSelection() }
        .onChange(of: studio.clip?.workingGradeID) { video.synchronizeGrade() }
        .onDisappear { video.close() }
        .onExitCommand {
            guard !showsVideo else { return }
            let hadDraft = studio.draft != nil
            studio.cancelDraft()
            if hadDraft { studio.status = "Discarded unsaved changes." }
        }
    }

    var body: some View {
        @Bindable var ui = ui
        layout
        .disclosureGroupStyle(DeskDisclosureStyle())
        .draftRecovery(studio: studio, video: video)
        .photoBatches(studio: studio, video: video)
        .styles(studio: studio)
        .overlay(alignment: .bottom) { RemovalBar(studio: studio) }
        .sheet(isPresented: $ui.showsRecentlyDeleted) { RecentlyDeletedSheet(studio: studio) }
        .sheet(isPresented: $ui.mixingStyles) { StyleMixerSheet(studio: studio) }
        .sheet(isPresented: $ui.showsCommandSearch) {
            CommandSearchSheet(catalogue: CommandCatalogue(studio: studio, video: video, ui: ui, openWindow: { openWindow(id: $0) }))
        }
        .sheet(isPresented: $ui.showsCameraDevelopment) {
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
        .sheet(item: $exportingTheme) { theme in
            ThemeExportSheet(studio: studio, theme: theme).environment(ui)
        }
        .alert(nameAction?.rawValue ?? "Name", isPresented: Binding(
            get: { nameAction != nil }, set: { if !$0 { nameAction = nil } }
        )) {
            TextField("Name", text: $name)
            Button("Save") { submitName() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Is this photo sRGB?", isPresented: Binding(
            get: { studio.profileRequest != nil }, set: { _ in }
        )) {
            Button("Treat as sRGB") { studio.confirmSRGB() }
            Button("Always Treat as sRGB") {
                UserDefaults.standard.set(true, forKey: Preference.assumeSRGB)
                studio.confirmSRGB()
            }
            Button("Cancel", role: .cancel) { studio.declineProfile() }
        } message: {
            let count = (studio.profileRequest?.more.count ?? 0) + 1
            Text((count == 1 ? "This photo has no colour profile. " : "\(count) photos have no colour profile. ")
                 + "Most photos without one are sRGB. You can change “Always” later in Settings.")
        }
        .confirmationDialog("Finish the theme update?", isPresented: $reviewRemember, titleVisibility: .visible) {
            Button("Finish Update") { studio.resumeRemember() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Continue adding the saved example to the current theme. Existing versions keep their settings.")
        }
        .confirmationDialog("Teach \(studio.currentTheme?.name ?? "this theme")?", isPresented: $ui.confirmTeach,
                            titleVisibility: .visible) {
            Button("Teach Theme") { studio.rememberWorking() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This photo and its result become an example the theme uses for future matches in this project. Teaching also approves this version. Other versions don’t change.")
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
        if ui.showsOverview, studio.project != nil, !studio.clips.isEmpty {
            OverviewView(studio: studio, video: video)
        } else if showsVideo {
            #if THEMEGRADE_PROVIDER_UI
            VideoWorkspace(model: video, showsInspector: ui.showsInspector, cloud: cloud)
            #else
            VideoWorkspace(model: video, showsInspector: ui.showsInspector)
            #endif
        } else {
            StillWorkspace(studio: studio, video: video)
        }
    }

    private var topBar: some View {
        @Bindable var ui = ui
        return HStack(spacing: 12) {
            StudioMark()
            Text("ThemeGrade").font(.system(size: 17, weight: .semibold)).tracking(-0.4)
            Divider().frame(height: 22).padding(.horizontal, 4)
            Button { ui.showsLibrary.toggle() } label: { Image(systemName: "sidebar.left") }
                .help(ui.showsLibrary ? "Hide library (⌥⌘1)" : "Show library (⌥⌘1)")
                .accessibilityLabel(ui.showsLibrary ? "Hide library" : "Show library")
            if let project = studio.project {
                Text(project.name).lineLimit(1).fontWeight(.medium)
                if let asset = studio.asset {
                    Image(systemName: "chevron.right").font(Desk.micro).foregroundStyle(Desk.muted).accessibilityHidden(true)
                    Text(asset.name).lineLimit(1).truncationMode(.middle).foregroundStyle(Desk.muted)
                }
            }
            Spacer(minLength: 4)
            Menu {
                Button("Photo…") { studio.pickStill() }
                Button("Video…") { video.pick() }
                    .disabled(video.operation != nil)
                Button("Final Cut Timeline…") { video.pickFinalCutTimeline() }
                    .disabled(video.operation != nil)
                if experimental {
                    Divider()
                    Button("Develop Camera Media (Experimental)…") {
                        video.stop()
                        ui.showsCameraDevelopment = true
                    }
                    .disabled(video.operation != nil || studio.isImporting || studio.isBusy)
                }
            } label: { Label("Import", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 9).frame(height: 29)
                .background(Desk.raised, in: RoundedRectangle(cornerRadius: 6))
                .disabled(video.drawingMask || studio.isImporting)
                .help("Import a photo, video or Final Cut timeline")
            Button { studio.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .help(studio.recentRemoval == nil ? "Undo (⌘Z)" : "Put back what you removed (⌘Z)").accessibilityLabel("Undo")
                .disabled((studio.clip == nil && studio.recentRemoval == nil) || video.drawingMask || video.activeDraft != nil)
            Button { studio.history(redo: true) } label: { Image(systemName: "arrow.uturn.forward") }
                .help("Redo (⇧⌘Z)").accessibilityLabel("Redo").disabled(studio.clip == nil || video.drawingMask || video.activeDraft != nil)
            if showsVideo {
                Menu { VideoExportItems(video: video, capabilities: ui.capabilities) } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }.modifier(ExportMenuStyle(prominent: video.canExportVideo && studio.hasSavedGrade))
                    .disabled(!video.canExportVideo)
            } else {
                let videoExporting = video.operationJob?.method == "export"
                Menu { StillExportItems(studio: studio, capabilities: ui.capabilities) } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }.modifier(ExportMenuStyle(prominent: studio.exportIsProminent && !videoExporting))
                    .disabled(!studio.canExportStill || videoExporting)
                    .help(videoExporting ? "A video export is running." : studio.exportUnavailableReason ?? "Export the saved grade")
            }
            Button { ui.showsInspector.toggle() } label: { Image(systemName: "sidebar.right") }
                .help(ui.showsInspector ? "Hide inspector (⌥⌘2)" : "Show inspector (⌥⌘2)")
                .accessibilityLabel(ui.showsInspector ? "Hide inspector" : "Show inspector")
                .disabled(studio.asset == nil)
            Button { openWindow(id: "guide") } label: { Image(systemName: "questionmark.circle") }
                .help("ThemeGrade Guide").accessibilityLabel("ThemeGrade Guide")
            SettingsLink { Image(systemName: "gearshape") }
                .help("Settings (⌘,)").accessibilityLabel("Settings").disabled(video.drawingMask)
        }
        .buttonStyle(.plain).padding(.horizontal, 18).frame(height: 56).background(Desk.panel)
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
                Image(systemName: "magnifyingglass").foregroundStyle(Desk.muted).accessibilityHidden(true)
                TextField(library == .projects ? "Search projects and media" : "Search themes", text: $search)
                    .textFieldStyle(.plain)
                    .accessibilityLabel(library == .projects ? "Search projects and media" : "Search themes")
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
            if !studio.removedItems.isEmpty {
                Divider()
                Button { ui.showsRecentlyDeleted = true } label: {
                    Label("Recently Deleted  \(studio.removedItems.count)", systemImage: "trash")
                        .font(.callout).foregroundStyle(Desk.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 9).disabled(video.drawingMask)
            }
            if let theme = studio.currentTheme, library == .projects, studio.showsThemeFooter {
                Divider()
                Button { library = .themes; search = "" } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "swatchpalette").foregroundStyle(Desk.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            DeskCaption("Current theme")
                            Text(theme.name).fontWeight(.medium).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(Desk.micro).accessibilityHidden(true)
                    }.padding(14).contentShape(Rectangle())
                }.buttonStyle(.plain).help("The theme this project learns from. Click to change it.")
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
            ProjectRow(studio: studio, project: item,
                rename: { renamingProject = item; name = item.name; nameAction = .renameProject },
                busy: video.hasDraft(in: item.id) || studio.nativeExport?.ticket.projectID == item.id || video.operationJob?.projectID == item.id ||
                    (studio.project?.id == item.id && (studio.isBusy || studio.linkingExternalOriginal || video.operation != nil))) {
                BrowserRow(title: item.name, symbol: "folder", selected: studio.project?.id == item.id,
                           detail: video.hasDraft(in: item.id) ? "Unsaved video adjustments" : nil, truncation: .tail) {
                    studio.selectProject(item.id)
                }
            }
        }
        if projects.isEmpty {
            Text(search.isEmpty ? "Import a photo or video to create your first project." : "No matching projects.")
                .foregroundStyle(Desk.muted).font(.callout).padding(6)
        }
        if let timeline = studio.finalCutTimeline {
            Divider().padding(.vertical, 8)
            DeskCaption("Final Cut timeline")
            ForEach(timeline.items, id: \.elementPath) { item in
                finalCutTimelineRow(item).padding(.vertical, 4)
            }
            if timeline.hasConnectedAudio {
                DeskHint("Preview plays the picture clip’s own audio. Connected audio stays in the Final Cut timeline.")
                Button("Locate Original Final Cut Bundle…") { video.chooseFinalCutAudioBundle() }
                    .disabled(video.operation != nil)
            }
        }
        let timelineIDs = Set(studio.finalCutTimeline?.items.compactMap(\.clipInstanceID) ?? [])
        let clips = studio.clips.filter { !timelineIDs.contains($0.id) }
        if !clips.isEmpty {
            Divider().padding(.vertical, 8)
            DeskCaption("Media  \(clips.count)").padding(.leading, 5)
            MediaSelectionBar(studio: studio)
            ForEach(clips, id: \.id) { item in
                if let entry = studio.mediaLibrary[item.sourceAssetID], visible(entry.name) {
                    let selected = studio.clip?.id == item.id
                    let movie = entry.mediaKind == .video
                    let approved = item.acceptedGradeID == item.workingGradeID
                    let info = "\(movie ? "Video" : "Photo") · \(entry.width) × \(entry.height)"
                    let unsaved = video.controlDrafts[item.id] != nil
                    BrowserRow(title: entry.name, symbol: movie ? "film" : "photo", selected: selected,
                               detail: unsaved ? "Unsaved adjustments" : (approved ? "Approved · \(movie ? "Video" : "Photo")" : info),
                               thumbnail: (selected && !movie ? studio.originalImage : nil) ?? ui.thumbnails.image(for: entry)) {
                        ui.media.click(item.id, in: studio, order: clips.map(\.id))
                    }
                    .mediaMark(!selected && ui.media.marked.contains(item.id), name: entry.name) {
                        ui.media.toggle(item.id, in: studio)
                    }
                    .contextMenu { MediaRowMenu(studio: studio, video: video, ui: ui, clipID: item.id, movie: movie, open: selected) }
                    .task(id: "\(entry.sha256) \(ui.thumbnails.generation)") {
                        await ui.thumbnails.load(entry, from: studio.coordinator.map(Studio.SourceLibrary.init))
                    }
                }
            }
        }
    }

    @ViewBuilder private var themeRows: some View {
        let items = studio.themes.filter { visible($0.name) }
        DeskCaption("Themes  \(items.count)").padding(.leading, 5)
        DeskHint("A theme collects the looks you teach it. Click one to use it for this project.").padding(.horizontal, 5)
        if items.isEmpty { Text("No matching themes.").font(.callout).foregroundStyle(Desk.muted) }
        ForEach(items, id: \.id) { item in
            HStack {
                BrowserRow(title: item.name, symbol: item.archived ? "archivebox" : "swatchpalette",
                           selected: item.id == studio.currentTheme?.id,
                           detail: item.id == studio.currentTheme?.id ? "Current theme" : nil, truncation: .tail) { studio.pinTheme(item.id) }
                    .disabled(item.archived || studio.project == nil)
                Menu {
                    Button("Show Versions and Examples…") { inspectedTheme = item }
                    Button("Rename…") { rename = item; name = item.name; nameAction = .rename }
                    Button(item.archived ? "Unarchive" : "Archive") { studio.archiveTheme(item) }
                    Button("Duplicate Confirmed Rules") { studio.duplicateTheme(item) }
                    Divider()
                    Button("Export Theme…") { exportingTheme = item }
                    Divider()
                    let users = studio.projects.filter { $0.themeID == item.id }
                    Button(users.isEmpty ? "Delete Theme" : "Delete Theme (used by \(users.count == 1 ? "“\(users[0].name)”" : "\(users.count) projects"))",
                           role: .destructive) { studio.removeTheme(item) }
                        .disabled(!users.isEmpty)
                } label: { Label("Theme actions for \(item.name)", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Theme actions for \(item.name)")
            }
        }
    }

    @ViewBuilder
    private func finalCutTimelineRow(_ item: ImportedFCPXMLTimeline.Item) -> some View {
        if let clipID = item.clipInstanceID, let clip = studio.clips.first(where: { $0.id == clipID }) {
            Button {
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
                        .font(.caption).foregroundStyle(Desk.muted)
                    if let source = item.nativeSourceRange, let asset = item.xmlAssetID {
                        Text("\(asset) · Source \(finalCutRange(source))")
                            .font(.caption).foregroundStyle(Desk.muted)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
        } else {
            Label("Gap · \(finalCutRange(item.timelineRange))", systemImage: "rectangle.dashed")
                .font(.caption).foregroundStyle(Desk.muted)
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
            if studio.isImporting {
                WorkspaceActivityIndicator()
                Text(studio.importRun.map { "Importing photo \($0.current) of \($0.total)…" } ?? "Preparing photo…")
                Button("Cancel Import") { studio.cancelImport() }
            }
            if studio.nativeExport != nil {
                WorkspaceActivityIndicator()
                Text("Exporting…")
                Button("Cancel Export") { studio.cancelExport() }
            }
            if video.operation != nil && !showsVideo {
                WorkspaceActivityIndicator()
                Text(video.status).lineLimit(1)
                Button("Cancel Video Job") { video.cancel() }
            }
            if ui.media.batchHidden, studio.photoBatch != nil {
                if studio.photoBatch?.isRunning == true { WorkspaceActivityIndicator() }
                HiddenBatchStatus(studio: studio, media: ui.media)
                if studio.photoBatch?.isRunning == true { Button("Cancel") { studio.cancelAnalysis() } }
            } else if studio.isBusy || (studio.nativeExport == nil && video.operation == nil && !studio.isImporting) {
                if studio.isBusy || studio.linkingExternalOriginal { WorkspaceActivityIndicator() }
                Text(studio.status.isEmpty ? "Ready" : studio.status).lineLimit(1).help(studio.status)
                if studio.isBusy { Button("Cancel") { studio.cancelAnalysis() } }
            }
            Spacer()
            if technical {
                if !showsVideo && !studio.diagnosticCounts.isEmpty {
                    Text(studio.diagnosticCounts).monospacedDigit()
                    Text(studio.fullResolution ? "Source pixels" : "sRGB preview")
                }
                Text(studio.renderBackendLabel)
                Circle().fill(studio.renderer == nil ? Color.orange : Desk.accent).frame(width: 6, height: 6)
            } else if studio.renderer == nil {
                Label("Slower preview: graphics acceleration is unavailable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }.font(.caption).foregroundStyle(Desk.muted).padding(.horizontal, 14).padding(.vertical, 8).background(Desk.panel)
        // VoiceOver users cannot see the status bar change, so say each new message once it settles.
        .task(id: studio.status) {
            guard !studio.status.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            AccessibilityNotification.Announcement(studio.status).post()
        }
    }

    private func fitLibrary(to width: CGFloat) { ui.fitLibrary(toWindowWidth: width) }

    private func submitName() {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        switch nameAction {
        case .project: studio.createProject(value)
        case .theme: studio.createTheme(value)
        case .rename: if let rename { studio.renameTheme(rename, name: value) }
        case .renameProject: if let renamingProject { studio.renameProject(renamingProject, name: value) }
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
                throw ContractError.unsupported("Replay needs an approved photo in the current theme.")
            }
            let grade = try state.grade(id: example.gradeID)
            if let ownClip = clips.first(where: { $0.id == grade.clipID }) {
                selectClip(ownClip.id)
                clearApprovedExampleReplay()
                viewerMode = .result
                previewVersion(example.gradeID)
            } else {
                let replay = try state.recipe(gradeID: example.gradeID)
                guard let source = try? Studio.SourceLibrary(state).readStillPreview(state.asset(id: grade.sourceAssetID)) else {
                    // The photo was deleted or can't be found, but its result was kept for the theme.
                    let result = try StillMedia.open(state.artifact(digest: example.resultPreviewDigest))
                    approvedExampleImage = try StillMedia.displayImage(result.rgba, width: result.width, height: result.height)
                    viewerMode = .approvedExample
                    status = "The original photo isn’t available, so this is the saved small picture of the example."
                    return
                }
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
