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

    func application(_ application: NSApplication, open urls: [URL]) {
        opened.receive(urls)
    }
}

extension Studio {
    /// Why dropped or opened files can't be imported right now.
    func fileDropBlocker(video: VideoStudio) -> String? {
        if coordinator == nil { return "The library isn't open, so nothing can be imported." }
        if importing != nil || isBusy || nativeExport != nil || linkingExternalOriginal
            || video.operation != nil || video.drawingMask {
            return "Wait for the current task to finish, then drop the files again."
        }
        return nil
    }

    /// Imports dropped or opened files through the normal import paths: photos one after another,
    /// or one video on its own. Returns whether anything started importing.
    @discardableResult
    func openFiles(_ urls: [URL], video: VideoStudio) -> Bool {
        guard !urls.isEmpty else { return false }
        if let blocker = fileDropBlocker(video: video) {
            error = blocker
            return false
        }
        let media = DroppedMedia(urls)
        var notes: [String] = []
        if !media.unsupported.isEmpty {
            notes.append("ThemeGrade can't open \(DroppedMedia.names(media.unsupported)). "
                         + "Drop photos, such as JPEG, PNG, TIFF or HEIC, or a MOV or MP4 video.")
        }
        if !media.photos.isEmpty, !media.videos.isEmpty {
            notes.append("Videos import one at a time, so \(DroppedMedia.names(media.videos)) wasn't imported. Drop it on its own.")
        } else if media.videos.count > 1 {
            notes.append("Videos import one at a time. Drop one video.")
        }
        let note = notes.isEmpty ? nil : notes.joined(separator: " ")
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
        if let photo, photo.sourceDigest == asset?.sha256 {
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
