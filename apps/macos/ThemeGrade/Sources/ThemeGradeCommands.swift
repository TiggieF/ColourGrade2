import SwiftUI
import ThemeGradeContracts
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

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Import Photo…") { studio.pickStill() }.keyboardShortcut("o")
                .disabled(video.drawingMask || studio.isImporting)
            Button("Import Videos…") { video.pick() }.keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(video.operation != nil || video.drawingMask)
            Button("Import Final Cut Timeline…") { video.pickFinalCutTimeline() }
                .disabled(video.operation != nil || video.drawingMask)
            ExperimentalImportItem(studio: studio, video: video, ui: ui)
            Divider()
            Button("Open Sample") { studio.openSample() }.disabled(video.drawingMask || studio.isImporting)
            Button("Open ThemeGrade Bundle…") { studio.importProjectBundle() }.disabled(video.drawingMask)
            Button("Import Theme…") { studio.importTheme() }.disabled(video.drawingMask)
            Menu("Save Project Bundle") {
                Button("Linked Originals…") { studio.exportProjectBundle(includingSources: false) }
                Button("Include Original Sources…") { studio.exportProjectBundle(includingSources: true) }
            }.disabled(studio.project == nil || video.projectHasDraft)
        }
        CommandGroup(after: .saveItem) {
            Button("Save Version") {
                if isVideo { video.applyGrade() } else { studio.commitDraft() }
            }
            .keyboardShortcut("s")
            .disabled(studio.clip == nil || (isVideo && video.activeDraft == nil))
            Divider()
            if isVideo {
                Button("Export ProRes Master…") { video.exportVideo(.masterProRes422HQ) }
                    .keyboardShortcut("e")
                    .disabled(!video.canExportVideo || ui.capabilities?.supports(preset: VideoEncodePreset.masterProRes422HQ.rawValue) != true)
                Menu("Export") { VideoExportItems(video: video, capabilities: ui.capabilities) }
                    .disabled(!video.canExportVideo)
            } else {
                // ⌘E uses the format chosen in Settings → Export (N13).
                Button("Export \(photoFormat.rawValue)…") {
                    studio.exportStill(photoFormat.preset, background: photoFormat.background)
                }
                    .keyboardShortcut("e")
                    .disabled(!studio.canExportStill || ui.capabilities?.supports(preset: photoFormat.preset.rawValue) != true)
                Button(studio.lastStillExport.map { "Export Again to “\($0.folder.lastPathComponent)”" } ?? "Export Again") {
                    studio.exportAgain()
                }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!studio.canExportAgain)
                Menu("Export") { StillExportItems(studio: studio, capabilities: ui.capabilities) }
                    .disabled(!studio.canExportStill)
            }
            ExportSelectedPhotosItem(studio: studio, ui: ui)
            Divider()
            Button("Find Originals…") { studio.chooseFolderForOriginals() }
                .disabled(studio.coordinator == nil || studio.findingOriginals || video.drawingMask)
            Button("Recently Deleted…") { ui.showsRecentlyDeleted = true }.disabled(studio.coordinator == nil || video.drawingMask)
            Button("Back Up Library…") { studio.chooseBackupPlace() }.disabled(studio.coordinator == nil)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(studio.recentRemoval == nil ? "Undo" : "Undo Remove") { studio.undo() }.keyboardShortcut("z")
                .disabled((studio.clip == nil && studio.recentRemoval == nil) || video.drawingMask || video.activeDraft != nil)
            Button("Redo") { studio.history(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(studio.clip == nil || video.drawingMask || video.activeDraft != nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Grade") { studio.copyGrade() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!isStill || studio.copyGradeBlocker() != nil)
            Button("Paste Grade") { studio.pasteGrade() }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .disabled(!isStill || studio.pasteGradeBlocker() != nil)
            Divider()
            let selected = ui.media.ids(in: studio)
            Button(selected.count > 1 ? "Remove \(selected.count) Photos and Videos" : isVideo ? "Remove Video" : "Remove Photo") {
                ui.media.remove(selected, in: studio)
            }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(studio.mediaRemovalBlocker(selected, video: video) != nil)
        }
        CommandGroup(before: .toolbar) {
            viewerMode("Original", key: "1", still: .original, video: .original)
            viewerMode("Before / After", key: "2", still: .split, video: .split)
            viewerMode("Result", key: "3", still: .result, video: .result)
            Button("Reference") { ui.sideBySide = false; studio.viewerMode = .reference }
                .keyboardShortcut("4").disabled(!isStill || studio.referenceImage == nil)
            Button("Side by Side") {
                if isVideo { ui.videoPair = true; video.previewMode = .result }
                else { studio.viewerMode = .result; ui.sideBySide = true }
            }.keyboardShortcut("5").disabled(studio.referenceImage == nil || studio.asset == nil)
            Divider()
            // G alone opens it too, from the viewer's key handler (N24).
            Button(ui.showsOverview ? "Close Overview" : "Overview") { ui.showsOverview.toggle() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(studio.project == nil || studio.clips.isEmpty)
            Button(ui.showsLibrary ? "Hide Library" : "Show Library") { ui.showsLibrary.toggle() }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button(ui.showsInspector ? "Hide Inspector" : "Show Inspector") { ui.showsInspector.toggle() }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Button(scopesShown ? "Hide Colour Readout" : "Show Colour Readout") {
                if isVideo { ui.videoScopes.toggle() } else { ui.stillScopes.toggle() }
            }.keyboardShortcut("3", modifiers: [.command, .option]).disabled(studio.asset == nil)
            Divider()
            Button("Zoom In") { ui.zoom(in: true, studio: studio) }
                .keyboardShortcut("+").disabled(!isStill || studio.preview == nil)
            Button("Zoom Out") { ui.zoom(in: false, studio: studio) }
                .keyboardShortcut("-").disabled(!isStill || !studio.fullResolution)
            Button("Fit to Window") {
                if isVideo { video.setSourceInspection(false) } else { studio.showPixels(false) }
            }.keyboardShortcut("0").disabled(studio.asset == nil)
            Button("Actual Pixels (100%)") {
                if isVideo { video.setSourceInspection(true) }
                else { ui.setZoom(1, studio: studio) }
            }.keyboardShortcut("0", modifiers: [.command, .option]).disabled(studio.asset == nil || (isVideo && video.playing))
            Divider()
        }
        CommandMenu("Grade") {
            Button("Match to Reference") { ui.stillPage = .match; studio.fitSelectedReference() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!isStill || studio.reference == nil || !studio.canFitStillReference)
            Button("Copy the Mood") { ui.stillPage = .match; studio.copyMood() }
                .disabled(!isStill || studio.moodUnavailableReason != nil)
            ApplyToSelectedPhotosItem(studio: studio, ui: ui)
            Button(studio.primaryReference == nil ? "Choose Reference Photo…" : "Add Reference Photo…") {
                studio.pickStill(asReference: true, appendReference: studio.primaryReference != nil)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(studio.project == nil || studio.isImporting || studio.selectedReferences.count >= ProjectCoordinator.referenceLimit)
            Divider()
            Button("Learn a Style…") { ui.learnStyle() }.disabled(studio.coordinator == nil || video.drawingMask)
            Button("Save Grade as Style…") {
                ui.styleName = .init(action: .saveGrade, name: studio.unusedStyleName(studio.clip.map(studio.clipName) ?? ""))
            }.disabled(!isStill || studio.saveStyleUnavailableReason != nil)
            Divider()
            Button("Make Clearer") { ui.stillPage = .adjust; studio.makeClearer() }
                .disabled(!isStill || studio.recipe?.detail != nil || studio.clarityUnavailableReason != nil)
            Button("Reset Adjustments") { studio.reset() }.disabled(!isStill || studio.recipe == nil)
            Divider()
            Button("Approve") { studio.approveWorking() }
                .disabled(!isStill || !studio.canReviewStillGrade)
            Button("Teach This Theme…") { ui.stillPage = .history; ui.confirmTeach = true }
                .disabled(!isStill || studio.isBusy || !studio.canReviewStillGrade)
            Divider()
            panel("Match Panel", .match, key: "1")
            panel("Adjust Panel", .adjust, key: "2")
            panel("Protect Panel", .protect, key: "3")
            panel("History Panel", .history, key: "4")
        }
        CommandMenu("Go") {
            Button("Next Photo or Clip") { move(1) }.keyboardShortcut("]")
                .disabled(studio.adjacentClipID(1) == nil || video.drawingMask)
            Button("Previous Photo or Clip") { move(-1) }.keyboardShortcut("[")
                .disabled(studio.adjacentClipID(-1) == nil || video.drawingMask)
        }
        CommandGroup(replacing: .help) { HelpMenuItems(ui: ui) }
    }

    private var scopesShown: Bool { isVideo ? ui.videoScopes : ui.stillScopes }

    private func viewerMode(_ title: String, key: KeyEquivalent, still: Studio.ViewerMode,
                            video mode: VideoStudio.PreviewMode) -> some View {
        Button(title) {
            if isVideo { ui.videoPair = false; video.previewMode = mode }
            else { ui.sideBySide = false; studio.viewerMode = still }
        }.keyboardShortcut(key).disabled(studio.asset == nil)
    }

    private func panel(_ title: String, _ page: ToolPage, key: KeyEquivalent) -> some View {
        Button(title) { ui.showsInspector = true; ui.stillPage = page }
            .keyboardShortcut(key, modifiers: [.command, .control]).disabled(!isStill)
    }

    private func move(_ offset: Int) {
        if let id = studio.adjacentClipID(offset) { studio.selectClip(id) }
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
