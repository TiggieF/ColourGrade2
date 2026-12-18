import Foundation
import ThemeGradePersistence

/// Small rules the workspace uses to decide what to emphasise and how to explain a greyed-out button (N10).
extension Studio {
    /// The open photo's current version is something other than its original import.
    var hasSavedGrade: Bool { workingVersion.map { $0.parentID != nil } ?? false }

    /// A reference match is being previewed, or a match or style has been saved for this photo.
    var hasMatchedStill: Bool {
        liveLook != nil || (activeCandidate != nil && comparisonRequest != nil) || keptVersions.contains { Self.isMatchLabel($0.label) }
    }

    /// Versions that were current at some point, newest first: History's main list (N11).
    var keptVersions: [GradeRecord] { versions.filter { !triedVersionIDs.contains($0.id) } }

    /// Previews that were never kept, newest first.
    var triedVersions: [GradeRecord] { versions.filter { triedVersionIDs.contains($0.id) } }

    /// Approve is the main History action only once the current version differs from the original.
    var approveIsProminent: Bool { canReviewStillGrade && hasSavedGrade }

    static func isMatchLabel(_ label: String) -> Bool {
        let label = label.lowercased()
        return label.hasPrefix("style “") || label.contains("match") || label.contains("look") || label.contains("calibrat")
    }

    /// Export is the accent button only once there is a saved grade to export.
    var exportIsProminent: Bool { canExportStill && hasSavedGrade }

    /// The theme footer waits until themes mean something: an example in this theme, or a second theme.
    var showsThemeFooter: Bool { themes.count > 1 || !approvedOutcomes.isEmpty }

    /// Why Match to Reference is off, or nil when it is available.
    var matchUnavailableReason: String? {
        if preview == nil { return "Open a photo first." }
        if primaryReference == nil || reference == nil { return "Choose a reference photo first." }
        if pendingStillRegionFit != nil { return "Keep or discard the area match first." }
        if liveStyle != nil { return "Keep or discard the style you’re previewing first." }
        if draft != nil { return "Let go of the slider or press Esc to finish your unsaved change first." }
        if isBusy { return "Wait for the current task to finish, or cancel it in the status bar." }
        return nil
    }

    /// Why Export is off, or nil when it is available.
    var exportUnavailableReason: String? {
        if preview == nil || recipe == nil { return "Open a photo first." }
        if nativeExport != nil { return "An export is already running." }
        if isBusy { return "Wait for the current task to finish, or cancel it in the status bar." }
        if bypass { return "Show the grade again first. Export uses the saved grade." }
        if liveStyle != nil { return "Keep or discard the style you’re previewing first. Export uses the saved grade." }
        if liveLook != nil { return "Keep or discard the match you’re previewing first. Export uses the saved grade." }
        if activeCandidate != nil { return "Keep or discard the version you’re previewing first. Export uses the saved grade." }
        if pendingStillRegionFit != nil { return "Keep or discard the area match first." }
        if draft != nil { return "Let go of the slider or press Esc to finish your unsaved change first." }
        return nil
    }
}
