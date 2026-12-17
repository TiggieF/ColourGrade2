import AppKit
import SwiftUI
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers

struct ManagedCopySettings: View {
    let studio: Studio
    @AppStorage(Preference.technical) private var technical = false
    @State private var projects: [ProjectRecord]?
    @State private var selectedProjectID: UUID?
    @State private var copies: [ManagedCopyRetirementCandidate]?
    @State private var pending: Confirmation?
    @State private var operation: String?
    @State private var message: String?
    @State private var error: String?

    private struct Confirmation {
        let project: ProjectRecord
        let copy: ManagedCopyRetirementCandidate
        let commandID = ProjectCoordinator.newID()
    }

    private var selectedProject: ProjectRecord? {
        projects?.first { $0.id == selectedProjectID }
    }

    var body: some View {
        Section("Copies from Removed Projects") {
            Text("Photos copied into the library stay after you remove their project. To free that space, open the photo first and choose Link External Original… from the link button in the toolbar, then remove the project and delete the copy here.")
                .font(.caption).foregroundStyle(Desk.muted)
            if let projects, !projects.isEmpty {
                Picker("Removed project", selection: $selectedProjectID) {
                    Text("Choose a project").tag(Optional<UUID>.none)
                    ForEach(projects) { project in
                        Text(projectLabel(project)).tag(Optional(project.id))
                    }
                }
                .onChange(of: selectedProjectID) {
                    copies = nil
                    message = nil
                    error = nil
                }
                Button("Show Library Copies") {
                    if let selectedProject { checkCopies(for: selectedProject) }
                }
                .disabled(selectedProject == nil)
                if let copies, let selectedProject {
                    if copies.isEmpty { Text("This project has no photo copies in the library.") }
                    ForEach(copies, id: \.assetID) { copy in
                        copyRow(copy, project: selectedProject)
                    }
                }
            }
            if projects?.isEmpty == true && error == nil { Text("No removed projects.") }
            if let operation {
                ProgressView(operation).controlSize(.small)
            } else if projects == nil && error == nil {
                ProgressView("Loading removed projects…").controlSize(.small)
            }
            if let message { Text(message) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .disabled(operation != nil)
        .task(id: studio.projects.map(\.id)) { await reloadProjects() }
        .alert("Delete Library Copy?", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { reviewed in
            Button("Delete Copy", role: .destructive) { retire(reviewed) }
            Button("Cancel", role: .cancel) {}
        } message: { reviewed in
            Text("Delete the library’s copy of “\(reviewed.copy.displayName)” from “\(projectLabel(reviewed.project))” to free \(fileSize(reviewed.copy))? This can’t be undone. Your original file outside the library isn’t touched.")
        }
    }

    private func copyRow(_ copy: ManagedCopyRetirementCandidate, project: ProjectRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(copy.displayName).font(.headline)
            LabeledContent("Size", value: fileSize(copy))
            if technical {
                LabeledContent("Source SHA-256", value: copy.sourceSHA256).textSelection(.enabled)
            }
            if let reason = copy.blockReason {
                Text("Kept. \(Self.plainReason(reason))").foregroundStyle(Desk.muted)
                if technical { Text(reason).font(.caption).foregroundStyle(Desk.muted) }
            } else {
                Text("Can be deleted. The original file is linked.")
                Button("Delete Copy…") { pending = Confirmation(project: project, copy: copy) }
                    .accessibilityLabel("Delete the library copy of \(copy.displayName)")
            }
        }
        .padding(.vertical, 3)
    }

    private func projectLabel(_ project: ProjectRecord) -> String {
        if projects?.contains(where: { $0.id != project.id && $0.name == project.name }) == true {
            return "\(project.name) (\(project.id.uuidString.suffix(8)))"
        }
        return project.name
    }

    /// The block reasons name database records; people need to know why the copy stays and whether that can change.
    static func plainReason(_ reason: String) -> String {
        let text = reason.lowercased()
        if text.contains("relink the source") { return "Its original file wasn’t linked before the project was removed, so this copy is the only one." }
        if text.contains("approved") || text.contains("evidence") { return "An approved grade or theme example uses this photo." }
        if text.contains("reference") || text.contains("another project") { return "Another project or a reference uses this photo." }
        if text.contains("predates") || text.contains("migrated library") { return "It was added by an older version of ThemeGrade." }
        if text.contains("job") || text.contains("workflow") || text.contains("retirement must finish") { return "A task that may use it hasn’t finished. Try again later." }
        if text.contains("still originals") { return "Only photo copies can be deleted here." }
        if text.contains("cannot be proven") {
            return "This library holds files ThemeGrade can’t yet trace back to their photos, so every copy is kept to be safe."
        }
        return "Something else in the library still uses it."
    }

    private func fileSize(_ copy: ManagedCopyRetirementCandidate) -> String {
        copy.byteLength.formatted(.byteCount(style: .file))
    }

    private func reloadProjects() async {
        do {
            let loaded = try await withManagedCopyLibrary(studio.coordinator) { try $0.removedProjects() }
            try Task.checkCancellation()
            projects = loaded
            if selectedProject == nil { selectedProjectID = nil }
        } catch is CancellationError {
            return
        } catch {
            projects = nil
            copies = nil
            self.error = error.localizedDescription
        }
    }

    private func checkCopies(for project: ProjectRecord) {
        copies = nil
        work("Checking library copies…") {
            let candidates = try await withManagedCopyLibrary(studio.coordinator) {
                try $0.managedCopiesForRetirement(projectID: project.id)
            }
            if selectedProjectID == project.id { copies = candidates }
        }
    }

    private func retire(_ reviewed: Confirmation) {
        copies = nil
        work("Deleting the copy…") {
            try await withManagedCopyLibrary(studio.coordinator) {
                try $0.retireManagedCopy(projectID: reviewed.project.id, confirmed: reviewed.copy,
                                         commandID: reviewed.commandID)
            }
            message = "Deleted the library copy of “\(reviewed.copy.displayName)”."
        }
    }

    private func work(_ operation: String, _ action: @escaping @MainActor () async throws -> Void) {
        self.operation = operation
        message = nil
        error = nil
        Task {
            defer { self.operation = nil }
            do { try await action() }
            catch { self.error = error.localizedDescription }
        }
    }
}

extension Studio {
    func linkExternalStillOriginal() {
        guard !linkingExternalOriginal, let project, let asset, let clip, asset.mediaKind == .still else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = StillMedia.importTypes
        panel.allowsMultipleSelection = false
        panel.message = "Choose this photo’s original file outside the ThemeGrade library. It must be the same, unedited file."
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self, self.project?.id == project.id, self.clip?.id == clip.id else { return }
            linkingExternalOriginal = true
            status = "Checking the original file…"
            Task {
                defer { linkingExternalOriginal = false }
                do {
                    try await withManagedCopyLibrary(coordinator) {
                        try $0.linkExternalStillOriginal(project: project, assetID: asset.id, url: url)
                    }
                } catch {
                    status = "Couldn’t link the original file."
                    self.error = error.localizedDescription
                    return
                }

                status = "Linked the original file “\(url.lastPathComponent)”."
                do {
                    try refreshAfterExternalStillLink(projectID: project.id, assetID: asset.id)
                } catch {
                    self.error = "The original file is linked, but the photo couldn’t be shown again. Open it from the media list. \(error.localizedDescription)"
                }
            }
        }
    }

    private func refreshAfterExternalStillLink(projectID: UUID, assetID: UUID) throws {
        guard let coordinator else { throw PersistenceError.missing("Library") }
        projects = try coordinator.projects()
        guard project?.id == projectID else { return }
        guard let updated = projects.first(where: { $0.id == projectID }) else {
            throw PersistenceError.missing("Project")
        }
        if updated != project || (asset?.id == assetID && preview == nil) {
            try refreshProject(choose: clip?.id)
        }
    }
}

// Only the maintenance-locked operations below cross to the background task. They use
// the original coordinator so an open review keeps its pinned library-directory identity.
private struct ManagedCopyLibrary: @unchecked Sendable {
    private let coordinator: ProjectCoordinator

    init(_ coordinator: ProjectCoordinator) { self.coordinator = coordinator }

    func removedProjects() throws -> [ProjectRecord] {
        try coordinator.removedProjects()
    }

    func managedCopiesForRetirement(projectID: UUID) throws -> [ManagedCopyRetirementCandidate] {
        try coordinator.managedCopiesForRetirement(projectID: projectID)
    }

    func retireManagedCopy(projectID: UUID, confirmed: ManagedCopyRetirementCandidate, commandID: UUID) throws {
        try coordinator.retireManagedCopy(projectID: projectID, confirmed: confirmed, commandID: commandID)
    }

    func linkExternalStillOriginal(project: ProjectRecord, assetID: UUID, url: URL) throws {
        _ = try coordinator.linkExternalStillOriginal(projectID: project.id, expectedRevision: project.revision,
                                                       assetID: assetID, url: url)
    }
}

@MainActor
private func withManagedCopyLibrary<Result: Sendable>(
    _ coordinator: ProjectCoordinator?, _ action: @escaping @Sendable (ManagedCopyLibrary) throws -> Result
) async throws -> Result {
    guard let coordinator else { throw PersistenceError.missing("Library") }
    let library = ManagedCopyLibrary(coordinator)
    return try await Task.detached(priority: .userInitiated) { try action(library) }.value
}
