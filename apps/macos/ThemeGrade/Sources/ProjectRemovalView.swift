import SwiftUI
import ThemeGradePersistence

/// A project in the sidebar with its actions in a ⋯ menu and on right-click (N12).
struct ProjectRow<Row: View>: View {
    let studio: Studio
    let project: ProjectRecord
    let rename: () -> Void
    let busy: Bool
    @ViewBuilder let row: () -> Row
    @State private var confirmation: ProjectRecord?

    var body: some View {
        HStack(spacing: 4) {
            row().contextMenu { actions }
            Menu { actions } label: {
                Image(systemName: "ellipsis.circle")
                    .accessibilityLabel("Actions for \(project.name)")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .alert("Remove Project?", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { reviewed in
            Button("Remove Project", role: .destructive) { studio.removeProject(reviewed) }
                .disabled(busy)
            Button("Cancel", role: .cancel) {}
        } message: { reviewed in
            Text("“\(reviewed.name)” will be removed from the library. Your original files aren’t touched, themes keep anything taught from this project, and photos copied into the library stay until you delete them in Settings → Storage.")
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Rename…") { rename() }
        Divider()
        Button("Remove Project…", role: .destructive) { confirmation = project }
            .disabled(busy)
    }
}

/// Right-click actions for a photo or video in the media list (N12). Actions on a photo that isn't open
/// open it first and run once it has loaded.
struct MediaRowMenu: View {
    let studio: Studio
    let video: VideoStudio
    let ui: WorkspaceUI
    let clipID: UUID
    let movie: Bool
    let open: Bool

    var body: some View {
        if !open { Button("Open") { studio.selectClip(clipID) } }
        Button("Reveal in Finder") { studio.revealOriginal(of: clipID) }
        Divider()
        if movie {
            if open {
                Menu("Export") { VideoExportItems(video: video, capabilities: ui.capabilities) }
                    .disabled(!video.canExportVideo)
            }
        } else {
            Menu("Export") {
                Button("PNG, 16-bit…") { whenReady { studio.exportStill(.png) } }
                Button("JPEG…") { whenReady { studio.exportStill(.jpeg) } }
            }.disabled(studio.nativeExport != nil || studio.isBusy || (open && !studio.canExportStill))
            Button("Copy Grade") { studio.copyGrade(from: clipID) }
                .disabled(studio.copyGradeBlocker(clipID) != nil)
            Button("Paste Grade") { studio.pasteGrade(to: clipID) }
                .disabled(studio.pasteGradeBlocker(clipID) != nil || studio.copiedGrade?.sourceClipID == clipID)
            Divider()
            Button("Link External Original…") { whenReady { studio.linkExternalStillOriginal() } }
                .disabled(studio.isBusy || studio.linkingExternalOriginal)
        }
    }

    private func whenReady(_ action: @escaping @MainActor () -> Void) {
        studio.whenPhotoReady(clipID, action)
    }
}

extension Studio {
    func renameProject(_ reviewed: ProjectRecord, name: String) {
        perform { coordinator in
            let current = try coordinator.project(id: reviewed.id)
            let renamed = try coordinator.renameProject(projectID: current.id, expectedRevision: current.revision, name: name)
            if project?.id == renamed.id { project = renamed }
            refreshLibrary()
            status = "Renamed the project to “\(renamed.name)”."
        }
    }

    func removeProject(_ reviewed: ProjectRecord) {
        perform { coordinator in
            defer { refreshLibrary() }
            _ = try coordinator.removeProject(projectID: reviewed.id, expectedRevision: reviewed.revision)
            finalCutAudioBundles[reviewed.id] = nil
            if project?.id == reviewed.id {
                cancelAnalysis()
                project = nil
                clips = []
                finalCutTimeline = nil
                profileRequest = nil
                pendingRemember = nil
                clearClip()
                clearReferenceDisplay()
                refreshExamples()
            }
            status = "Removed “\(reviewed.name)” from the library."
        }
    }
}
