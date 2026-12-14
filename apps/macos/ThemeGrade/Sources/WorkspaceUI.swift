import SwiftUI

/// Interface state shared by the menus, the step bar and the panels.
@MainActor @Observable
final class WorkspaceUI {
    var showsLibrary = true
    var showsInspector = true
    var stillScopes = true
    var videoScopes = false
    /// Reference and result side by side.
    var sideBySide = false
    var videoPair = false
    var stillPage = ToolPage.match
    var confirmTeach = false
    var showsCameraDevelopment = false
    var helpTopic: GuideTopic = .start
    var capabilities: CapabilityManifest?
    /// Photos marked with ⌘-click or ⇧-click and the batch sheet being set up.
    let media = MediaSelection()
    /// Small pictures for the media list.
    let thumbnails = MediaThumbnails()
}

enum Preference {
    static let experimental = "showsExperimentalTools"
    static let technical = "showsTechnicalDetails"
    /// Treat photos without a colour profile as sRGB instead of asking each time.
    static let assumeSRGB = "treatsUntaggedPhotosAsSRGB"
}

enum GuideTopic: String, CaseIterable, Identifiable {
    case start = "Getting started"
    case match = "Match a look"
    case adjust = "Fine-tune"
    case protect = "Protect colours"
    case decisions = "Save, approve and teach"
    case themes = "Themes"
    case video = "Video"
    case export = "Export"
    case projects = "Move a project"
    case experimental = "Experimental tools"
    case shortcuts = "Keyboard shortcuts"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .start: "flag"
        case .match: "wand.and.stars"
        case .adjust: "slider.horizontal.3"
        case .protect: "shield.lefthalf.filled"
        case .decisions: "checkmark.seal"
        case .themes: "swatchpalette"
        case .video: "film"
        case .export: "square.and.arrow.up"
        case .projects: "shippingbox"
        case .experimental: "flask"
        case .shortcuts: "command"
        }
    }
}

/// A small "?" that opens the guide at one topic.
struct HelpLink: View {
    let topic: GuideTopic
    @Environment(WorkspaceUI.self) private var ui
    @Environment(\.openWindow) private var openWindow

    init(_ topic: GuideTopic) { self.topic = topic }

    var body: some View {
        Button {
            ui.helpTopic = topic
            openWindow(id: "guide")
        } label: {
            Image(systemName: "questionmark.circle").foregroundStyle(Desk.muted)
        }
        .buttonStyle(.plain)
        .help("Help: \(topic.rawValue)")
        .accessibilityLabel("Help: \(topic.rawValue)")
    }
}
