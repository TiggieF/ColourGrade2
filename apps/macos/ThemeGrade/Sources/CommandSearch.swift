import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// One action with the name, words and state its menu item uses (N27).
struct AppCommand: Identifiable {
    let id: String
    let title: String
    var keywords: [String] = []
    var shortcut = ""
    let enabled: Bool
    let run: @MainActor () -> Void
}

/// Every command the menus and ⌘K search share, so a search result does exactly what its menu item does.
@MainActor struct CommandCatalogue {
    let studio: Studio
    let video: VideoStudio
    let ui: WorkspaceUI
    var photoFormat = PhotoBatchFormat(rawValue: UserDefaults.standard.string(forKey: Preference.photoFormat) ?? "") ?? .png
    var openWindow: ((String) -> Void)?

    private var isVideo: Bool { studio.asset?.mediaKind == .video }
    private var isStill: Bool { studio.asset?.mediaKind == .still }

    subscript(_ id: String) -> AppCommand {
        all.first { $0.id == id } ?? AppCommand(id: id, title: id, enabled: false, run: {})
    }

    /// The command as a menu button. The caller adds the keyboard shortcut.
    func button(_ id: String) -> some View {
        let command = self[id]
        return Button(command.title, action: command.run).disabled(!command.enabled)
    }

    var all: [AppCommand] {
        let selected = ui.media.ids(in: studio)
        let scopesShown = isVideo ? ui.videoScopes : ui.stillScopes
        let canNudge = isStill && studio.recipe != nil && studio.draft == nil && !studio.isBusy && !studio.isPreviewing
        var list: [AppCommand] = [
            // File
            AppCommand(id: "importPhoto", title: "Import Photo…", keywords: ["open", "add", "picture", "file"], shortcut: "⌘O",
                       enabled: !(video.drawingMask || studio.isImporting)) { studio.pickStill() },
            AppCommand(id: "importVideos", title: "Import Videos…", keywords: ["open", "add", "movie", "clip"], shortcut: "⇧⌘O",
                       enabled: !(video.operation != nil || video.drawingMask)) { video.pick() },
            AppCommand(id: "openSample", title: "Open Sample", keywords: ["example", "try"],
                       enabled: !(video.drawingMask || studio.isImporting)) { studio.openSample() },
            AppCommand(id: "saveVersion", title: "Save Version", keywords: ["save", "keep"], shortcut: "⌘S",
                       enabled: !(studio.clip == nil || (isVideo && video.activeDraft == nil))) {
                if isVideo { video.applyGrade() } else { studio.commitDraft() }
            },
            isVideo
                ? AppCommand(id: "export", title: "Export ProRes Master…", keywords: ["export", "save", "render", "video"], shortcut: "⌘E",
                             enabled: video.canExportVideo
                                && ui.capabilities?.supports(preset: VideoEncodePreset.masterProRes422HQ.rawValue) == true) {
                    video.exportVideo(.masterProRes422HQ)
                }
                : AppCommand(id: "export", title: "Export \(photoFormat.rawValue)…", keywords: ["export", "save", "jpeg", "png"], shortcut: "⌘E",
                             enabled: studio.canExportStill && ui.capabilities?.supports(preset: photoFormat.preset.rawValue) == true) {
                    studio.exportStill(photoFormat.preset, background: photoFormat.background)
                },
            AppCommand(id: "exportAgain",
                       title: studio.lastStillExport.map { "Export Again to “\($0.folder.lastPathComponent)”" } ?? "Export Again",
                       keywords: ["export", "repeat"], shortcut: "⇧⌘E", enabled: !isVideo && studio.canExportAgain) { studio.exportAgain() },
            AppCommand(id: "exportSelected", title: "Export Selected…", keywords: ["export", "batch", "many", "all"],
                       enabled: ui.media.allowsBatch(in: studio)) { ui.media.sheet = .export },
            AppCommand(id: "beforeAfterCard", title: "Before and After Card…", keywords: ["export", "share", "compare", "card"],
                       enabled: isStill && studio.canExportStill) { studio.exportBeforeAfter() },
            AppCommand(id: "exportLUT", title: "Colours as a LUT (.cube)…", keywords: ["export", "lut", "cube", "resolve"],
                       enabled: isVideo ? video.canExportVideo && ui.capabilities?.supports(preset: "lut_cube_global") == true
                                        : studio.canExportStill && ui.capabilities?.supports(preset: "lut_cube_global") == true) {
                if isVideo { video.exportLUT() } else { studio.exportLUT() }
            },
            AppCommand(id: "findOriginals", title: "Find Originals…", keywords: ["missing", "relink", "moved"],
                       enabled: !(studio.coordinator == nil || studio.findingOriginals || video.drawingMask)) { studio.chooseFolderForOriginals() },
            AppCommand(id: "recentlyDeleted", title: "Recently Deleted…", keywords: ["trash", "restore", "removed"],
                       enabled: !(studio.coordinator == nil || video.drawingMask)) { ui.showsRecentlyDeleted = true },
            AppCommand(id: "backUp", title: "Back Up Library…", keywords: ["backup", "copy", "save"],
                       enabled: studio.coordinator != nil) { studio.chooseBackupPlace() },
            // Edit
            AppCommand(id: "undo", title: studio.recentRemoval == nil ? "Undo" : "Undo Remove", keywords: ["back", "revert"], shortcut: "⌘Z",
                       enabled: !((studio.clip == nil && studio.recentRemoval == nil) || video.drawingMask || video.activeDraft != nil)) {
                studio.undo()
            },
            AppCommand(id: "redo", title: "Redo", keywords: ["again"], shortcut: "⇧⌘Z",
                       enabled: !(studio.clip == nil || video.drawingMask || video.activeDraft != nil)) { studio.history(redo: true) },
            AppCommand(id: "copyGrade", title: "Copy Grade", keywords: ["copy", "look"], shortcut: "⇧⌘C",
                       enabled: isStill && studio.copyGradeBlocker() == nil) { studio.copyGrade() },
            AppCommand(id: "pasteGrade", title: "Paste Grade", keywords: ["paste", "look"], shortcut: "⇧⌘V",
                       enabled: isStill && studio.pasteGradeBlocker() == nil) { studio.pasteGrade() },
            AppCommand(id: "remove", title: selected.count > 1 ? "Remove \(selected.count) Photos and Videos" : isVideo ? "Remove Video" : "Remove Photo",
                       keywords: ["delete", "trash"], shortcut: "⌘⌫",
                       enabled: studio.mediaRemovalBlocker(selected, video: video) == nil) { ui.media.remove(selected, in: studio) },
            // View
            viewerMode("viewOriginal", "Original", key: "⌘1", still: .original, video: .original),
            viewerMode("viewSplit", "Before / After", key: "⌘2", still: .split, video: .split),
            viewerMode("viewResult", "Result", key: "⌘3", still: .result, video: .result),
            AppCommand(id: "viewReference", title: "Reference", keywords: ["view"], shortcut: "⌘4",
                       enabled: isStill && studio.referenceImage != nil) { ui.sideBySide = false; studio.viewerMode = .reference },
            AppCommand(id: "sideBySide", title: "Side by Side", keywords: ["compare", "view", "reference"], shortcut: "⌘5",
                       enabled: studio.referenceImage != nil && studio.asset != nil) {
                if isVideo { ui.videoPair = true; video.previewMode = .result } else { studio.viewerMode = .result; ui.sideBySide = true }
            },
            AppCommand(id: "overview", title: ui.showsOverview ? "Close Overview" : "Overview", keywords: ["all", "grid", "tiles", "everything"],
                       shortcut: "⇧⌘G", enabled: studio.project != nil && !studio.clips.isEmpty) { ui.showsOverview.toggle() },
            AppCommand(id: "tidyUp", title: "Tidy Up", keywords: ["blurred", "blurry", "sharp", "duplicates", "copies", "similar", "overview"],
                       enabled: studio.project != nil && !studio.clips.isEmpty && ui.tidyTask == nil) {
                ui.showsOverview = true; ui.startTidy(studio)
            },
            AppCommand(id: "adjustTogether", title: "Adjust Together", keywords: ["selected", "batch", "sliders", "overview"],
                       enabled: ui.media.selected(in: studio).count >= 2 && !ui.overviewBusy) {
                ui.showsOverview = true; ui.together = studio.startTogether(ui.media.ids(in: studio))
            },
            AppCommand(id: "library", title: ui.showsLibrary ? "Hide Library" : "Show Library", keywords: ["sidebar", "media", "list"],
                       shortcut: "⌥⌘1", enabled: true) { ui.showsLibrary.toggle() },
            AppCommand(id: "inspector", title: ui.showsInspector ? "Hide Inspector" : "Show Inspector", keywords: ["panel", "sidebar"],
                       shortcut: "⌥⌘2", enabled: true) { ui.showsInspector.toggle() },
            AppCommand(id: "scopes", title: scopesShown ? "Hide Scopes" : "Show Scopes",
                       keywords: ["scope", "waveform", "parade", "vectorscope", "histogram", "readout"], shortcut: "⌥⌘3",
                       enabled: studio.asset != nil) { if isVideo { ui.videoScopes.toggle() } else { ui.stillScopes.toggle() } },
            AppCommand(id: "zoomIn", title: "Zoom In", keywords: ["bigger", "magnify"], shortcut: "⌘+",
                       enabled: isStill && studio.preview != nil) { ui.zoom(in: true, studio: studio) },
            AppCommand(id: "zoomOut", title: "Zoom Out", keywords: ["smaller"], shortcut: "⌘−",
                       enabled: isStill && studio.fullResolution) { ui.zoom(in: false, studio: studio) },
            AppCommand(id: "fit", title: "Fit to Window", keywords: ["zoom", "whole"], shortcut: "⌘0", enabled: studio.asset != nil) {
                if isVideo { video.setSourceInspection(false) } else { studio.showPixels(false) }
            },
            AppCommand(id: "actualPixels", title: "Actual Pixels (100%)", keywords: ["zoom", "100", "sharp"], shortcut: "⌥⌘0",
                       enabled: studio.asset != nil && !(isVideo && video.playing)) {
                if isVideo { video.setSourceInspection(true) } else { ui.setZoom(1, studio: studio) }
            },
            // Grade
            AppCommand(id: "match", title: "Match to Reference", keywords: ["match", "reference", "copy"], shortcut: "⇧⌘M",
                       enabled: isStill && studio.reference != nil && studio.canFitStillReference) {
                ui.stillPage = .match; studio.fitSelectedReference()
            },
            AppCommand(id: "copyMood", title: "Copy the Mood", keywords: ["mood", "reference", "feel"],
                       enabled: isStill && studio.moodUnavailableReason == nil) { ui.stillPage = .match; studio.copyMood() },
            AppCommand(id: "applySelected", title: "Apply to Selected…", keywords: ["batch", "many", "all", "same"],
                       enabled: ui.media.allowsBatch(in: studio)) { ui.media.sheet = .apply },
            AppCommand(id: "chooseReference", title: studio.primaryReference == nil ? "Choose Reference Photo…" : "Add Reference Photo…",
                       keywords: ["reference", "target"], shortcut: "⇧⌘R",
                       enabled: studio.project != nil && !studio.isImporting
                        && studio.selectedReferences.count < ProjectCoordinator.referenceLimit) {
                studio.pickStill(asReference: true, appendReference: studio.primaryReference != nil)
            },
            AppCommand(id: "learnStyle", title: "Learn a Style…", keywords: ["style", "before", "after", "look"],
                       enabled: studio.coordinator != nil && !video.drawingMask) { ui.learnStyle() },
            AppCommand(id: "saveStyle", title: "Save Grade as Style…", keywords: ["style", "preset", "look"],
                       enabled: isStill && studio.saveStyleUnavailableReason == nil) {
                ui.styleName = .init(action: .saveGrade, name: studio.suggestedStyleName)
            },
            AppCommand(id: "mixStyles", title: "Mix Styles…", keywords: ["style", "blend", "combine"],
                       enabled: studio.styles.count >= 2) { ui.showsInspector = true; ui.mixingStyles = true },
            AppCommand(id: "fourChoices", title: "Four Choices…", keywords: ["pick", "choose", "versions", "help", "suggest"],
                       enabled: isStill && studio.styleUnavailableReason == nil) { ui.fourChoices = studio.startFourChoices() },
            AppCommand(id: "makeClearer", title: "Make Clearer", keywords: ["sharpen", "clarity", "detail", "sharp"],
                       enabled: isStill && studio.recipe?.detail == nil && studio.clarityUnavailableReason == nil) {
                ui.stillPage = .adjust; studio.makeClearer()
            },
            AppCommand(id: "noise", title: "Noise and Finish", keywords: ["noise", "grain", "glow", "denoise", "effects"],
                       enabled: isStill) { ui.showsInspector = true; ui.stillPage = .adjust },
            AppCommand(id: "crop", title: "Crop and Straighten", keywords: ["crop", "straighten", "rotate", "aspect", "level"],
                       enabled: isStill) { ui.showsInspector = true; ui.stillPage = .adjust },
            AppCommand(id: "reset", title: "Reset Adjustments", keywords: ["clear", "remove"],
                       enabled: isStill && studio.recipe != nil) { studio.reset() },
            AppCommand(id: "approve", title: "Approve", keywords: ["review", "done"],
                       enabled: isStill && studio.canReviewStillGrade) { studio.approveWorking() },
            AppCommand(id: "teach", title: "Teach This Theme…", keywords: ["theme", "learn"],
                       enabled: isStill && !studio.isBusy && studio.canReviewStillGrade) { ui.stillPage = .history; ui.confirmTeach = true },
            panel("matchPanel", "Match Panel", .match, key: "⌃⌘1"),
            panel("adjustPanel", "Adjust Panel", .adjust, key: "⌃⌘2"),
            panel("protectPanel", "Protect Panel", .protect, key: "⌃⌘3"),
            panel("historyPanel", "History Panel", .history, key: "⌃⌘4"),
            // Go
            AppCommand(id: "next", title: "Next Photo or Clip", keywords: ["go", "forward"], shortcut: "⌘]",
                       enabled: studio.adjacentClipID(1) != nil && !video.drawingMask) { move(1) },
            AppCommand(id: "previous", title: "Previous Photo or Clip", keywords: ["go", "back"], shortcut: "⌘[",
                       enabled: studio.adjacentClipID(-1) != nil && !video.drawingMask) { move(-1) },
        ]
        // Small steps on the open photo, each saved as a version like a slider.
        let nudges: [(String, String, [String], WritableKeyPath<OpsV1, Double>, Double)] = [
            ("warmer", "Warmer", ["warm", "temperature", "yellow"], \.warmth, 0.05),
            ("cooler", "Cooler", ["cool", "cold", "blue", "temperature"], \.warmth, -0.05),
            ("brighter", "Brighter", ["lighter", "exposure", "bright"], \.exposureEV, 0.15),
            ("darker", "Darker", ["exposure", "dark"], \.exposureEV, -0.15),
            ("moreContrast", "More Contrast", ["contrast", "punch"], \.contrast, 0.05),
            ("lessContrast", "Less Contrast", ["contrast", "flat"], \.contrast, -0.05),
            ("moreSaturation", "More Colour", ["saturation", "vivid", "colour", "color"], \.saturation, 0.1),
            ("lessSaturation", "Less Colour", ["saturation", "muted", "colour", "color"], \.saturation, -0.1),
        ]
        for (id, title, keywords, key, step) in nudges {
            list.append(AppCommand(id: id, title: title, keywords: keywords, enabled: canNudge) { studio.nudge(key, by: step, label: title) })
        }
        // Each style on every tile of the Overview, as its menu does.
        for style in studio.styles {
            list.append(AppCommand(id: "try-\(style.id)", title: "Try \u{201C}\(style.name)\u{201D} on Everything",
                                   keywords: ["style", "look", "preview", "overview", "try"],
                                   enabled: studio.project != nil && !studio.clips.isEmpty && (!ui.overviewBusy || ui.triedStyle != nil)) {
                ui.showsOverview = true; ui.tryStyle(style, studio: studio)
            })
        }
        for vision in ColourVision.allCases {
            list.append(AppCommand(id: "vision-\(vision.rawValue)",
                                   title: vision == .typical ? "See in Typical Colour Vision" : "See as \(vision.title)",
                                   keywords: ["colour", "color", "blind", "vision", "accessibility"],
                                   enabled: ui.colourVision != vision) { ui.colourVision = vision })
        }
        if let openWindow {
            list.append(AppCommand(id: "guide", title: "ThemeGrade Guide", keywords: ["help", "manual"], shortcut: "⌘?", enabled: true) {
                ui.helpTopic = .start; openWindow("guide")
            })
            list.append(AppCommand(id: "shortcuts", title: "Keyboard Shortcuts", keywords: ["help", "keys"], shortcut: "⌥⌘/", enabled: true) {
                openWindow("shortcuts")
            })
        }
        return list
    }

    private func viewerMode(_ id: String, _ title: String, key: String, still: Studio.ViewerMode,
                            video mode: VideoStudio.PreviewMode) -> AppCommand {
        AppCommand(id: id, title: title, keywords: ["view", "compare"], shortcut: key, enabled: studio.asset != nil) {
            if isVideo { ui.videoPair = false; video.previewMode = mode } else { ui.sideBySide = false; studio.viewerMode = still }
        }
    }

    private func panel(_ id: String, _ title: String, _ page: ToolPage, key: String) -> AppCommand {
        AppCommand(id: id, title: title, keywords: ["panel", "inspector"], shortcut: key, enabled: isStill) {
            ui.showsInspector = true; ui.stillPage = page
        }
    }

    private func move(_ offset: Int) {
        if let id = studio.adjacentClipID(offset) { studio.selectClip(id) }
    }

    /// Best first: a title word that starts with what was typed, then a keyword, then anywhere in the title.
    /// Commands that can run come before those that can't.
    static func search(_ query: String, in commands: [AppCommand]) -> [AppCommand] {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return commands }
        func score(_ command: AppCommand) -> Int? {
            let title = command.title.lowercased()
            let titleWords = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            var total = 0
            for word in words {
                if titleWords.first == word { total += 120 }
                else if titleWords.contains(word) { total += 100 }
                else if titleWords.contains(where: { $0.hasPrefix(word) }) { total += 80 }
                else if command.keywords.contains(word) { total += 60 }
                else if command.keywords.contains(where: { $0.hasPrefix(word) }) { total += 40 }
                else if title.contains(word) { total += 20 }
                else { return nil }
            }
            return total
        }
        return commands.enumerated().compactMap { index, command in score(command).map { (command, $0, index) } }
            .sorted { ($0.0.enabled ? 1 : 0, $0.1, -$0.2) > ($1.0.enabled ? 1 : 0, $1.1, -$1.2) }
            .map(\.0)
    }
}

extension Studio {
    /// One small step on a slider, saved as a version like letting go of it.
    func nudge(_ key: WritableKeyPath<OpsV1, Double>, by step: Double, label: String) {
        guard var next = recipe, draft == nil, !isBusy else { return }
        let ranges: [WritableKeyPath<OpsV1, Double>: ClosedRange<Double>] = [
            \.exposureEV: -4...4, \.warmth: -1...1, \.tint: -1...1, \.contrast: 0.5...1.5, \.saturation: 0...2,
        ]
        let range = ranges[key] ?? -1...1
        let value = min(range.upperBound, max(range.lowerBound, next.globalOps[keyPath: key] + step))
        guard value != next.globalOps[keyPath: key] else { return }
        next.globalOps[keyPath: key] = value
        commit(next, label: label)
    }
}

/// ⌘K: type what you want to do (N27).
struct CommandSearchSheet: View {
    let catalogue: CommandCatalogue
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var chosen = 0
    @FocusState private var typing: Bool

    private var results: [AppCommand] { Array(CommandCatalogue.search(query, in: catalogue.all).prefix(12)) }

    var body: some View {
        let results = results
        VStack(alignment: .leading, spacing: 0) {
            TextField("Search commands, for example warmer, export or crop", text: $query)
                .textFieldStyle(.plain).font(.title3).padding(14)
                .focused($typing)
                .onSubmit { run(results) }
                .onChange(of: query) { chosen = 0 }
                .onKeyPress(.downArrow) { chosen = min(results.count - 1, chosen + 1); return .handled }
                .onKeyPress(.upArrow) { chosen = max(0, chosen - 1); return .handled }
                .accessibilityLabel("Search commands")
            Divider()
            if results.isEmpty {
                Text("No command matches “\(query)”.").foregroundStyle(Desk.muted).padding(14)
            }
            ForEach(Array(results.enumerated()), id: \.element.id) { index, command in
                HStack {
                    Text(command.title)
                    Spacer()
                    Text(command.shortcut).foregroundStyle(Desk.muted)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(index == chosen ? Desk.accent.opacity(0.18) : .clear)
                .foregroundStyle(command.enabled ? Color.primary : Desk.muted)
                .contentShape(Rectangle())
                .onTapGesture { chosen = index; run(results) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(index == chosen ? .isSelected : [])
                .accessibilityHint(command.enabled ? "" : "Not available now")
            }
        }
        .frame(width: 520)
        .padding(.bottom, 8)
        .onAppear { typing = true }
        .onExitCommand { dismiss() }
    }

    private func run(_ results: [AppCommand]) {
        guard results.indices.contains(chosen), results[chosen].enabled else { return }
        let command = results[chosen]
        dismiss()
        command.run()
    }
}
