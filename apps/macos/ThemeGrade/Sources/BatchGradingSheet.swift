import AppKit
import SwiftUI
import ThemeGradeMedia
import ThemeGradePersistence

/// Media marked in the library with ⌘-click and ⇧-click, and the batch sheet being set up (N6).
/// The open photo or clip always counts as selected; a plain click opens one item and clears the rest.
@MainActor @Observable
final class MediaSelection {
    enum Sheet { case apply, export }

    /// Items marked besides the open one.
    var marked: Set<UUID> = []
    var anchor: UUID?
    var sheet: Sheet?
    /// The style the apply sheet opens with, when it was opened from a style.
    var batchStyle: UUID?
    /// Whether that style starts adapted to each photo. Trying a style in the Overview shows it as learned (N27).
    var batchStyleAdapts = true
    /// The running batch's sheet was put away with Keep Working; its progress shows in the status bar (N26).
    var batchHidden = false

    /// The open item and every marked item, in media order.
    func selected(in studio: Studio) -> [ClipRecord] {
        studio.clips.filter { $0.id == studio.clip?.id || marked.contains($0.id) }
    }

    func ids(in studio: Studio) -> Set<UUID> { Set(selected(in: studio).map(\.id)) }

    func photos(in studio: Studio) -> [ClipRecord] {
        selected(in: studio).filter { studio.mediaLibrary[$0.sourceAssetID]?.mediaKind == .still }
    }

    func videos(in studio: Studio) -> [ClipRecord] {
        selected(in: studio).filter { studio.mediaLibrary[$0.sourceAssetID]?.mediaKind == .video }
    }

    /// Several photos or videos are selected (N26).
    func allowsBatch(in studio: Studio) -> Bool {
        selected(in: studio).count > 1 && studio.photoBatch?.isRunning != true
    }

    /// ⌘-click adds or removes an item, ⇧-click selects a run of items, a plain click opens one.
    func click(_ id: UUID, in studio: Studio, order: [UUID], modifiers: NSEvent.ModifierFlags = MediaSelection.clickModifiers) {
        if modifiers.contains(.command) {
            toggle(id, in: studio)
        } else if modifiers.contains(.shift), let start = anchor ?? studio.clip?.id,
                  let from = order.firstIndex(of: start), let to = order.firstIndex(of: id) {
            marked = Set(order[min(from, to)...max(from, to)])
        } else {
            marked = []
            anchor = id
            studio.selectClip(id)
        }
    }

    /// The modifier keys of the click being handled. The click's own event is exact; the keyboard's
    /// current state can miss modifiers that arrive with the click, as assistive tools send them.
    static var clickModifiers: NSEvent.ModifierFlags {
        if let event = NSApp?.currentEvent,
           [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp].contains(event.type) {
            return event.modifierFlags
        }
        return NSEvent.modifierFlags
    }

    func toggle(_ id: UUID, in studio: Studio) {
        anchor = id
        guard id != studio.clip?.id else { return }
        if marked.contains(id) { marked.remove(id) } else { marked.insert(id) }
    }

    func clear() {
        marked = []
        anchor = nil
    }

    /// Removes photos and videos from the project, and takes them out of the selection.
    func remove(_ ids: Set<UUID>, in studio: Studio) {
        studio.removeMedia(ids)
        marked.subtract(ids)
        if let anchor, ids.contains(anchor) { self.anchor = nil }
    }
}

extension View {
    /// Presents the batch sheets for the selected photos.
    func photoBatches(studio: Studio, video: VideoStudio) -> some View { modifier(PhotoBatchHost(studio: studio, video: video)) }

    /// Shows that a library row is part of the selection without being the open item.
    func mediaMark(_ marked: Bool, name: String, toggle: @escaping () -> Void) -> some View {
        background(marked ? Desk.accent.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if marked { RoundedRectangle(cornerRadius: 6).stroke(Desk.accent.opacity(0.4), lineWidth: 1) }
            }
            .accessibilityAddTraits(marked ? .isSelected : [])
            .accessibilityAction(named: Text(marked ? "Remove \(name) from selection" : "Add \(name) to selection"), toggle)
    }
}

private struct PhotoBatchHost: ViewModifier {
    let studio: Studio
    let video: VideoStudio
    @Environment(WorkspaceUI.self) private var ui

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { ui.media.sheet != nil || (studio.photoBatch != nil && !ui.media.batchHidden) },
                                        set: { if !$0 { close() } })) {
                Group {
                    if let batch = studio.photoBatch, ui.media.sheet == nil {
                        PhotoBatchProgressSheet(batch: batch, close: close, keepWorking: { ui.media.batchHidden = true })
                    } else if ui.media.sheet == .export {
                        PhotoBatchExportSheet(studio: studio, video: video, media: ui.media, capabilities: ui.capabilities)
                    } else {
                        PhotoBatchApplySheet(studio: studio, media: ui.media)
                    }
                }
                .interactiveDismissDisabled(studio.photoBatch?.isRunning == true)
            }
            .onChange(of: studio.project?.id) { ui.media.clear() }
            // A new import opens the new item; keep only what the person chose after that.
            .onChange(of: studio.clips.count) { ui.media.clear() }
    }

    private func close() {
        ui.media.sheet = nil
        if studio.photoBatch?.isRunning == false { studio.photoBatch = nil }
    }
}

/// The status bar line for a batch whose sheet was put away: progress, Pause or Resume, and Show (N26).
struct HiddenBatchStatus: View {
    let studio: Studio
    let media: MediaSelection

    var body: some View {
        if media.batchHidden, let batch = studio.photoBatch {
            if batch.isRunning {
                Text("\(batch.title)\(batch.paused ? ", paused" : "…") \(batch.photoCount - batch.remainingCount) of \(batch.photoCount)")
                    .lineLimit(1).monospacedDigit()
                Button(batch.paused ? "Resume" : "Pause") { batch.paused ? batch.resume() : batch.pause() }
                    .disabled(batch.stopping)
            } else {
                Text(batch.summary).lineLimit(1)
            }
            Button("Show") { media.batchHidden = false }
        }
    }
}

/// Shared frame for the batch sheets: dark Desk panel, header, body and a button row.
private struct BatchSheetFrame<Content: View, Buttons: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskHeader(title, symbol)
            content
            HStack(spacing: 8) { buttons }
        }
        .padding(20)
        .frame(width: 500, alignment: .leading)
        .background(Desk.panel)
        .preferredColorScheme(.dark)
        .tint(Desk.accent)
    }
}

private struct BatchNote: View {
    let text: String
    var symbol = "info.circle"
    var body: some View {
        Label { DeskHint(text) } icon: { Image(systemName: symbol).foregroundStyle(Desk.muted) }
    }
}

/// Lists videos in the selection that a match or a mood leaves out; each video is matched on its own.
private struct SkippedVideos: View {
    let studio: Studio
    let selection: [ClipRecord]

    var body: some View {
        let videos = selection.filter { studio.mediaLibrary[$0.sourceAssetID]?.mediaKind == .video }.map(studio.clipName)
        if !videos.isEmpty {
            BatchNote(text: "Skipped: \(videos.joined(separator: ", ")). Match each video on its own in Match.",
                      symbol: "film")
        }
    }
}

/// "1 Photo", "3 Photos and 2 Videos".
private func itemCount(photos: Int, videos: Int) -> String {
    func part(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }
    if videos == 0 { return part(photos, "Photo") }
    if photos == 0 { return part(videos, "Video") }
    return part(photos, "Photo") + " and " + part(videos, "Video")
}

struct PhotoBatchApplySheet: View {
    let studio: Studio
    let media: MediaSelection
    @State private var mode = PhotoBatchMode.sameGrade
    @State private var strength = 1.0
    @State private var styleStrength = 1.0
    @State private var moodStrength = 1.0
    @State private var styleID: UUID?
    @State private var adapts = true

    private var style: StyleRecord? { studio.styles.first { $0.id == styleID } }

    var body: some View {
        let selection = media.selected(in: studio)
        let photos = media.photos(in: studio)
        let videos = mode.takesVideos ? media.videos(in: studio) : []
        let source = studio.asset?.mediaKind == .still ? studio.clip : nil
        let targets = (mode == .sameGrade ? photos.filter { $0.id != source?.id } : photos) + videos
        let videoCount = videos.count
        let spatial = studio.photosWithSpatialEdits(photos)
        let blocker = reason(targets: targets, source: source)
        BatchSheetFrame(title: "Apply to Selected", symbol: "square.stack.3d.down.right") {
            DeskHint("Each photo or video gets a new version, so Undo works one by one. Nothing is approved or taught to the theme.")
            Picker("Mode", selection: $mode) {
                ForEach(PhotoBatchMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup).labelsHidden()
            .accessibilityLabel("How to grade the selected photos")
            Group {
                switch mode {
                case .sameGrade:
                    DeskHint(source.map {
                        "Copies the saved exposure, white balance, contrast, curve, colour and any LUT of “\(studio.clipName($0))” to each photo."
                    } ?? "Open the photo whose grade you want to copy.")
                case .matchReference:
                    DeskHint("Matches every photo to the active reference on its own, as Match to Reference does, with the current match settings.")
                    amount("Match strength", $strength)
                case .copyMood:
                    DeskHint("Gives every photo the light and colours of the active reference, even from a different scene. Skin changes least. It replaces any LUT or style a photo has.")
                    amount("Mood strength", $moodStrength)
                case .useStyle:
                    if studio.styles.isEmpty {
                        DeskHint("You have no styles yet. Learn one from a before and after, or save a grade as a style, in the Match panel.")
                    } else {
                        Picker("Style", selection: $styleID) {
                            ForEach(studio.styles) { Text($0.name).tag(Optional($0.id)) }
                        }.fixedSize()
                        amount("Style strength", $styleStrength)
                        Toggle("Adapt to each photo", isOn: $adapts).toggleStyle(DeskToggle()).fixedSize()
                        DeskHint("Adjusts exposure, contrast and saturation to how each photo starts. Videos use the style as it was learned. The style replaces any LUT.")
                    }
                }
            }
            if !spatial.isEmpty || (mode == .sameGrade && studio.recipe?.hasSpatialEdits == true) {
                BatchNote(text: "Regions and protected areas are not copied. Each photo keeps its own.",
                          symbol: "shield.lefthalf.filled")
            }
            if !mode.takesVideos { SkippedVideos(studio: studio, selection: selection) }
            if let blocker { BatchNote(text: blocker, symbol: "exclamationmark.circle") }
        } buttons: {
            Spacer()
            Button("Cancel") { media.sheet = nil }
                .buttonStyle(DeskButton()).keyboardShortcut(.cancelAction)
            Button("Apply to " + itemCount(photos: targets.count - videoCount, videos: videoCount)) {
                media.batchHidden = false
                if studio.applyToPhotos(Set(targets.map(\.id)), mode: mode,
                                        strength: chosenStrength,
                                        style: mode == .useStyle ? style.map { BatchStyle(style: $0, adapts: adapts) } : nil) != nil {
                    media.sheet = nil
                }
            }
            .buttonStyle(DeskButton(primary: true)).keyboardShortcut(.defaultAction)
            .disabled(blocker != nil)
        }
        .onAppear {
            strength = studio.strength
            styleID = media.batchStyle ?? studio.styles.first?.id
            if media.batchStyle != nil { mode = .useStyle; adapts = media.batchStyleAdapts }
            media.batchStyle = nil
            media.batchStyleAdapts = true
        }
    }

    private var chosenStrength: Double? {
        switch mode {
        case .sameGrade: nil
        case .matchReference: strength
        case .copyMood: moodStrength
        case .useStyle: styleStrength
        }
    }

    private func amount(_ label: String, _ value: Binding<Double>) -> some View {
        let percent = value.wrappedValue.formatted(.percent.precision(.fractionLength(0)))
        return HStack {
            Text("Strength").font(.system(size: 12, weight: .medium))
            Slider(value: value, in: 0...1).accessibilityLabel(label).accessibilityValue(percent)
            Text(percent).font(Desk.mono).foregroundStyle(Desk.accent).frame(width: 44, alignment: .trailing)
        }
    }

    private func reason(targets: [ClipRecord], source: ClipRecord?) -> String? {
        if let blocker = studio.photoBatchBlocker { return blocker }
        switch mode {
        case .sameGrade where source == nil: return "Open the photo whose grade you want to copy."
        case .matchReference where studio.reference == nil, .copyMood where studio.reference == nil: return "Choose a reference in Match first."
        case .useStyle where style == nil: return studio.styles.isEmpty ? "Make a style first." : "Choose a style."
        default: break
        }
        if targets.isEmpty {
            if mode == .sameGrade { return "Select at least one other photo or video." }
            return mode.takesVideos ? "Select at least one photo or video." : "Select at least one photo."
        }
        return nil
    }
}

struct PhotoBatchExportSheet: View {
    let studio: Studio
    let video: VideoStudio
    let media: MediaSelection
    let capabilities: CapabilityManifest?
    @AppStorage("photoBatchExportFolder") private var folderPath = ""
    @AppStorage("photoBatchExportFormat") private var format = PhotoBatchFormat.png
    @AppStorage("photoBatchExportVideoPreset") private var videoPreset = VideoEncodePreset.reviewH264
    @AppStorage("photoBatchExportNaming") private var naming = PhotoBatchNaming.defaultPattern

    private var folder: URL? {
        var directory: ObjCBool = false
        guard !folderPath.isEmpty, FileManager.default.fileExists(atPath: folderPath, isDirectory: &directory),
              directory.boolValue else { return nil }
        return URL(fileURLWithPath: folderPath, isDirectory: true)
    }

    var body: some View {
        let photos = media.photos(in: studio)
        let videos = media.videos(in: studio)
        let supported = (photos.isEmpty || capabilities?.supports(preset: format.preset.rawValue) == true)
            && (videos.isEmpty || capabilities?.supports(preset: videoPreset.rawValue) == true)
        let blocker = studio.photoBatchBlocker ?? (photos.isEmpty && videos.isEmpty ? "Select at least one photo or video." : nil)
            ?? (folder == nil ? "Choose a folder for the files." : nil)
            ?? (supported ? nil : "This format isn't available on this Mac.")
            ?? (naming.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter a name pattern." : nil)
        BatchSheetFrame(title: "Export Selected", symbol: "square.and.arrow.up.on.square") {
            DeskHint("Each file uses the current version. Videos follow the photos, each opening while it is written, with its chosen range. Exporting doesn’t approve a grade or teach the theme.")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    DeskCaption("Folder")
                    HStack {
                        Text(folder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "No folder chosen")
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(folder == nil ? Desk.muted : .primary)
                            .help(folder?.path ?? "")
                        Spacer(minLength: 6)
                        Button("Choose…") { chooseFolder() }.buttonStyle(DeskButton())
                    }
                }
                if !photos.isEmpty {
                    GridRow {
                        DeskCaption("Photos")
                        Picker("Photo format", selection: $format) {
                            ForEach(PhotoBatchFormat.allCases) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                }
                if !videos.isEmpty {
                    GridRow {
                        DeskCaption("Videos")
                        Picker("Video format", selection: $videoPreset) {
                            Text("H.264 (MP4), to share").tag(VideoEncodePreset.reviewH264)
                            Text("HEVC (MP4), smaller").tag(VideoEncodePreset.reviewHEVC)
                            Text("ProRes 422 HQ (MOV), to edit").tag(VideoEncodePreset.masterProRes422HQ)
                        }.labelsHidden().fixedSize()
                    }
                }
                GridRow {
                    DeskCaption("Name")
                    VStack(alignment: .leading, spacing: 5) {
                        TextField(PhotoBatchNaming.defaultPattern, text: $naming)
                            .textFieldStyle(.roundedBorder).accessibilityLabel("Name pattern")
                        DeskHint("{name} is the photo’s name and {number} its place in the list.")
                        if let first = (photos + videos).first.flatMap({ studio.mediaLibrary[$0.sourceAssetID] }) {
                            Text("Example: " + PhotoBatchNaming.stem(pattern: naming, photoName: first.name, number: 1,
                                                                    count: photos.count + videos.count) + "."
                                 + (photos.isEmpty ? videoPreset.fileExtension : format.preset.fileExtension))
                                .font(Desk.mono).foregroundStyle(Desk.accent).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }
            BatchNote(text: "Existing files are never replaced. If a name is taken, a number is added.")
            if let blocker { BatchNote(text: blocker, symbol: "exclamationmark.circle") }
        } buttons: {
            Spacer()
            Button("Cancel") { media.sheet = nil }
                .buttonStyle(DeskButton()).keyboardShortcut(.cancelAction)
            Button("Export " + itemCount(photos: photos.count, videos: videos.count)) {
                guard let folder else { return }
                media.batchHidden = false
                if studio.exportPhotos(Set((photos + videos).map(\.id)), to: folder, format: format, naming: naming,
                                       video: video, videoPreset: videoPreset) != nil {
                    media.sheet = nil
                }
            }
            .buttonStyle(DeskButton(primary: true)).keyboardShortcut(.defaultAction)
            .disabled(blocker != nil)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose a folder for the exported photos."
        if let folder { panel.directoryURL = folder }
        panel.chooseWorkspaceURL { url in folderPath = url.path }
    }
}

struct PhotoBatchProgressSheet: View {
    let batch: PhotoBatch
    let close: () -> Void
    var keepWorking: () -> Void = {}

    var body: some View {
        BatchSheetFrame(title: batch.title, symbol: symbol) {
            ProgressView(value: Double(batch.photoCount - batch.remainingCount), total: Double(max(batch.photoCount, 1)))
                .tint(Desk.accent)
                .accessibilityLabel("Progress")
                .accessibilityValue("\(batch.photoCount - batch.remainingCount) of \(batch.photoCount) photos")
            HStack(spacing: 18) {
                count("Done", batch.doneCount)
                count("Failed", batch.failedCount)
                count("Remaining", batch.remainingCount)
                if batch.cancelledCount > 0 { count("Not started", batch.cancelledCount) }
                if batch.skippedCount > 0 { count("Skipped", batch.skippedCount) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(batch.items) { row($0) }
                }
            }
            // Show up to six photos before scrolling; a sheet otherwise squeezes the list to two rows.
            .frame(minHeight: CGFloat(min(batch.items.count, 6)) * 44, maxHeight: 300)
            if batch.isRunning && batch.stopping {
                DeskHint("Stopping after the current photo. Finished photos keep their results.")
            } else if batch.paused {
                DeskHint("Paused. The one in progress finishes; the rest wait until you resume.")
            } else if batch.isRunning {
                DeskHint("Keep Working puts this away. You can open and grade other photos while it runs; its progress stays in the status bar.")
            }
        } buttons: {
            if case .export(let folder) = batch.kind, !batch.isRunning {
                Button("Show in Finder") {
                    let files = batch.items.compactMap(\.output)
                    if files.isEmpty { _ = NSWorkspace.shared.open(folder) }
                    else { NSWorkspace.shared.activateFileViewerSelecting(files) }
                }.buttonStyle(DeskButton())
            }
            Spacer()
            if batch.isRunning {
                Button(batch.stopping ? "Stopping…" : "Cancel") { batch.cancel() }
                    .buttonStyle(DeskButton()).disabled(batch.stopping)
                    .help("Stop after the photo in progress")
                Button(batch.paused ? "Resume" : "Pause") { batch.paused ? batch.resume() : batch.pause() }
                    .buttonStyle(DeskButton()).disabled(batch.stopping)
                    .help(batch.paused ? "Go on with the rest" : "Wait after the one in progress")
                Button("Keep Working", action: keepWorking)
                    .buttonStyle(DeskButton(primary: true)).keyboardShortcut(.defaultAction)
                    .help("Put this away and go on working; progress stays in the status bar")
            } else {
                Button("Done", action: close)
                    .buttonStyle(DeskButton(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
    }

    private var symbol: String {
        if case .export = batch.kind { return "square.and.arrow.up.on.square" }
        return "square.stack.3d.down.right"
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            DeskCaption(title)
            Text("\(value)").font(.system(size: 17, weight: .semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }

    private func row(_ item: PhotoBatch.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            icon(item.status).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if let detail = detail(item.status) {
                    Text(detail).font(.caption).foregroundStyle(Desk.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
        .background(item.status == .working ? Desk.raised : .clear, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func icon(_ status: PhotoBatch.Status) -> some View {
        switch status {
        case .waiting: Image(systemName: "circle").foregroundStyle(Desk.muted).accessibilityLabel("Waiting")
        case .working: WorkspaceActivityIndicator().accessibilityLabel("In progress")
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Desk.accent).accessibilityLabel("Done")
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Desk.spectrum[3])
            .accessibilityLabel("Failed")
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(Desk.muted).accessibilityLabel("Skipped")
        case .cancelled: Image(systemName: "circle.slash").foregroundStyle(Desk.muted).accessibilityLabel("Not started")
        }
    }

    private func detail(_ status: PhotoBatch.Status) -> String? {
        switch status {
        case .waiting: nil
        case .working: "In progress…"
        case .done(let detail), .failed(let detail), .skipped(let detail): detail
        case .cancelled: "Not started"
        }
    }
}

/// The selection count and batch actions above the media list.
struct MediaSelectionBar: View {
    let studio: Studio
    @Environment(WorkspaceUI.self) private var ui

    var body: some View {
        let count = ui.media.selected(in: studio).count
        let photos = studio.clips.filter { studio.mediaLibrary[$0.sourceAssetID]?.mediaKind == .still }.count
        // The bar keeps one height whether or not anything is selected, so the list below never moves
        // under the pointer between one ⌘-click and the next.
        if count > 1 || photos > 1 {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    if count > 1 {
                        Text("\(count) selected").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button("Clear") { ui.media.clear() }.buttonStyle(.plain).font(.caption).foregroundStyle(Desk.muted)
                            .accessibilityLabel("Clear selection")
                    } else {
                        Text("⌘-click or ⇧-click to select several").font(.system(size: 11)).foregroundStyle(Desk.muted)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                }.frame(height: 16)
                HStack(spacing: 6) {
                    Button("Apply…") { ui.media.sheet = .apply }
                        .help("Apply to Selected…").accessibilityLabel("Apply to Selected")
                    Button("Export…") { ui.media.sheet = .export }
                        .help("Export Selected…").accessibilityLabel("Export Selected")
                }
                .buttonStyle(DeskButton()).disabled(!ui.media.allowsBatch(in: studio))
            }
            .padding(9).background(Desk.raised, in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Grade → Apply to Selected…
struct ApplyToSelectedPhotosItem: View {
    let studio: Studio
    let ui: WorkspaceUI

    var body: some View {
        Button("Apply to Selected…") { ui.media.sheet = .apply }
            .disabled(!ui.media.allowsBatch(in: studio))
    }
}

/// File → Export Selected…
struct ExportSelectedPhotosItem: View {
    let studio: Studio
    let ui: WorkspaceUI

    var body: some View {
        Button("Export Selected…") { ui.media.sheet = .export }
            .disabled(!ui.media.allowsBatch(in: studio))
    }
}
