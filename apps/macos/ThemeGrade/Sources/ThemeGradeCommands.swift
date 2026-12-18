import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Menu bar commands. Every main action in the panels also has a menu item here.
struct ThemeGradeCommands: Commands {
    let studio: Studio
    let video: VideoStudio
    let ui: WorkspaceUI
    @AppStorage(Preference.photoFormat) private var photoFormat = PhotoBatchFormat.png

    private var isVideo: Bool { studio.asset?.mediaKind == .video }
    private var isStill: Bool { studio.asset?.mediaKind == .still }

    /// The commands the menus and ⌘K search share (N27).
    private var commands: CommandCatalogue {
        CommandCatalogue(studio: studio, video: video, ui: ui, photoFormat: photoFormat)
    }

    var body: some Commands {
        let commands = commands
        CommandGroup(replacing: .newItem) {
            commands.button("importPhoto").keyboardShortcut("o")
            commands.button("importVideos").keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Import Final Cut Timeline…") { video.pickFinalCutTimeline() }
                .disabled(video.operation != nil || video.drawingMask)
            ExperimentalImportItem(studio: studio, video: video, ui: ui)
            Divider()
            commands.button("openSample")
            Button("Open ThemeGrade Bundle…") { studio.importProjectBundle() }.disabled(video.drawingMask)
            Button("Import Theme…") { studio.importTheme() }.disabled(video.drawingMask)
            Menu("Save Project Bundle") {
                Button("Linked Originals…") { studio.exportProjectBundle(includingSources: false) }
                Button("Include Original Sources…") { studio.exportProjectBundle(includingSources: true) }
            }.disabled(studio.project == nil || video.projectHasDraft)
        }
        CommandGroup(after: .saveItem) {
            commands.button("saveVersion").keyboardShortcut("s")
            Divider()
            if isVideo {
                commands.button("export").keyboardShortcut("e")
                Menu("Export") { VideoExportItems(video: video, capabilities: ui.capabilities) }
                    .disabled(!video.canExportVideo)
            } else {
                // ⌘E uses the format chosen in Settings → Export (N13).
                commands.button("export").keyboardShortcut("e")
                commands.button("exportAgain").keyboardShortcut("e", modifiers: [.command, .shift])
                Menu("Export") { StillExportItems(studio: studio, capabilities: ui.capabilities) }
                    .disabled(!studio.canExportStill)
            }
            commands.button("exportSelected")
            Divider()
            commands.button("findOriginals")
            commands.button("recentlyDeleted")
            commands.button("backUp")
        }
        CommandGroup(replacing: .undoRedo) {
            commands.button("undo").keyboardShortcut("z")
            commands.button("redo").keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            commands.button("copyGrade").keyboardShortcut("c", modifiers: [.command, .shift])
            commands.button("pasteGrade").keyboardShortcut("v", modifiers: [.command, .shift])
            Divider()
            commands.button("remove").keyboardShortcut(.delete, modifiers: .command)
        }
        CommandGroup(before: .toolbar) {
            commands.button("viewOriginal").keyboardShortcut("1")
            commands.button("viewSplit").keyboardShortcut("2")
            commands.button("viewResult").keyboardShortcut("3")
            commands.button("viewReference").keyboardShortcut("4")
            commands.button("sideBySide").keyboardShortcut("5")
            Divider()
            // G alone opens it too, from the viewer's key handler (N24).
            commands.button("overview").keyboardShortcut("g", modifiers: [.command, .shift])
            commands.button("library").keyboardShortcut("1", modifiers: [.command, .option])
            commands.button("inspector").keyboardShortcut("2", modifiers: [.command, .option])
            commands.button("scopes").keyboardShortcut("3", modifiers: [.command, .option])
            Picker("See as Colour-Blind", selection: Bindable(ui).colourVision) {
                ForEach(ColourVision.allCases) { Text($0.title).tag($0) }
            }
            Divider()
            commands.button("zoomIn").keyboardShortcut("+")
            commands.button("zoomOut").keyboardShortcut("-")
            commands.button("fit").keyboardShortcut("0")
            commands.button("actualPixels").keyboardShortcut("0", modifiers: [.command, .option])
            Divider()
        }
        CommandMenu("Grade") {
            commands.button("match").keyboardShortcut("m", modifiers: [.command, .shift])
            commands.button("copyMood")
            commands.button("applySelected")
            commands.button("chooseReference").keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            commands.button("learnStyle")
            commands.button("saveStyle")
            commands.button("mixStyles")
            Divider()
            commands.button("fourChoices")
            commands.button("makeClearer")
            commands.button("reset")
            Divider()
            commands.button("approve")
            commands.button("teach")
            Divider()
            commands.button("matchPanel").keyboardShortcut("1", modifiers: [.command, .control])
            commands.button("adjustPanel").keyboardShortcut("2", modifiers: [.command, .control])
            commands.button("protectPanel").keyboardShortcut("3", modifiers: [.command, .control])
            commands.button("historyPanel").keyboardShortcut("4", modifiers: [.command, .control])
        }
        CommandMenu("Go") {
            commands.button("next").keyboardShortcut("]")
            commands.button("previous").keyboardShortcut("[")
            Divider()
            Button("Search Commands…") { ui.showsCommandSearch = true }.keyboardShortcut("k")
        }
        CommandGroup(replacing: .help) { HelpMenuItems(ui: ui) }
    }

}

private struct ExperimentalImportItem: View {
    let studio: Studio
    let video: VideoStudio
    let ui: WorkspaceUI
    @AppStorage(Preference.experimental) private var experimental = false

    var body: some View {
        if experimental {
            Button("Develop Camera Media (Experimental)…") {
                video.stop()
                ui.showsCameraDevelopment = true
            }.disabled(video.operation != nil || studio.isImporting || studio.isBusy || video.drawingMask)
        }
    }
}

private struct HelpMenuItems: View {
    let ui: WorkspaceUI
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("ThemeGrade Guide") { ui.helpTopic = .start; openWindow(id: "guide") }
            .keyboardShortcut("?", modifiers: .command)
        Button("Keyboard Shortcuts") { openWindow(id: "shortcuts") }
            .keyboardShortcut("/", modifiers: [.command, .option])
    }
}

extension Studio {
    /// The neighbouring photo or clip in the project's media order.
    func adjacentClipID(_ offset: Int) -> UUID? {
        guard !clips.isEmpty else { return nil }
        guard let current = clip, let index = clips.firstIndex(where: { $0.id == current.id }) else {
            return offset > 0 ? clips.first?.id : nil
        }
        let next = index + offset
        return clips.indices.contains(next) ? clips[next].id : nil
    }
}
