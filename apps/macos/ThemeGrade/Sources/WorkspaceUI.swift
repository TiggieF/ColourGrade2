import SwiftUI
import ThemeGradeCore
import ThemeGradePersistence

/// Interface state shared by the menus, the step bar and the panels.
@MainActor @Observable
final class WorkspaceUI {
    var showsLibrary = true
    /// The library hid itself because the window got narrow; it comes back when the window widens (N10).
    var libraryAutoHidden = false
    @ObservationIgnored private var windowWasWide: Bool?
    static let libraryMinimumWindowWidth: CGFloat = 1200
    var showsInspector = true
    /// The photo colour readout starts hidden and remembers being turned on (N10).
    var stillScopes = UserDefaults.standard.bool(forKey: Preference.stillReadout) {
        didSet { UserDefaults.standard.set(stillScopes, forKey: Preference.stillReadout) }
    }
    var videoScopes = false
    /// The viewer as a colour-blind person sees it. Never saved, so the app always opens with it off (N27).
    var colourVision = ColourVision.typical
    /// Reference and result side by side.
    var sideBySide = false
    /// The photo's zoom when it shows its own pixels, where 1 is 100% (N12).
    var zoom: Double = 1
    /// The zoom at which the open photo fits the viewer, measured by the viewer.
    @ObservationIgnored var fitScale: Double = 1
    /// The original shows while the backslash key is held (N12).
    var holdingOriginal = false
    var videoPair = false
    /// A box dragged on the photo while Protect is open, waiting for the Protect panel to open its picker.
    var protectBox: StillReferenceRectangle?
    var stillPage = ToolPage.match
    /// The last prepared comparison the viewer has switched to Side by Side or Split for.
    var shownComparisonSerial = 0
    var confirmTeach = false
    var showsCameraDevelopment = false
    var showsRecentlyDeleted = false
    /// The style being learned or named (N17).
    var styleLesson: StyleLesson?
    var styleName: StyleNamePrompt?
    var helpTopic: GuideTopic = .start
    var capabilities: CapabilityManifest?
    /// Photos marked with ⌘-click or ⇧-click and the batch sheet being set up.
    let media = MediaSelection()
    /// Small pictures for the media list.
    let thumbnails = MediaThumbnails()
    /// The Overview of the whole project, and how it is shown (N24).
    let tiles = GradedTiles()
    var showsOverview = false
    var overviewCompare = false
    var overviewGroups = true
    var overviewFilter: OverviewView.Mark?
    var overviewTileWidth: CGFloat = 200
    var overviewScrollTarget: UUID?
    /// Even Out's proposal, shown on the tiles until Keep or Discard (N25).
    var evenOut: EvenOutProposal?
    var evenOutTask: Task<Void, Never>?
    /// The odd ones found from matched pixels, and the pairs measured so far by tile, for the Overview's marks (N25).
    var matchedOdd: MatchedOddOnes.Result?
    @ObservationIgnored var oddPairs: [String: SIMD3<Double>?] = [:]
    /// A change tried on every selected photo at once, shown on the tiles until Keep or Discard (N24).
    var together: TogetherSession?
    /// A style shown on every photo tile, saved nowhere (N27).
    var triedStyle: StyleRecord?
    /// The open Four Choices search, the style mixer and ⌘K search (N27).
    var fourChoices: FourChoicesSession?
    var mixingStyles = false
    /// Blurred photos and near copies found in the Overview, and the search while it runs (N27).
    var tidy: TidyResult?
    var tidyTask: Task<Void, Never>?
    var tidyProgress = 0
    var showsCommandSearch = false

    func endTogether() {
        together = nil
        tiles.proposals = [:]
    }

    /// Hides the library when the window becomes narrower than about 1,200 points and shows it again when it widens.
    /// Opening the library by hand while narrow keeps it open until the next time the window crosses the width.
    func fitLibrary(toWindowWidth width: CGFloat) {
        let wide = width >= Self.libraryMinimumWindowWidth
        defer { windowWasWide = wide }
        guard wide != windowWasWide else { return }
        if !wide && showsLibrary {
            showsLibrary = false
            libraryAutoHidden = true
        } else if wide && libraryAutoHidden {
            showsLibrary = true
            libraryAutoHidden = false
        }
    }
}

enum Preference {
    static let experimental = "showsExperimentalTools"
    static let technical = "showsTechnicalDetails"
    /// Treat photos without a colour profile as sRGB instead of asking each time.
    static let assumeSRGB = "treatsUntaggedPhotosAsSRGB"
    /// Whether the photo colour readout is shown under the viewer.
    static let stillReadout = "showsPhotoColourReadout"
    /// Whether the Tone Curve and Split Tone sections of the Adjust panel are open (N12).
    static let toneCurveOpen = "showsToneCurve"
    static let splitToneOpen = "showsSplitTone"
    /// JPEG quality for photo exports, 0.5 to 1 (N13).
    static let jpegQuality = "jpegExportQuality"
    static let includeLocation = "exportIncludesLocation"
    static let scopeKind = "scopeKind"
    static let photoSize = "exportPhotoSize"
    /// The photo format ⌘E and the batch export start with. Shared with the batch sheet.
    static let photoFormat = "photoBatchExportFormat"
    /// Make a copy of the library every week. On unless it was turned off (N23).
    static let weeklyBackups = "makesWeeklyBackups"
}

enum GuideTopic: String, CaseIterable, Identifiable {
    case start = "Getting started"
    case match = "Match a look"
    case styles = "Styles"
    case adjust = "Fine-tune"
    case protect = "Protect colours"
    case decisions = "Save, approve and teach"
    case themes = "Themes"
    case video = "Video"
    case export = "Export"
    case storage = "Remove things and free space"
    case projects = "Move a project"
    case experimental = "Experimental tools"
    case shortcuts = "Keyboard shortcuts"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .start: "flag"
        case .match: "wand.and.stars"
        case .styles: "camera.filters"
        case .adjust: "slider.horizontal.3"
        case .protect: "shield.lefthalf.filled"
        case .decisions: "checkmark.seal"
        case .themes: "swatchpalette"
        case .video: "film"
        case .export: "square.and.arrow.up"
        case .storage: "trash"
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
