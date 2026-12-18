import AppKit
import SwiftUI
import ThemeGradePersistence

/// Settings → Storage: what takes up space, with a button beside each part, and backups (N23).
struct StorageSettings: View {
    let studio: Studio
    let video: VideoStudio
    @Environment(WorkspaceUI.self) private var ui
    @AppStorage(Preference.weeklyBackups) private var weeklyBackups = true
    @State private var total: Int64?
    @State private var removed: Int64?
    @State private var projectSizes: [UUID: Int64] = [:]
    @State private var exportRecords = 0
    @State private var copies: [StoredConversion] = []
    @State private var missing: [String] = []
    @State private var backups: [LibraryCopy] = []
    @State private var question: Question?
    @State private var work: Work?
    @State private var message: String?

    private struct Work {
        let title: String
        let task: Task<Void, Never>
    }

    private enum Question: Identifiable {
        case empty, deleteBackup(LibraryCopy), restore(URL, String), quit
        var id: String {
            switch self {
            case .empty: "empty"
            case .deleteBackup(let copy): "delete \(copy.id)"
            case .restore(let url, _): "restore \(url)"
            case .quit: "quit"
            }
        }
    }

    var body: some View {
        Form {
            if let work {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(work.title)
                    Spacer()
                    Button("Cancel") { work.task.cancel() }
                }
            } else if let message {
                Label(message, systemImage: "info.circle").textSelection(.enabled)
            }
            library
            if !studio.projects.isEmpty { projects }
            if !copies.isEmpty { phonePhotos }
            originals
            backupSection
            previews
        }
        .formStyle(.grouped)
        .disabled(studio.isEmptying)
        .task(id: LibraryState(studio)) { await measure() }
        .confirmationDialog(title, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                            titleVisibility: .visible, presenting: question) { asked in
            switch asked {
            case .empty: Button("Delete All for Good", role: .destructive) { studio.empty(.everything) }
            case .deleteBackup(let copy): Button("Delete Backup", role: .destructive) { delete(copy) }
            case .restore(let url, _): Button("Restore") { restore(url) }
            case .quit: Button("Quit ThemeGrade") { NSApp.terminate(nil) }
            }
            Button(asked.id == "quit" ? "Later" : "Cancel", role: .cancel) {}
        } message: { asked in
            switch asked {
            case .empty:
                Text("This can’t be undone. Your original files stay where they are. Backups keep what was in them until newer ones replace them.")
            case .deleteBackup: Text("This can’t be undone. Your library stays as it is.")
            case .restore:
                Text("Everything in ThemeGrade goes back to how it was then, the next time it opens. The library you have now is kept below, so you can change your mind.")
            case .quit: Text("The backup is ready. It takes your library’s place the next time you open ThemeGrade.")
            }
        }
    }

    private var title: String {
        switch question {
        case .empty: "Delete \(studio.removedItems.count == 1 ? "it" : "\(studio.removedItems.count) things") for good?"
        case .deleteBackup(let copy): "Delete the backup from \(copy.date.formatted(date: .abbreviated, time: .shortened))?"
        case .restore(_, let name): "Restore \(name)?"
        case .quit: "Quit now to restore?"
        case nil: ""
        }
    }

    // MARK: Sections

    private var library: some View {
        Section("Library") {
            LabeledContent("In all", value: size(total))
            LabeledContent("Recently Deleted · \(studio.removedItems.count)") {
                HStack {
                    Text(studio.removedItems.isEmpty ? "Empty" : size(removed)).foregroundStyle(Desk.muted)
                    Button("Show") { ui.showsRecentlyDeleted = true; NSApp.mainWindow?.makeKeyAndOrderFront(nil) }
                    Button("Empty Now…") { question = .empty }
                }.disabled(studio.removedItems.isEmpty)
            }
            LabeledContent("Records of exports · \(exportRecords)") {
                Button("Clear") { clearExportRecords() }.disabled(exportRecords == 0)
            }.help("Which grade went into which exported file. Your exported files aren’t touched.")
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([studio.root]) }
                Spacer()
            }
            hint("The library holds your grades, areas, styles and themes. Photos and videos stay where they are on your Mac.")
        }
    }

    private var projects: some View {
        Section("Projects") {
            ForEach(studio.projects.sorted { (projectSizes[$0.id] ?? 0, $1.name) > (projectSizes[$1.id] ?? 0, $0.name) }) { project in
                LabeledContent(project.name) {
                    HStack {
                        Text(size(projectSizes[project.id])).foregroundStyle(Desk.muted).monospacedDigit()
                        Button("Remove") { studio.removeProject(project) }
                            .accessibilityLabel("Remove \(project.name)")
                            .disabled(studio.isBusy || studio.nativeExport != nil || video.operation != nil || video.hasDraft(in: project.id))
                    }
                }
            }
            hint("What emptying Recently Deleted would free after you remove a project. Parts that a theme, a style or another project uses aren’t counted.")
        }
    }

    private var phonePhotos: some View {
        Section("Copies of phone photos") {
            LabeledContent(copies.count == 1 ? "1 photo" : "\(copies.count) photos", value: size(copies.reduce(0) { $0 + $1.copyBytes }))
            HStack {
                Button("Use My Originals…") { useOriginals() }.disabled(work != nil)
                Spacer()
            }
            hint("ThemeGrade 0.2 kept a large copy of every phone photo. Choose the folder with your originals, and ThemeGrade uses those instead. A copy goes only when its original gives exactly the same picture.")
        }
    }

    private var originals: some View {
        Section("Moved originals") {
            LabeledContent("Missing", value: missing.isEmpty ? "None" : "\(missing.count)")
            HStack {
                Button("Find Originals…") { studio.chooseFolderForOriginals() }.disabled(missing.isEmpty || studio.findingOriginals)
                if studio.findingOriginals { ProgressView().controlSize(.small) }
                Spacer()
            }
            hint(missing.isEmpty ? "If you move or rename your photos and videos, ThemeGrade can find them again."
                 : "Choose the folder you moved them to. ThemeGrade finds them by their content, also after renaming.")
        }
    }

    private var backupSection: some View {
        Section("Backups") {
            Toggle("Back up every week", isOn: $weeklyBackups)
            if let issue = studio.backupIssue { Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if studio.restoreWaits {
                HStack {
                    Label("A backup takes your library’s place the next time ThemeGrade opens.", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Button("Keep This Library") { studio.cancelRestoring() }
                }
            }
            ForEach(backups) { copy in
                LabeledContent {
                    HStack {
                        Button("Restore…") { question = .restore(copy.url, "the backup from \(copy.date.formatted(date: .abbreviated, time: .shortened))") }
                        Button("Delete…") { question = .deleteBackup(copy) }
                    }.disabled(work != nil)
                } label: {
                    Text(copy.date.formatted(date: .abbreviated, time: .shortened))
                    Text(copy.kind.rawValue).font(.caption).foregroundStyle(Desk.muted)
                }
            }
            HStack {
                Button("Back Up Now") { backUp() }
                Button("Restore from Another Place…") { chooseBackup() }
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([LibraryCopy.folder(for: studio.root)]) }
                    .disabled(backups.isEmpty)
            }.disabled(work != nil)
            hint("A backup holds your whole library, but not your original photos and videos. ThemeGrade keeps the last \(Studio.weeklyBackupsKept) weekly ones. They are on this Mac, so use File → Back Up Library… to save one on another disk.")
        }
    }

    private var previews: some View {
        Section("Previews") {
            LabeledContent("In memory now", value: Int64(video.previewCacheBufferBytes + ui.thumbnails.byteCount + ui.tiles.byteCount).formatted(.byteCount(style: .memory)))
            HStack {
                Button("Clear Previews") {
                    video.clearPreviewCache()
                    ui.thumbnails.clear()
                    ui.tiles.clear()
                    studio.versionThumbnails = [:]
                }
                Spacer()
            }
            hint("Small pictures, and the Overview’s tiles, are kept only in memory, up to \(Int64(MediaThumbnails.byteLimit + GradedTiles.byteLimit).formatted(.byteCount(style: .memory))) together, and made again when needed.")
        }
    }

    private func hint(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(Desk.muted) }

    private func size(_ bytes: Int64?) -> String { bytes?.formatted(.byteCount(style: .file)) ?? "Measuring…" }

    // MARK: Work

    /// Anything that changes what is measured here.
    private struct LibraryState: Equatable {
        let projects: [ProjectRecord], removed: [RemovedItem], isEmptying: Bool, found: Int

        @MainActor init(_ studio: Studio) {
            (projects, removed, isEmptying, found) = (studio.projects, studio.removedItems, studio.isEmptying, studio.originalsFound)
        }
    }

    private func measure() async {
        guard !studio.isEmptying else { return }
        backups = LibraryCopy.all(for: studio.root)
        studio.restoreWaits = ProjectCoordinator.isRestoringPrepared(to: studio.root)
        total = try? await studio.inBackground { try $0.coordinator.librarySpace() + StorageSettings.size(of: studio.root.appending(path: CameraDevelopment.folderName)) }
        exportRecords = (try? await studio.inBackground { try $0.coordinator.exportRecordCount() }) ?? 0
        copies = (try? await studio.inBackground { try $0.coordinator.storedConversions() }) ?? []
        missing = (try? await studio.inBackground { try $0.coordinator.missingOriginalNames() }) ?? []
        removed = await studio.spaceToFree(.everything)
        let keeping = studio.filesInUse
        // One at a time, so the window's own work gets its turn in between.
        for project in studio.projects {
            guard !Task.isCancelled else { return }
            projectSizes[project.id] = try? await studio.inBackground(.utility) { try $0.coordinator.space(ofProject: project.id, keeping: keeping) }
        }
    }

    nonisolated static func size(of folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
    }

    private func start(_ title: String, _ action: @escaping @MainActor () async throws -> String?) {
        guard work == nil else { return }
        message = nil
        work = Work(title: title, task: Task {
            do { message = try await action() } catch is CancellationError { message = "Stopped." } catch { message = error.localizedDescription }
            work = nil
            await measure()
        })
    }

    private func clearExportRecords() {
        let keeping = studio.filesInUse
        start("Clearing the records…") {
            let freed = try await studio.inBackground { try $0.coordinator.purge(.exportRecords, keeping: keeping).freedBytes }
            return "Cleared the records of exports. This freed \(freed.formatted(.byteCount(style: .file)))."
        }
    }

    private func useOriginals() {
        studio.chooseFolder("Choose the folder with your original phone photos. Folders inside it are searched too.") { folder in
            start("Comparing your originals with the copies…") {
                let result = try await studio.inBackground { try $0.useOriginals(in: folder) }
                var parts = [result.replaced == 0 ? "No copy was replaced." :
                    "Replaced \(result.replaced == 1 ? "1 copy" : "\(result.replaced) copies") and freed \(result.freedBytes.formatted(.byteCount(style: .file)))."]
                if !result.notFound.isEmpty {
                    parts.append(result.notFound.count == 1 ? "The original of “\(result.notFound[0])” isn’t there." : "\(result.notFound.count) originals aren’t there.")
                }
                if let reason = result.kept.first {
                    parts.append((result.kept.count == 1 ? "1 copy stays" : "\(result.kept.count) copies stay") + ": \(reason)")
                }
                return parts.joined(separator: " ")
            }
        }
    }

    private func backUp() {
        start("Backing up…") {
            try await studio.makeBackup(.byHand)
            studio.backupIssue = nil
            return "Backed up your library."
        }
    }

    private func delete(_ copy: LibraryCopy) {
        start("Deleting the backup…") {
            try await Task.detached { try FileManager.default.removeItem(at: copy.url) }.value
            return "Deleted the backup."
        }
    }

    private func chooseBackup() {
        studio.chooseFolder("Choose a backup of your ThemeGrade library.") { question = .restore($0, "“\($0.lastPathComponent)”") }
    }

    private func restore(_ url: URL) {
        start("Checking the backup…") {
            try await studio.prepareRestoring(url)
            question = .quit
            return nil
        }
    }
}

extension Studio {
    func chooseFolder(_ message: String, _ use: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = message
        panel.chooseWorkspaceURL(use)
    }

    func chooseFolderForOriginals() {
        chooseFolder("Choose the folder you moved your photos and videos to. Folders inside it are searched too.") { [weak self] in
            self?.findOriginals(in: $0)
        }
    }

    /// Saves a copy of the whole library where the user wants it, such as on another disk.
    func chooseBackupPlace() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ThemeGrade Backup " + Date().formatted(.iso8601.year().month().day())
        panel.message = "Save a copy of your library: grades, areas, styles and themes. Original photos and videos aren’t part of it."
        panel.chooseWorkspaceURL { [weak self] target in
            guard let self else { return }
            status = "Backing up…"
            Task {
                do {
                    try await self.inBackground { try $0.coordinator.makeBackup(to: target) }
                    self.status = "Backed up your library to “\(target.lastPathComponent)”."
                } catch {
                    self.status = "The backup wasn’t made."
                    self.error = error.localizedDescription
                }
            }
        }
    }
}
