import SwiftUI
import ThemeGradePersistence

/// A project in the sidebar with its actions in a ⋯ menu and on right-click (N12).
struct ProjectRow<Row: View>: View {
    let studio: Studio
    let project: ProjectRecord
    let rename: () -> Void
    let busy: Bool
    @ViewBuilder let row: () -> Row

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
    }

    @ViewBuilder private var actions: some View {
        Button("Rename…") { rename() }
        Divider()
        Button("Remove Project", role: .destructive) { studio.removeProject(project) }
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
        }
        Button("Copy Grade") { studio.copyGrade(from: clipID, video: video) }
            .disabled(studio.copyGradeBlocker(clipID, video: video) != nil)
        Button("Paste Grade") { studio.pasteGrade(to: clipID, video: video) }
            .disabled(studio.pasteGradeBlocker(clipID, video: video) != nil || studio.copiedGrade?.sourceClipID == clipID)
        Divider()
        let selected = ui.media.ids(in: studio), together = selected.count > 1 && selected.contains(clipID)
        Button(together ? "Remove \(selected.count) Selected" : "Remove", role: .destructive) {
            ui.media.remove(together ? selected : [clipID], in: studio)
        }.disabled(studio.mediaRemovalBlocker(together ? selected : [clipID], video: video) != nil)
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

}
