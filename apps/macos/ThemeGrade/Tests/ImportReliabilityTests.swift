import AppKit
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
@testable import ThemeGrade

/// N22: photos are never lost without a word, and quitting asks before it stops work.
@MainActor
struct ImportReliabilityTests {
    private func studio(_ root: URL) -> Studio {
        Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func photo(_ title: String, red: Float, in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        let pixels: [Float] = (0..<(24 * 16)).flatMap { [red, Float($0 % 24) / 24, 0.4, 1] }
        try StillMedia.encode(pixels, width: 24, height: 16, preset: .png).write(to: url)
        return url
    }

    private func waitUntil(_ what: Comment, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(300)
        while !condition() {
            try #require(Date() < deadline, what)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func openingAnotherPhotoDuringAnImportLosesNothing() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let files = try (0..<8).map { try photo("Photo \($0)", red: 0.1 * Float($0 + 1), in: root) }
        studio.importStills(files)
        try await waitUntil("the first photos") { studio.clips.count >= 2 }
        // The first photo opens and the next ones don't take its place.
        #expect(studio.asset?.name == "Photo 0.png")
        let second = try #require(studio.clips.first { $0.id != studio.clip?.id })
        studio.selectClip(second.id)
        studio.error = nil
        try await waitUntil("the end of the import") { !studio.isImporting }
        #expect(studio.clips.count == 8 && studio.status == "Imported 8 of 8 photos")
        #expect(studio.error == nil && studio.clip?.id == second.id)

        // The same for one photo: the open photo may change while it is read.
        let late = studio.startStillImport(try photo("Late", red: 0.95, in: root))
        studio.selectClip(try #require(studio.clips.first { $0.id != second.id }).id)
        await late?.value
        #expect(studio.clips.count == 9 && studio.error == nil)
        #expect(studio.asset?.name != "Late.png" && studio.mediaLibrary.values.contains { $0.name == "Late.png" })
    }

    @Test func everyFileThatFailsIsNamedAndTheRestStillArrive() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let broken = root.appending(path: "Broken.png"), empty = root.appending(path: "Empty.jpg")
        try Data("not a picture".utf8).write(to: broken)
        try Data().write(to: empty)
        studio.importStills([try photo("One", red: 0.2, in: root), broken, empty, try photo("Two", red: 0.7, in: root)])
        try await waitUntil("the end of the import") { !studio.isImporting }
        #expect(studio.clips.count == 2 && studio.status == "Imported 2 of 4 photos")
        #expect(studio.error?.contains("Broken.png") == true && studio.error?.contains("Empty.jpg") == true)
    }

    @Test func cancellingStopsTheWholeRunAndSaysWhatArrived() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        studio.importStills(try (0..<12).map { try photo("Photo \($0)", red: 0.05 * Float($0 + 1), in: root) })
        try await waitUntil("the first photo") { studio.clips.count >= 1 }
        #expect(studio.unfinishedWork(video: VideoStudio(studio: studio))?.contains("of 12") == true)
        studio.cancelImport()
        try await waitUntil("the message") { studio.status.hasPrefix("Import stopped.") }
        let arrived = studio.clips.count
        #expect(arrived < 12 && studio.status == "Import stopped. Added \(arrived) of 12 photos.")
        try await Task.sleep(for: .milliseconds(200))
        #expect(studio.clips.count == arrived && !studio.isImporting)

        // Opening another project stops a run too, and the message names the project that has the photos.
        let home = try #require(studio.project?.name)
        studio.importStills(try (0..<12).map { try photo("More \($0)", red: 0.05 * Float($0 + 1), in: root) })
        try await waitUntil("more photos") { studio.clips.count > arrived }
        studio.createProject("Elsewhere")
        try await waitUntil("the message") { studio.status.hasPrefix("Import stopped.") }
        #expect(studio.status.hasSuffix("to “\(home)”.") && studio.clips.isEmpty && studio.project?.name == "Elsewhere",
                Comment(rawValue: "\(studio.status) · \(home) · \(studio.clips.count)"))
    }

    /// 50 photos arrive while someone opens others, undoes and redoes. Opening another project stops them, and the
    /// message names every photo that isn't there. `THEMEGRADE_TEST_IMPORT_ROUNDS` repeats it.
    @Test func fiftyPhotosArriveDuringOtherWorkOrAreNamed() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try (0..<50).map { try photo("Photo \($0)", red: 0.018 * Float($0 + 1), in: root) }
        for round in 0..<(Int(ProcessInfo.processInfo.environment["THEMEGRADE_TEST_IMPORT_ROUNDS"] ?? "") ?? 1) {
            for leaves in [false, true] {
                let studio = Studio(root: root.appending(path: "Library \(round) \(leaves)"),
                                    acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
                let stop = 5 + round * 2
                studio.importStills(files)
                var seen = 0
                while studio.isImporting {
                    try await Task.sleep(for: .milliseconds(2))
                    guard studio.clips.count > seen else { continue }
                    seen = studio.clips.count
                    if leaves, seen >= stop { break }
                    switch seen % 4 {
                    case 1:
                        studio.edit { $0.exposureEV = Double(seen) / 100 }
                        studio.commitDraft()
                    case 2: studio.selectClip(studio.clips[seen / 2].id)
                    case 3: studio.history(redo: false)
                    default: studio.history(redo: true)
                    }
                    // A photo may have nothing to undo, and says so.
                    studio.error = nil
                }
                guard leaves else {
                    #expect(studio.clips.count == 50 && studio.status == "Imported 50 of 50 photos" && studio.error == nil,
                            Comment(rawValue: "round \(round): \(studio.clips.count), \(studio.status), \(studio.error ?? "")"))
                    #expect(Set(studio.mediaLibrary.values.map(\.name)) == Set(files.map(\.lastPathComponent)))
                    continue
                }
                let home = try #require(studio.project)
                studio.createProject("Elsewhere")
                try await waitUntil("the message") { studio.status.hasPrefix("Import stopped.") }
                let said = try #require(studio.error)
                studio.selectProject(home.id)
                let arrived = Set(studio.mediaLibrary.values.map(\.name))
                for name in files.map(\.lastPathComponent) {
                    #expect(arrived.contains(name) != (said.contains(name + ",") || said.contains(name + ".")), Comment(rawValue: "\(name) · \(said)"))
                }
                #expect(arrived.count < 50 && studio.clips.count == arrived.count)
            }
        }
    }

    @Test func photosWithoutAProfileAreAskedAboutTogether() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        func untagged(_ title: String, _ red: Float) throws -> URL {
            let url = root.appending(path: title)
            var bytes = try StillMedia.encode([red, 0.4, 0.2, 1], width: 1, height: 1, preset: .jpeg)
            for key in ["ICC_PROFILE", "Exif"] {
                guard let marker = bytes.range(of: Data(key.utf8)) else { continue }
                let start = marker.lowerBound - 4
                bytes.removeSubrange(start..<(start + Int(bytes[start + 2]) * 256 + Int(bytes[start + 3]) + 2))
            }
            try bytes.write(to: url)
            return url
        }
        studio.importStills([try untagged("A.jpg", 0.2), try photo("Tagged", red: 0.5, in: root), try untagged("B.jpg", 0.8)])
        try await waitUntil("the question") { studio.profileRequest != nil }
        #expect(studio.clips.count == 1 && studio.profileRequest?.more.map(\.url.lastPathComponent) == ["B.jpg"])
        studio.confirmSRGB()
        try await waitUntil("the other photos") { !studio.isImporting }
        #expect(studio.clips.count == 3 && studio.error == nil, Comment(rawValue: studio.error ?? ""))
    }

    @Test func quittingAsksOnlyWhileWorkIsRunning() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let video = VideoStudio(studio: studio)
        let delegate = ThemeGradeAppDelegate()
        delegate.quitting.unfinishedWork = { studio.unfinishedWork(video: video) }
        var asked: [String] = []
        delegate.quitting.ask = { asked.append($0); return false }
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow && asked.isEmpty)

        let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov", subdirectory: "Fixtures"))
        video.open(movie)
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateCancel)
        #expect(asked == ["a video is being imported"])
        await video.settle()
        #expect(studio.clips.count == 1 && delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        // Opening a saved clip loses nothing, so it never asks.
        video.reopenSelected()
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        await video.settle()

        // Closing the window asks once, not again for the quit that follows. SwiftUI's own delegate still gets its calls.
        final class Inner: NSObject, NSWindowDelegate {
            var closed = 0
            func windowShouldClose(_ sender: NSWindow) -> Bool { closed += 1; return true }
            func windowDidResize(_ notification: Notification) {}
        }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let inner = Inner()
        window.delegate = inner
        delegate.quitting.watch(window)
        delegate.quitting.watch(window)
        let resized = #selector(NSWindowDelegate.windowDidResize(_:))
        #expect(delegate.quitting.responds(to: resized) && delegate.quitting.forwardingTarget(for: resized) as? Inner === inner)
        delegate.quitting.unfinishedWork = { "a video is being exported" }
        asked = []
        #expect(!delegate.quitting.windowShouldClose(window) && inner.closed == 0)
        delegate.quitting.ask = { asked.append($0); return true }
        #expect(delegate.quitting.windowShouldClose(window) && inner.closed == 1)
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow && asked.count == 2)
    }

    @Test func aVideoStillArrivesWhenAPhotoIsOpenedMeanwhile() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let video = VideoStudio(studio: studio)
        for name in ["One", "Two"] { await studio.startStillImport(try photo(name, red: 0.4, in: root))?.value }
        let other = try #require(studio.clips.first { $0.id != studio.clip?.id })
        let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov", subdirectory: "Fixtures"))
        video.open(movie)
        studio.selectClip(other.id)
        video.synchronizeSelection()
        await video.settle()
        #expect(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(studio.clips.count == 3 && studio.clip?.id == other.id && studio.status == "Imported portrait-reference-vfr.mov")
    }

    @Test func cameraRAWPhotosImportLikeAnyOther() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = studio(root)
        let raw = root.appending(path: "Camera.dng")
        try CameraTestFixtures.chart(index: 0).write(to: raw)
        #expect(DroppedMedia([raw, URL(fileURLWithPath: "/tmp/a.ARW"), URL(fileURLWithPath: "/tmp/b.cr3"),
                              URL(fileURLWithPath: "/tmp/c.NEF"), URL(fileURLWithPath: "/tmp/d.raf")]).photos.count == 5)
        await studio.startStillImport(raw)?.value
        #expect(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        await studio.previewTask?.value
        #expect(studio.photo?.width == 512 && studio.photo?.height == 384)
        let pixels = try #require(studio.photo?.rgba)
        #expect(pixels.max()! > 0.2 && Set(pixels.map { Int($0 * 255) }).count > 20, "The chart is developed, not blank")
    }
}
