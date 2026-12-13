import AppKit
import SwiftUI
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers

struct ManagedCopySettings: View {
    let studio: Studio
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
        Section("Managed Source Copies") {
            Text("Link an external original from the still viewer before removing its project.")
                .font(.caption).foregroundStyle(Desk.muted)
            if let projects, !projects.isEmpty {
                Picker("Removed Project", selection: $selectedProjectID) {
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
                Button("Check Managed Copies") {
                    if let selectedProject { checkCopies(for: selectedProject) }
                }
                .disabled(selectedProject == nil)
                if let copies, let selectedProject {
                    if copies.isEmpty { Text("No managed source copies to review for this project.") }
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
        .alert("Remove Managed Source Copy?", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { reviewed in
            Button("Remove Managed Copy", role: .destructive) { retire(reviewed) }
            Button("Cancel", role: .cancel) {}
        } message: { reviewed in
            Text("Permanently remove the library copy of “\(reviewed.copy.displayName)” from “\(projectLabel(reviewed.project))”? Size: \(fileSize(reviewed.copy)). The verified external original and saved project evidence will be kept.")
        }
    }

    private func copyRow(_ copy: ManagedCopyRetirementCandidate, project: ProjectRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(copy.displayName).font(.headline)
            LabeledContent("Size", value: fileSize(copy))
            LabeledContent("Source SHA-256", value: copy.sourceSHA256).textSelection(.enabled)
            if let reason = copy.blockReason {
                Text("Removal blocked. \(reason)")
            } else {
                Text("Eligible for removal")
                Button("Review Removal…") { pending = Confirmation(project: project, copy: copy) }
                    .accessibilityLabel("Review removal of \(copy.displayName)")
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
        work("Checking managed copies…") {
            let candidates = try await withManagedCopyLibrary(studio.coordinator) {
                try $0.managedCopiesForRetirement(projectID: project.id)
            }
            if selectedProjectID == project.id { copies = candidates }
        }
    }

    private func retire(_ reviewed: Confirmation) {
        copies = nil
        work("Removing managed copy…") {
            try await withManagedCopyLibrary(studio.coordinator) {
                try $0.retireManagedCopy(projectID: reviewed.project.id, confirmed: reviewed.copy,
                                         commandID: reviewed.commandID)
            }
            message = "Removed the managed copy of “\(reviewed.copy.displayName)”."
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
        panel.message = "Choose the original still outside the ThemeGrade library. Its bytes must exactly match the imported source."
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self, self.project?.id == project.id, self.clip?.id == clip.id else { return }
            linkingExternalOriginal = true
            status = "Verifying external original…"
            Task {
                defer { linkingExternalOriginal = false }
                do {
                    try await withManagedCopyLibrary(coordinator) {
                        try $0.linkExternalStillOriginal(project: project, assetID: asset.id, url: url)
                    }
                } catch {
                    status = "External original link failed."
                    self.error = error.localizedDescription
                    return
                }

                status = "Linked the verified external original “\(url.lastPathComponent)”."
                do {
                    try refreshAfterExternalStillLink(projectID: project.id, assetID: asset.id)
                } catch {
                    self.error = "The external original was linked. The workspace could not refresh. \(error.localizedDescription)"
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
        if updated != project || (asset?.id == assetID && photo == nil) {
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
