import AppKit
import SwiftUI
import ThemeGradePersistence

/// Export Theme… shows what the file will hold before anything is written.
struct ThemeExportSheet: View {
    let studio: Studio
    let theme: ThemeRecord
    @Environment(\.dismiss) private var dismiss
    @State private var contents: ThemeBundleContents?
    @State private var versionID: UUID?
    @State private var lookOnly = false
    @State private var failure: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DeskHeader("Export Theme", "square.and.arrow.up")
                Spacer()
                HelpLink(.themes)
            }
            if let contents {
                VStack(alignment: .leading, spacing: 8) {
                    row("Theme", contents.themeName)
                    row("Version", "\(contents.versionOrdinal)" + (contents.isCurrentVersion ? " (current)" : ""))
                    row("Rules", "\(contents.ruleCount)")
                    row("Example photos", lookOnly ? "Left out" : "\(contents.exampleCount)")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Desk.raised, in: RoundedRectangle(cornerRadius: 9))
                Toggle("Look only: leave the example photos out", isOn: $lookOnly)
                    .toggleStyle(DeskToggle())
                    .disabled(contents.ruleCount == 0 || saving)
                DeskHint(ThemeSharingText.exportHint(contents, lookOnly: lookOnly))
                DeskHint("Exporting doesn’t change the theme, approve anything or upload anything.")
            } else if failure == nil {
                WorkspaceActivityIndicator("Checking the theme…")
            }
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(DeskButton())
                Button("Export…") { export() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(DeskButton(primary: true))
                    .disabled(contents == nil || versionID == nil || saving)
            }
        }
        .padding(20).frame(width: 440).background(Desk.panel).preferredColorScheme(.dark)
        .onAppear { load() }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Desk.muted).frame(width: 118, alignment: .leading)
            Text(value).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }

    private func load() {
        guard let state = studio.coordinator else { return }
        do {
            let current = try state.theme(id: theme.id).currentVersionID
            contents = try state.themeBundleContents(themeID: theme.id, versionID: current)
            versionID = current
        } catch { failure = error.localizedDescription }
    }

    private func export() {
        guard let state = studio.coordinator, let versionID, let contents else { return }
        let lookOnly = lookOnly && contents.ruleCount > 0
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ThemeSharingText.fileName(contents.themeName, lookOnly: lookOnly)
        panel.message = lookOnly ? "Save the theme’s rules without its example photos."
            : "Save the theme with its example photos and their results."
        panel.chooseWorkspaceURL { destination in
            saving = true
            failure = nil
            do {
                if lookOnly {
                    _ = try state.exportThemeLookBundle(themeID: theme.id, versionID: versionID, to: destination)
                } else {
                    _ = try state.exportThemeBundle(themeID: theme.id, versionID: versionID, to: destination)
                }
                studio.status = "Theme saved to \(destination.lastPathComponent)"
                dismiss()
            } catch {
                failure = error.localizedDescription
                saving = false
            }
        }
    }
}

extension Studio {
    /// File → Import Theme…. The theme arrives as a new theme; no project switches to it.
    func importTheme() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a .themegrade theme. It appears as a folder."
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self, let state = coordinator else { return }
            do {
                let imported = try state.importThemeBundle(from: url)
                refreshLibrary()
                status = ThemeSharingText.imported(imported)
            } catch {
                self.error = ThemeSharingText.importProblem(error)
            }
        }
    }
}

/// Wording for theme sharing, kept together so it stays plain and consistent.
enum ThemeSharingText {
    static func fileName(_ theme: String, lookOnly: Bool) -> String {
        let safe = theme.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return safe + (lookOnly ? " (look only)" : "") + ".themegrade"
    }

    static func exportHint(_ contents: ThemeBundleContents, lookOnly: Bool) -> String {
        if contents.ruleCount == 0 {
            return contents.exampleCount == 0
                ? "This theme has no rules or example photos yet, so the file holds an empty theme."
                : "The file includes \(pictures(contents.imageCount)): each example photo and its result at preview size, and any reference they used. Look only needs at least one rule, and this theme has none yet."
        }
        if lookOnly {
            return "Only the \(count(contents.ruleCount, "rule")) \(contents.ruleCount == 1 ? "is" : "are") shared. Example photos, their results and what the theme learned from them stay on this Mac, so the copy can match differently."
        }
        if contents.imageCount == 0 { return "This theme has no example photos, so the file holds only its rules." }
        return "The file includes \(pictures(contents.imageCount)): each example photo and its result at preview size, and any reference they used. Your original files aren’t included."
    }

    static func imported(_ result: ThemeImportResult) -> String {
        let parts = [count(result.ruleCount, "rule"), count(result.exampleCount, "example photo")].joined(separator: ", ")
        if let original = result.renamedFrom {
            return "Imported “\(result.theme.name)” (\(parts)). You already had “\(original)”, which is unchanged."
        }
        return "Imported “\(result.theme.name)” (\(parts)). Choose it under Themes to use it."
    }

    static func importProblem(_ error: Error) -> String {
        if let issue = error as? ThemeBundleIssue { return issue.localizedDescription }
        return "Nothing was imported. The theme file didn’t pass ThemeGrade’s checks: it may be damaged, changed since it was exported, or too large.\n\n\(error.localizedDescription)"
    }

    private static func pictures(_ value: Int) -> String { count(value, "picture") }

    private static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }
}
