import SwiftUI
import ThemeGradePersistence

struct ProjectRemovalButton: View {
    let studio: Studio
    let project: ProjectRecord
    let rename: () -> Void
    let busy: Bool
    @State private var confirmation: ProjectRecord?

    var body: some View {
        Menu {
            Button("Rename…") { rename() }
            Divider()
            Button("Remove Project…", role: .destructive) { confirmation = project }
                .disabled(busy)
        } label: {
            Image(systemName: "ellipsis.circle")
                .accessibilityLabel("Actions for \(project.name)")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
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
