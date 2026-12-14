import AppKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence
import UniformTypeIdentifiers

extension Studio {
    func exportProjectBundle(includingSources: Bool) {
        guard let project else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = project.name + ".themegrade"
        panel.message = includingSources ? "Save the project with copies of its original files, to open on another Mac." :
            "Save the project without its original files. The other Mac asks you to locate each one."
        panel.chooseWorkspaceURL { [weak self] destination in
            guard let self else { return }
            perform {
                _ = try $0.exportProjectBundle(projectID: project.id, to: destination,
                    mediaPolicy: includingSources ? .includeSources : .linked)
                status = "Bundle saved to \(destination.lastPathComponent)"
            }
        }
    }

    func importProjectBundle() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a .themegrade project. It appears as a folder."
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self else { return }
            let known = Set(projects.map(\.id))
            perform { coordinator in
                let imported: PortableBundleResult
                do { imported = try coordinator.importBundle(from: url) } catch {
                    let removed = Self.bundleProjectID(at: url).flatMap { id in
                        (try? coordinator.removedProjects())?.first { $0.id == id }
                    }
                    throw Self.bundleOpenIssue(error, removedName: removed?.name)
                }
                refreshLibrary()
                if let id = imported.projectID { selectProject(id) }
                status = Self.bundleOpenStatus(imported, alreadyHere: imported.projectID.map(known.contains) ?? false)
            }
        }
    }

    nonisolated static func bundleOpenStatus(_ imported: PortableBundleResult, alreadyHere: Bool) -> String {
        if imported.projectID == nil { return "Theme imported. Choose it under Themes to use it." }
        if alreadyHere { return "This project is already in the library. Nothing changed." }
        return imported.linkedAssetIDs.isEmpty ? "Project opened." : "Project opened. Use Locate Original… for each photo or video."
    }

    /// A bundle whose records differ from the same project already here is refused as a whole.
    /// That includes a project removed from this library, which keeps its records but isn't listed.
    nonisolated static func bundleOpenIssue(_ error: Error, removedName: String? = nil) -> Error {
        switch error {
        case let PersistenceError.conflict(reason) where reason.hasPrefix("BUNDLE_ID_COLLISION"):
            if let removedName { return BundleOpenIssue.removedHere(removedName) }
            return BundleOpenIssue.differentVersionHere
        case let PersistenceError.invalid(reason) where reason.hasSuffix("."):
            return error
        case PersistenceError.corrupt, PersistenceError.invalid:
            return BundleOpenIssue.failedChecks(error.localizedDescription)
        default:
            return error
        }
    }
}

/// The project a bundle holds, read from its manifest without importing anything.
extension Studio {
    nonisolated static func bundleProjectID(at url: URL) -> UUID? {
        guard let data = try? Data(contentsOf: url.appending(path: "manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = manifest["project_id"] as? String else { return nil }
        return UUID(uuidString: id)
    }
}

enum BundleOpenIssue: LocalizedError {
    case differentVersionHere
    case removedHere(String)
    case failedChecks(String)

    var errorDescription: String? {
        switch self {
        case .differentVersionHere:
            "A different version of this project is already in this library, so the bundle wasn’t opened. Your project is unchanged."
        case let .removedHere(name):
            "“\(name)” was removed from this library, and a removed project can’t be opened here again. Nothing changed."
        case let .failedChecks(detail):
            "Nothing was opened. The project file didn’t pass ThemeGrade’s checks: it may be damaged, changed since it was saved, or need a newer ThemeGrade.\n\n\(detail)"
        }
    }
}

struct ThemeEvidenceView: View {
    let studio: Studio
    let theme: ThemeRecord
    @State private var versions: [ThemeVersionRecord] = []
    @State private var evidence: [ThemeEvidenceDetails] = []
    @State private var outcomes: [ApprovedOutcomeDetails] = []
    @State private var rules: [ThemeRuleRecord] = []
    @State private var currentVersion: UUID?
    @State private var selectedVersion: UUID?
    @State private var revocableIDs: Set<UUID> = []
    @State private var pending: PendingRevocation?
    @State private var reason = ""
    @State private var preference = ""
    @State private var error: String?
    @State private var section = Section.evidence

    private enum Section: String, CaseIterable {
        case evidence = "What It Learned"
        case approved = "Approved Examples"
    }

    private struct PendingRevocation {
        let id: UUID
        let expectedVersion: UUID
    }

    private var canRollback: Bool {
        guard let active = versions.first(where: { $0.id == currentVersion }),
              let inspected = versions.first(where: { $0.id == selectedVersion }) else { return false }
        return inspected.ordinal < active.ordinal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(theme.name).font(.title2)
            Picker("Theme version", selection: $selectedVersion) {
                ForEach(versions) { version in
                    Text(versionLabel(version)).tag(Optional(version.id))
                }
            }
            HStack {
                Button("Use Version in Project") { pin() }
                    .disabled(studio.project?.themeID != theme.id || selectedVersion == nil ||
                              selectedVersion == studio.project?.themeVersionID)
                Button("Make Current Theme Version") { activate() }
                    .disabled(!canRollback)
            }
            Text("New projects use the current version. Each project keeps the version it uses until you choose another with Use Version in Project.")
                .font(.caption).foregroundStyle(Desk.muted)
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            Picker("Inspect", selection: $section) {
                ForEach(Section.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }.pickerStyle(.segmented)
            ScrollView {
                if section == .evidence {
                    evidenceContents
                } else {
                    ApprovedOutcomesView(studio: studio, outcomes: outcomes, themeName: theme.name,
                                         emptyMessage: "No approved examples in this version.") { _, _ in
                        EmptyView()
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 620, height: 500)
        .onAppear { load() }
        .onChange(of: selectedVersion) { loadEvidence() }
        .alert("Revoke for future theme versions", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        )) {
            TextField("Reason", text: $reason)
            Button("Revoke", role: .destructive) { revoke() }
                .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Revoking creates a successor theme version. Historical grades and versions remain available.")
        }
    }

    private var evidenceContents: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            Text("Confirmed Rules").font(.headline)
            if rules.isEmpty {
                Text("No confirmed rules in this version.").font(.caption).foregroundStyle(Desk.muted)
            }
            ForEach(rules) { rule in
                Text(rule.input.preference).font(.callout)
            }
            HStack {
                TextField("New creative preference", text: $preference)
                Button("Confirm Theme Rule") { confirmRule() }
                    .disabled(preference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Divider()
            if evidence.isEmpty {
                Text("No feedback in this version.").font(.caption).foregroundStyle(Desk.muted)
            }
            ForEach(evidence) { item in
                DisclosureGroup {
                    EvidenceDetailView(studio: studio, item: item,
                        rule: rules.first { $0.confirmationID == item.id },
                        versionOrdinal: versions.first { $0.id == item.eventThemeVersionID }?.ordinal)
                    if let currentVersion, revocableIDs.contains(item.id), item.kind != "feedback_revoked" {
                        Button("Revoke…") {
                            reason = ""
                            pending = PendingRevocation(id: item.id, expectedVersion: currentVersion)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(evidenceTitle(item.kind)).font(.callout.weight(.medium))
                        if let summary = item.source?.name ?? item.reason {
                            Text(summary).font(.caption).foregroundStyle(Desk.muted)
                        }
                    }
                }.padding(.vertical, 3)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func versionLabel(_ version: ThemeVersionRecord) -> String {
        var label = "Version \(version.ordinal)"
        if version.id == currentVersion { label += " (current)" }
        if version.id == studio.project?.themeVersionID { label += " (used by this project)" }
        return label
    }

    private func withCoordinator(_ action: (ProjectCoordinator) throws -> Void) {
        guard let state = studio.coordinator else { return }
        error = nil
        do { try action(state) }
        catch { self.error = error.localizedDescription }
    }

    private func load() {
        withCoordinator { state in
            versions = try state.themeVersions(themeID: theme.id)
            currentVersion = try state.theme(id: theme.id).currentVersionID
            if selectedVersion == nil {
                selectedVersion = studio.project?.themeID == theme.id ? studio.project?.themeVersionID : currentVersion
            }
            if !versions.contains(where: { $0.id == selectedVersion }) { selectedVersion = currentVersion }
            if let currentVersion {
                revocableIDs = Set(try state.themeEvidence(themeID: theme.id, versionID: currentVersion).map(\.id))
            }
            try updateEvidence(state)
        }
    }

    private func loadEvidence() {
        withCoordinator { try updateEvidence($0) }
    }

    private func updateEvidence(_ state: ProjectCoordinator) throws {
        evidence = []
        rules = []
        outcomes = []
        guard let selectedVersion else { return }
        let updated = try state.themeEvidenceDetails(themeID: theme.id, versionID: selectedVersion)
        rules = try state.themeRules(themeID: theme.id, versionID: selectedVersion)
        outcomes = updated.compactMap(\.approvedExample)
        evidence = updated
    }

    private func confirmRule() {
        guard let currentVersion else { return }
        withCoordinator {
            let rule = ThemeRuleInput(target: "palette", preference: preference)
            let receipt = try $0.confirmThemeRule(themeID: theme.id, expectedVersionID: currentVersion, rule: rule)
            preference = ""
            studio.refreshLibrary()
            selectedVersion = receipt.themeVersionID
            load()
        }
    }

    private func revoke() {
        guard let pending else { return }
        withCoordinator {
            let receipt = try $0.revokeFeedback(themeID: theme.id, expectedVersionID: pending.expectedVersion,
                                               feedbackID: pending.id, reason: reason)
            selectedVersion = receipt.themeVersionID
            studio.refreshLibrary()
            load()
        }
    }

    private func activate() {
        guard let currentVersion, let selectedVersion, canRollback else { return }
        withCoordinator {
            _ = try $0.rollbackTheme(themeID: theme.id, expectedVersionID: currentVersion, targetVersionID: selectedVersion)
            studio.refreshLibrary()
            load()
        }
    }

    private func pin() {
        guard let project = studio.project, let selectedVersion else { return }
        withCoordinator {
            _ = try $0.pinTheme(projectID: project.id, expectedRevision: project.revision, themeID: theme.id,
                                themeVersionID: selectedVersion)
            try studio.refreshProject()
        }
    }
}

private struct EvidenceDetailView: View {
    let studio: Studio
    let item: ThemeEvidenceDetails
    let rule: ThemeRuleRecord?
    let versionOrdinal: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent("Scope", value: evidenceTitle(item.scope.rawValue))
            LabeledContent("Recorded", value: item.createdAt)
            LabeledContent("Actor", value: evidenceTitle(item.actor) + (item.explicit ? " (explicit)" : ""))
            LabeledContent("Theme version at recording", value: versionOrdinal.map(String.init) ?? item.eventThemeVersionID.uuidString)
            if !item.payloadAvailable { Text("Feedback details unavailable") }
            if let reason = item.reason { LabeledContent("Reason", value: reason) }
            if let text = item.text { LabeledContent("Instruction", value: text) }
            if let label = item.label { LabeledContent("Approval label", value: label) }
            if let choice = item.choice {
                LabeledContent("Choice", value: choice == .tie ? "Equal" : evidenceTitle(choice.rawValue))
            }
            if let projectID = item.projectID {
                LabeledContent("Project", value: item.projectName ?? projectID.uuidString)
            }
            identifier("Clip", item.clipID)
            identifier("Shot", item.shotID)
            identifier("Region", item.regionID)
            identifier("Planner context", item.contextID)
            identifier("Revoked evidence", item.revokedEvidenceID)
            if let range = item.sourceRange {
                LabeledContent("Source range", value: "\(time(range.start)) to \(time(range.end))")
            }
            if let source = item.source, item.approvedExample == nil {
                LabeledContent("Source", value: source.name)
                LabeledContent("Source condition", value: "\(evidenceTitle(source.mediaKind.rawValue)) · \(evidenceProfileName(source.profile))")
            }
            grade("Result", id: item.gradeID, grade: item.grade)
            grade("Left result", id: item.leftGradeID, grade: item.leftGrade)
            grade("Right result", id: item.rightGradeID, grade: item.rightGrade)
            if let rule { ruleDetails(rule) }
            if let outcome = item.approvedExample {
                ApprovedOutcomeCard(studio: studio, outcome: outcome) { _, _ in EmptyView() }
            }
        }
        .font(.caption)
        .textSelection(.enabled)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private func identifier(_ label: String, _ value: UUID?) -> some View {
        if let value { LabeledContent(label, value: value.uuidString) }
    }

    @ViewBuilder
    private func grade(_ label: String, id: UUID?, grade: GradeRecord?) -> some View {
        if let id {
            LabeledContent(label, value: grade?.label ?? "Unavailable")
            identifier("Grade ID", id)
        }
    }

    private func ruleDetails(_ rule: ThemeRuleRecord) -> some View {
        let input = rule.input
        return VStack(alignment: .leading, spacing: 5) {
            LabeledContent("Preference", value: input.preference)
            LabeledContent("Target", value: evidenceTitle(input.target))
            if let media = input.mediaKind { LabeledContent("Applicable media", value: evidenceTitle(media)) }
            if let light = input.luminance { LabeledContent("Applicable luminance", value: evidenceTitle(light)) }
            if let profile = input.sourceProfileID { LabeledContent("Applicable profile", value: evidenceProfileName(profile)) }
            if !input.tags.isEmpty { LabeledContent("Applicable tags", value: input.tags.joined(separator: ", ")) }
            if let path = input.parameterPath, let op = input.constraintOperator, let value = input.constraintValue {
                LabeledContent("Constraint", value: "\(path) · \(evidenceTitle(op)) \(value)")
            }
            identifier("Copied from theme", rule.copiedFromThemeID)
            identifier("Copied from rule", rule.copiedFromRuleID)
        }
    }

    private func time(_ time: RationalTime) -> String { "\(time.ticks)/\(time.timescale) s" }
}

private func evidenceTitle(_ value: String) -> String {
    value.replacingOccurrences(of: "_", with: " ").capitalized
}
