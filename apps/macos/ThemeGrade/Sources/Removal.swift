import AppKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence

/// What was just removed, for the Undo button (N23). It stays in Recently Deleted either way.
struct Removal: Equatable {
    let id = UUID()
    let items: [RemovedItem.ID]
    let message: String
}

extension Studio {
    /// Everything that is removed can be put back, so nothing here asks first.
    private func removed(_ items: [RemovedItem.ID], _ message: String) {
        recentRemoval = Removal(items: items, message: message)
        status = message
        refreshLibrary()
    }

    // MARK: Photos and videos

    /// Why photos and videos can't be removed now, or nil.
    func mediaRemovalBlocker(_ ids: Set<UUID>, video: VideoStudio) -> String? {
        if ids.isEmpty { return "Choose a photo or video first." }
        if finalCutTimeline != nil { return "This project follows a Final Cut Pro timeline, so its clips stay together. Remove the whole project instead." }
        if isBusy || nativeExport != nil || video.operation != nil || video.drawingMask { return "Wait until the current work has finished." }
        return nil
    }

    /// Takes photos and videos out of the project, and opens the next one when the open one goes.
    func removeMedia(_ ids: Set<UUID>) {
        guard let project else { return }
        perform { state in
            let gone = clips.filter { ids.contains($0.id) }
            guard let first = gone.first else { return }
            let name = clipName(first)
            var next = clip?.id
            if let open = clips.firstIndex(where: { $0.id == next && ids.contains($0.id) }) {
                next = (clips[open...].first { !ids.contains($0.id) } ?? clips[..<open].last { !ids.contains($0.id) })?.id
            }
            _ = try state.removeClips(projectID: project.id, expectedRevision: project.revision, clipIDs: gone.map(\.id))
            if next == clip?.id { try refreshMedia() } else { try refreshProject(choose: next) }
            removed(gone.map { .init(.clip, $0.id) }, gone.count == 1 ? "Removed “\(name)”." : "Removed \(gone.count) photos and videos.")
        }
    }

    // MARK: Versions

    func canRemoveVersion(_ version: GradeRecord) -> Bool { version.id != clip?.workingGradeID && version.parentID != nil }

    /// The versions that Keep Only the Current Version takes away. An approved version was a decision, so it stays too.
    var versionsBesidesCurrent: [GradeRecord] { versions.filter { canRemoveVersion($0) && $0.id != clip?.acceptedGradeID } }

    func removeVersions(_ ids: [UUID]) {
        guard let clip, !ids.isEmpty else { return }
        perform { state in
            let label = versions.first { $0.id == ids[0] }?.label ?? "a version"
            if let shown = activeCandidate, ids.contains(shown) { cancelDraft() }
            try state.removeVersions(clipID: clip.id, gradeIDs: ids)
            versions = try state.grades(clipID: clip.id)
            triedVersionIDs = try state.neverCurrentCandidates(clipID: clip.id)
            removed(ids.map { .init(.version, $0) }, ids.count == 1 ? "Deleted the version “\(label)”." : "Deleted \(ids.count) versions.")
        }
    }

    // MARK: Projects, styles and themes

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
            removed([.init(.project, reviewed.id)], "Removed “\(reviewed.name)”.")
        }
    }

    /// Takes a style out of the list. Photos that use it keep it, and an open preview of it closes.
    func removeStyle(_ style: StyleRecord) {
        perform { state in
            try state.removeStyle(id: style.id)
            if liveStyle?.style.id == style.id { discardStyle() }
            removed([.init(.style, style.id)], "Removed “\(style.name)”. Photos that use it keep it.")
        }
    }

    func removeTheme(_ theme: ThemeRecord) {
        perform { state in
            try state.removeTheme(id: theme.id)
            removed([.init(.theme, theme.id)], "Deleted the theme “\(theme.name)”.")
        }
    }

    nonisolated static let withdrawalReason = "Withdrawn"

    /// Takes an example out of the theme it was taught to.
    func withdraw(_ example: ApprovedExampleRecord) {
        perform { state in
            let theme = try state.theme(id: example.themeID), feedback = try state.feedbackID(ofExample: example.id)
            guard try state.themeEvidence(themeID: theme.id, versionID: theme.currentVersionID).contains(where: { $0.id == feedback }) else {
                throw ContractError.invalid("“\(theme.name)” already forgot this example. This project still uses an older version of the theme. Choose the theme again under Themes to use the newest one.")
            }
            try withdraw(feedback, from: theme)
        }
    }

    /// Takes an example, a rule or a comparison out of a theme. A project that uses the theme's newest version moves on with it.
    @discardableResult
    func withdraw(_ feedbackID: UUID, from theme: ThemeRecord) throws -> UUID? {
        guard let coordinator else { return nil }
        let receipt = try coordinator.revokeFeedback(themeID: theme.id, expectedVersionID: theme.currentVersionID, feedbackID: feedbackID,
                                                     reason: Self.withdrawalReason)
        try follow(theme)
        removed([.init(.lesson, feedbackID)], "Withdrew it from “\(theme.name)”.")
        return receipt.themeVersionID
    }

    /// Keeps the open project on the newest version of a theme, when it was on it before the theme changed.
    private func follow(_ before: ThemeRecord) throws {
        guard let coordinator, let project, project.themeID == before.id, project.themeVersionID == before.currentVersionID else { return }
        let now = try coordinator.theme(id: before.id).currentVersionID
        guard now != before.currentVersionID else { return }
        _ = try coordinator.pinTheme(projectID: project.id, expectedRevision: coordinator.project(id: project.id).revision,
                                     themeID: before.id, themeVersionID: now)
        try refreshMedia()
        refreshExamples()
    }

    // MARK: Putting back

    /// ⌘Z takes back whatever was done last: a removal, or an edit of the open photo.
    func undo() {
        if let recentRemoval { restore(recentRemoval.items) } else { history(redo: false) }
    }

    func restore(_ items: [RemovedItem.ID]) {
        perform { state in
            let names = removedItems.filter { items.contains($0.id) }.map(\.name)
            let theme = project.flatMap { project in themes.first { $0.id == project.themeID } }
            try state.restore(items)
            if let theme { try follow(theme) }
            if recentRemoval.map({ !Set($0.items).isDisjoint(with: items) }) == true { recentRemoval = nil }
            refreshLibrary()
            if let restored = items.first(where: { $0.kind == .project }), project == nil {
                selectProject(restored.item)
            } else if project != nil {
                // A restored photo opens when nothing else is open. Otherwise the open one stays as it is.
                if clip == nil { try refreshProject(choose: items.first { $0.kind == .clip }?.item) } else { try refreshMedia() }
                if let clip, items.contains(where: { $0.kind == .version }) {
                    versions = try state.grades(clipID: clip.id)
                    triedVersionIDs = try state.neverCurrentCandidates(clipID: clip.id)
                }
                refreshExamples()
            }
            status = names.count == 1 ? "Put back “\(names[0])”." : "Put back \(items.count) things."
        }
    }
}

// MARK: - The Undo bar

/// Says what was removed, with Undo. It goes by itself; ⌘Z and Recently Deleted still put things back.
struct RemovalBar: View {
    let studio: Studio
    @State private var hidden: UUID?
    static let seconds = 12.0

    var body: some View {
        if let removal = studio.recentRemoval, removal.id != hidden {
            HStack(spacing: 12) {
                Image(systemName: "trash").foregroundStyle(Desk.muted).accessibilityHidden(true)
                Text(removal.message).lineLimit(2)
                Button("Undo") { studio.undo() }
                    .buttonStyle(DeskButton(primary: true))
                    .help("Put it back (⌘Z)")
                Button { hidden = removal.id } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(Desk.muted)
                    .accessibilityLabel("Hide this message")
                    .help("It stays in Recently Deleted for \(RemovedItem.daysKept) days.")
            }
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Desk.raised, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).stroke(Desk.rule) }
            .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
            .padding(.bottom, 44)
            .transition(.opacity)
            .task(id: removal.id) {
                try? await Task.sleep(for: .seconds(Self.seconds))
                if !Task.isCancelled { hidden = removal.id }
            }
        }
    }
}

// MARK: - Recently Deleted

struct RecentlyDeletedSheet: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var estimate: Int64?
    @State private var emptying: [RemovedItem]?

    var body: some View {
        let items = studio.removedItems
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DeskHeader("Recently Deleted", "trash")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            DeskHint("Things you remove stay here for \(RemovedItem.daysKept) days and are then deleted for good. ThemeGrade never deletes your original files.")
            if items.isEmpty {
                ContentUnavailableView("Nothing here", systemImage: "trash", description: Text("What you remove from ThemeGrade can be put back from here."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(items) { row($0) } }
                }.frame(maxHeight: .infinity)
                HStack {
                    Text(estimate.map { "Emptying frees \($0.formatted(.byteCount(style: .file)))." } ?? "Working out the space…")
                        .foregroundStyle(Desk.muted).font(.callout)
                    Spacer()
                    if studio.isEmptying { ProgressView().controlSize(.small) }
                    Button("Put Everything Back") { studio.restore(items.map(\.id)) }
                    Button("Empty Now…") { emptying = items }
                }.disabled(studio.isEmptying)
            }
        }
        .padding(20).frame(width: 560, height: 480, alignment: .topLeading)
        .background(Desk.panel).preferredColorScheme(.dark).tint(Desk.accent)
        .task(id: items.map(\.id)) { estimate = await studio.spaceToFree(.everything) }
        .confirmationDialog(question, isPresented: Binding(get: { emptying != nil }, set: { if !$0 { emptying = nil } }),
                            titleVisibility: .visible, presenting: emptying) { chosen in
            Button(chosen.count == studio.removedItems.count ? "Delete All for Good" : "Delete for Good", role: .destructive) {
                studio.empty(chosen.count == studio.removedItems.count ? .everything : .items(chosen.map(\.id)))
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This can’t be undone. Your original files stay where they are. Backups keep what was in them until newer ones replace them.")
        }
        .alert("ThemeGrade", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(studio.error ?? "") }
    }

    private var question: String {
        guard let emptying else { return "" }
        if emptying.count == 1 { return "Delete “\(emptying[0].name)” for good?" }
        return "Delete \(emptying.count) things for good?" + (estimate.map { " This frees \($0.formatted(.byteCount(style: .file)))." } ?? "")
    }

    private func row(_ item: RemovedItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol).frame(width: 22).foregroundStyle(Desk.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(item.summary).font(.caption).foregroundStyle(Desk.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Put Back") { studio.restore([item.id]) }
            Button { emptying = [item] } label: { Image(systemName: "xmark.bin") }
                .buttonStyle(.plain).foregroundStyle(Desk.muted)
                .help("Delete for good now…").accessibilityLabel("Delete \(item.name) for good now")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Desk.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        .disabled(studio.isEmptying)
        .accessibilityElement(children: .contain)
    }
}

extension RemovedItem {
    var symbol: String {
        switch id.kind {
        case .project: "folder"
        case .clip: mediaKind == .video ? "film" : "photo"
        case .version: "clock.arrow.circlepath"
        case .style: "camera.filters"
        case .theme: "swatchpalette"
        case .lesson: "checkmark.seal"
        }
    }

    /// What it was, where it came from and how long it stays.
    var summary: String {
        let what = switch id.kind {
        case .project: "Project"
        case .clip: (mediaKind == .video ? "Video" : "Photo") + (origin.map { " in “\($0)”" } ?? "")
        case .version: "Version" + (origin.map { " of \($0)" } ?? "")
        case .style: "Style"
        case .theme: "Theme"
        case .lesson: "Taught to" + (origin.map { " “\($0)”" } ?? " a theme")
        }
        let days = max(0, Int((deletedForGoodAt.timeIntervalSinceNow / 86_400).rounded(.up)))
        return "\(what) · " + (days == 0 ? "deleted for good soon" : days == 1 ? "1 day left" : "\(days) days left")
    }
}
