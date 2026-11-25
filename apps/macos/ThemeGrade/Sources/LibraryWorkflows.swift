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
        panel.message = includingSources ? "Export the project with authorized original sources." :
            "Export a linked project and relink original media by its exact hash when restoring."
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
        panel.message = "Select the .themegrade project folder."
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self else { return }
            perform {
                let imported = try $0.importBundle(from: url)
                refreshLibrary()
                if let id = imported.projectID { selectProject(id) }
                status = imported.linkedAssetIDs.isEmpty ? "Bundle restored." : "Bundle restored. Locate the linked originals."
            }
        }
    }
}

struct ThemeEvidenceView: View {
    let studio: Studio
    let theme: ThemeRecord
    @State private var versions: [ThemeVersionRecord] = []
    @State private var evidence: [FeedbackRecord] = []
    @State private var rules: [ThemeRuleRecord] = []
    @State private var selectedVersion: UUID?
    @State private var pending: FeedbackRecord?
    @State private var reason = ""
    @State private var preference = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Theme version", selection: $selectedVersion) {
                ForEach(versions) { version in
                    Text("Version \(version.ordinal)" + (version.id == studio.project?.themeVersionID ? " (Project pin)" : ""))
                        .tag(Optional(version.id))
                }
            }
            HStack {
                Button("Use Version in Project") { pin() }.disabled(studio.project?.themeID != theme.id)
                Button("Make Current Theme Version") { activate() }
                    .disabled(selectedVersion == theme.currentVersionID)
            }
            Divider()
            Text("Confirmed rules").font(.headline)
            ForEach(rules, id: \.id) { rule in
                Text(rule.input.preference).font(.callout)
            }
            HStack {
                TextField("New creative preference", text: $preference)
                Button("Confirm Theme Rule") { confirmRule() }.disabled(preference.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Divider()
            Text("Evidence").font(.headline)
            ScrollView {
                ForEach(evidence) { item in
                    HStack {
                        Text(item.kind.replacingOccurrences(of: "_", with: " ").capitalized)
                        Spacer()
                        Button("Revoke…") { pending = item; reason = "" }
                    }.padding(.vertical, 3)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 560, minHeight: 360)
        .onAppear { load() }
        .onChange(of: selectedVersion) { loadEvidence() }
        .alert("Revoke for future theme versions", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        )) {
            TextField("Reason", text: $reason)
            Button("Revoke", role: .destructive) { revoke() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current theme will create a successor without this evidence. Historical grades and versions remain available.")
        }
    }

    private func load() {
        studio.perform {
            versions = try $0.themeVersions(themeID: theme.id)
            selectedVersion = selectedVersion ?? studio.project?.themeVersionID ?? versions.first?.id
            if !versions.contains(where: { $0.id == selectedVersion }) { selectedVersion = versions.first?.id }
            loadEvidence()
        }
    }

    private func loadEvidence() {
        guard let selectedVersion else { return }
        studio.perform {
            evidence = try $0.themeEvidence(themeID: theme.id, versionID: selectedVersion)
            rules = try $0.themeRules(themeID: theme.id, versionID: selectedVersion)
        }
    }

    private func confirmRule() {
        studio.perform {
            let current = try $0.theme(id: theme.id)
            let rule = ThemeRuleInput(target: "palette", preference: preference)
            _ = try $0.confirmThemeRule(themeID: theme.id, expectedVersionID: current.currentVersionID, rule: rule)
            preference = ""
            studio.refreshLibrary()
            selectedVersion = try $0.theme(id: theme.id).currentVersionID
            load()
        }
    }

    private func revoke() {
        guard let pending else { return }
        studio.perform {
            let current = try $0.theme(id: theme.id)
            _ = try $0.revokeFeedback(themeID: theme.id, expectedVersionID: current.currentVersionID,
                                      feedbackID: pending.id, reason: reason)
            selectedVersion = try $0.theme(id: theme.id).currentVersionID
            studio.refreshLibrary()
            load()
        }
    }

    private func activate() {
        guard let selectedVersion else { return }
        studio.perform {
            let current = try $0.theme(id: theme.id)
            _ = try $0.rollbackTheme(themeID: theme.id, expectedVersionID: current.currentVersionID,
                                    targetVersionID: selectedVersion)
            studio.refreshLibrary()
        }
    }

    private func pin() {
        guard let project = studio.project, let selectedVersion else { return }
        studio.perform {
            _ = try $0.pinTheme(projectID: project.id, expectedRevision: project.revision, themeID: theme.id, themeVersionID: selectedVersion)
            try studio.refreshProject()
            studio.refreshExamples()
        }
    }
}
