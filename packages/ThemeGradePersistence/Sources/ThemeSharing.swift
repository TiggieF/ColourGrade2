import Foundation
import ThemeGradeContracts

/// Why a theme bundle was refused, in words the person importing or exporting it can act on.
public enum ThemeBundleIssue: Error, LocalizedError, Equatable {
    case alreadyInLibrary(name: String)
    case notATheme
    case noRulesToShare

    public var errorDescription: String? {
        switch self {
        case let .alreadyInLibrary(name):
            "“\(name)” is already in this library, so it wasn’t imported again. Your theme is unchanged."
        case .notATheme:
            "This file holds a project, not a theme. Choose File → Open ThemeGrade Bundle… to open it."
        case .noRulesToShare:
            "This theme has no rules yet, so a Look only file would be empty. Export it with its example photos instead."
        }
    }
}

/// A summary of a full theme bundle, shown before export.
public struct ThemeBundleContents: Equatable, Sendable {
    public let themeName: String
    public let versionOrdinal: Int64
    public let isCurrentVersion: Bool
    /// Approved example photos the version learned from.
    public let exampleCount: Int
    /// Confirmed written rules. Look only shares these and nothing else.
    public let ruleCount: Int
    /// Pictures the full bundle carries: example photos, their results and any reference images they used.
    public let imageCount: Int

    public init(themeName: String, versionOrdinal: Int64, isCurrentVersion: Bool, exampleCount: Int, ruleCount: Int,
                imageCount: Int) {
        self.themeName = themeName
        self.versionOrdinal = versionOrdinal
        self.isCurrentVersion = isCurrentVersion
        self.exampleCount = exampleCount
        self.ruleCount = ruleCount
        self.imageCount = imageCount
    }

    static func isImage(mediaType: String) -> Bool {
        mediaType.hasPrefix("image/") || mediaType == "application/x-themegrade-rgbaf32le"
    }
}

public struct ThemeImportResult: Equatable, Sendable {
    public let theme: ThemeRecord
    /// The name in the bundle when another theme already used it and the imported theme was renamed.
    public let renamedFrom: String?
    public let exampleCount: Int
    public let ruleCount: Int
}

extension ProjectCoordinator {
    /// Exports a Look only bundle: a new theme holding copies of this version's confirmed rules, with fresh IDs and
    /// the source rule recorded as each copy's origin. It carries no photos, results, grades, projects or sources.
    ///
    /// Example photos cannot be left out of a full bundle instead: each approved example must keep its source and
    /// result previews, its approval event and its grade, and the import checks require that whole closure.
    /// The copy is built in a temporary library, so this library gains no theme, version or evidence.
    public func exportThemeLookBundle(themeID: UUID, versionID: UUID, to destination: URL) throws -> PortableBundleResult {
        guard destination.isFileURL, destination.pathExtension.lowercased() == "themegrade",
              !FileManager.default.fileExists(atPath: destination.path) else {
            throw PersistenceError.invalid("A file with that name is already there. Choose another name or folder on this Mac.")
        }
        let (name, rules) = try locked {
            let theme = try self.theme(id: themeID)
            return (theme.name, try ruleCopies(themeID: themeID, versionID: versionID))
        }
        guard !rules.isEmpty else { throw ThemeBundleIssue.noRulesToShare }
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "ThemeGrade-look-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        return try Self.exportRulesOnlyCopy(name: name, sourceThemeID: themeID, sourceVersionID: versionID, rules: rules,
                                            library: scratch, destination: destination)
    }

    private static func exportRulesOnlyCopy(name: String, sourceThemeID: UUID, sourceVersionID: UUID, rules: [ThemeRuleCopy],
                                            library: URL, destination: URL) throws -> PortableBundleResult {
        let copy = try ProjectCoordinator(root: library)
        let theme = try copy.createRulesOnlyCopy(name: name, sourceThemeID: sourceThemeID, sourceVersionID: sourceVersionID,
                                                 rules: rules)
        return try copy.exportThemeBundle(themeID: theme.id, versionID: theme.currentVersionID, to: destination,
                                          mediaPolicy: .linked)
    }
}
