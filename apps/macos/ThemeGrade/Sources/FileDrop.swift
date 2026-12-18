import AppKit
import SwiftUI
import ThemeGradeMedia
import UniformTypeIdentifiers

/// Files dropped on the window or opened from Finder, sorted by what ThemeGrade can import (N12).
struct DroppedMedia: Equatable {
    var photos: [URL] = []
    var videos: [URL] = []
    var unsupported: [URL] = []

    init(_ urls: [URL]) {
        for url in urls {
            let type = url.hasDirectoryPath ? nil : UTType(filenameExtension: url.pathExtension.lowercased())
            if let type, StillMedia.importTypes.contains(where: { type.conforms(to: $0) }) {
                photos.append(url)
            } else if let type, type.conforms(to: .movie) {
                videos.append(url)
            } else {
                unsupported.append(url)
            }
        }
    }

    static func names(_ urls: [URL]) -> String {
        let names = urls.map(\.lastPathComponent)
        return names.count <= 3 ? names.formatted(.list(type: .and))
            : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more"
    }
}

/// Files opened from Finder or the Dock wait here until the window can import them (N12).
@MainActor
final class OpenedFiles {
    private var pending: [URL] = []
    private var handler: (([URL]) -> Void)?

    func receive(_ urls: [URL]) {
        if let handler { handler(urls) } else { pending += urls }
    }

    func attach(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        guard !pending.isEmpty else { return }
        let urls = pending
        pending = []
        handler(urls)
    }
}

/// Receives Finder's Open With and files dropped on the Dock icon. The app declares photos and movies as
/// types it can open with rank Alternate, so it never becomes the default app for them.
@MainActor
final class ThemeGradeAppDelegate: NSObject, NSApplicationDelegate {
    let opened = OpenedFiles()
    let quitting = QuitGuard()

    func application(_ application: NSApplication, open urls: [URL]) {
        opened.receive(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        quitting.allowsQuitting() ? .terminateNow : .terminateCancel
    }
}

/// Asks before quitting, or closing the window, stops work that would have to be started again (N22).
@MainActor
final class QuitGuard: NSObject, NSWindowDelegate {
    /// Says what is still running, such as “a video is being exported”.
    var unfinishedWork: @MainActor () -> String? = { nil }
    var ask: @MainActor (String) -> Bool = QuitGuard.askInAlert
    /// Closing the window also quits the app, so one question covers both.
    private var confirmed = false
    private weak var windowDelegate: (any NSWindowDelegate)?

    func allowsQuitting() -> Bool {
        defer { confirmed = false }
        guard !confirmed, let work = unfinishedWork() else { return true }
        return ask(work)
    }

    private static func askInAlert(_ work: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Quit ThemeGrade now?"
        alert.informativeText = "Right now, \(work). Quitting stops it, and you would have to start it again. Everything already saved is safe."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Watches the main window's close button. SwiftUI's own window delegate keeps getting everything else.
    func watch(_ window: NSWindow) {
        confirmed = false
        guard window.delegate !== self else { return }
        windowDelegate = window.delegate
        window.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard allowsQuitting() else { return false }
        guard windowDelegate?.windowShouldClose?(sender) ?? true else { return false }
        confirmed = true
        return true
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || MainActor.assumeIsolated { windowDelegate?.responds(to: selector) ?? false }
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        MainActor.assumeIsolated { ForwardedDelegate(value: windowDelegate) }.value
    }

    private struct ForwardedDelegate: @unchecked Sendable { let value: (any NSWindowDelegate)? }
}

/// Hands the window a view is in to its caller.
struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    final class Probe: NSView {
        var found: (@MainActor (NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let found else { return }
            // SwiftUI sets its own delegate around this time, so wait until it has.
            DispatchQueue.main.async { found(window) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.found = found
        return view
    }

    func updateNSView(_ view: Probe, context: Context) {}
}

extension Studio {
    /// What would be lost by quitting now. Opening a saved photo or clip doesn't count.
    func unfinishedWork(video: VideoStudio) -> String? {
        if video.operationJob?.method == "export" { return "a video is being exported" }
        if nativeExport != nil { return "a photo is being exported" }
        if let photoBatch, photoBatch.isRunning {
            if case .export = photoBatch.kind { return "several photos are being exported" }
            return "several photos are being graded"
        }
        if let importRun { return "photo \(importRun.current) of \(importRun.total) is being imported" }
        if importing != nil { return "a photo is being imported" }
        if video.operation != nil {
            switch video.operationStake {
            case .nothing: return nil
            case .importing: return "a video is being imported"
            case .work: return "a video task is running"
            }
        }
        return nil
    }

    /// Why dropped or opened files can't be imported right now.
    func fileDropBlocker(video: VideoStudio) -> String? {
        if coordinator == nil { return "The library isn't open, so nothing can be imported." }
        if isImporting || isBusy || nativeExport != nil || linkingExternalOriginal
            || video.operation != nil || video.drawingMask {
            return "Wait for the current task to finish, then drop the files again."
        }
        return nil
    }

    /// Imports dropped or opened files through the normal import paths: photos one after another, then each video
    /// (N26). Returns whether anything started importing.
    @discardableResult
    func openFiles(_ urls: [URL], video: VideoStudio) -> Bool {
        guard !urls.isEmpty else { return false }
        if let blocker = fileDropBlocker(video: video) {
            error = blocker
            return false
        }
        let media = DroppedMedia(urls)
        let note = media.unsupported.isEmpty ? nil
            : "ThemeGrade can't open \(DroppedMedia.names(media.unsupported)). "
              + "Drop photos, such as JPEG, PNG, TIFF or HEIC, or MOV or MP4 videos."
        if !media.videos.isEmpty, !media.photos.isEmpty || media.videos.count > 1 {
            importMixed(photos: media.photos, videos: media.videos, note: note, video: video)
            return true
        }
        if media.photos.count == 1, note == nil {
            startStillImport(media.photos[0])
        } else if !media.photos.isEmpty {
            importStills(media.photos, note: note)
        } else if media.videos.count == 1 {
            if let note { error = note }
            video.open(media.videos[0])
        } else {
            error = note
            return false
        }
        return true
    }

    /// Imports photos, then videos one at a time, into the open project, or a new one made by the first item (N26).
    /// Each file stands alone: one that can't be read is named at the end, and the rest still arrive.
    func importMixed(photos: [URL], videos: [URL], note: String?, video: VideoStudio) {
        mixedImport = Task { [weak self] in
            guard let self else { return }
            defer { self.mixedImport = nil }
            var problems: [String] = note.map { [$0] } ?? []
            var photosAdded = 0
            if !photos.isEmpty {
                let before = clips.count
                runImport(photos.map { ($0, nil) }, declareSRGB: false, note: nil)
                while importRun != nil || importing != nil {
                    try? await Task.sleep(for: .milliseconds(20))
                    if Task.isCancelled { return }
                }
                photosAdded = clips.count - before
                if let error { problems.append(error); self.error = nil }
            }
            var videosAdded = 0, failed: [(name: String, reason: String)] = []
            for url in videos {
                guard !Task.isCancelled, project != nil || photos.isEmpty else { break }
                video.issue = nil
                video.open(url)
                if let operation = video.operation { await operation.value }
                if let issue = video.issue { failed.append((url.lastPathComponent, issue)) } else { videosAdded += 1 }
            }
            if failed.count == 1 {
                problems.append("Couldn't import \(failed[0].name). \(failed[0].reason)")
            } else if !failed.isEmpty {
                problems.append("Couldn't import \(failed.count) videos.\n" + failed.map { "\($0.name): \($0.reason)" }.joined(separator: "\n"))
            }
            let photoCount = photos.isEmpty ? nil : "\(photosAdded) of \(photos.count) photos"
            let videoCount = "\(videosAdded) of \(videos.count) videos"
            status = "Imported " + [photoCount, videoCount].compactMap { $0 }.joined(separator: " and ")
            if !problems.isEmpty { error = problems.joined(separator: "\n\n") }
        }
    }

    /// A photo dropped on the reference area becomes the reference, as Choose Reference Photo does.
    @discardableResult
    func dropReference(_ urls: [URL], video: VideoStudio) -> Bool {
        let media = DroppedMedia(urls)
        guard project != nil else {
            error = "Open a photo or video first, then drop a reference photo here."
            return false
        }
        guard media.photos.count == 1, media.videos.isEmpty, media.unsupported.isEmpty else {
            error = "Drop one photo to use as the reference."
            return false
        }
        if let blocker = fileDropBlocker(video: video) {
            error = blocker
            return false
        }
        startStillImport(media.photos[0], asReference: true)
        return true
    }

    /// Shows the original that ThemeGrade reads for a photo or video in Finder. For a copy kept in the
    /// library, that is the library's copy. The file is checked first, so a moved original is reported.
    func revealOriginal(of clipID: UUID) {
        guard let coordinator, let clip = clips.first(where: { $0.id == clipID }) else { return }
        let library = SourceLibrary(coordinator)
        let assetID = clip.sourceAssetID
        Task { [weak self] in
            do {
                let url = try await Task.detached(priority: .userInitiated) { try library.sourceURL(assetID) }.value
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                self?.error = "The original can't be shown. \(error.localizedDescription)"
            }
        }
    }

    /// Opens a photo and runs `action` once its pixels are ready, so a right-click on another photo can export it.
    func whenPhotoReady(_ clipID: UUID, _ action: @escaping @MainActor () -> Void) {
        if clip?.id != clipID { selectClip(clipID) }
        guard clip?.id == clipID, asset?.mediaKind == .still else { return }
        if let preview, preview.sourceDigest == asset?.sha256 {
            action()
        } else {
            afterPhotoLoads = (clipID, action)
        }
    }
}

/// Outlines the area a drop will land in.
struct DropHighlight: ViewModifier {
    let active: Bool
    let label: String

    func body(content: Content) -> some View {
        content.overlay {
            if active {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Desk.accent, lineWidth: 2)
                    .overlay(alignment: .bottom) {
                        Text(label).font(.callout.weight(.medium))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Desk.raised, in: Capsule())
                            .padding(14)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
