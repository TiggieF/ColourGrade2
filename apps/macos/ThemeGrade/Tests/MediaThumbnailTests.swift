import AppKit
import Foundation
import Testing
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// The media list shows a small picture of every photo, so photos can be told apart when selecting several.
@MainActor
struct MediaThumbnailTests {
    private func photo(_ name: String, width: Int, height: Int, in root: URL) throws -> URL {
        var pixels = [Float]()
        for y in 0..<height {
            for x in 0..<width { pixels += [Float(x) / Float(width), Float(y) / Float(height), 0.4, 1] }
        }
        let url = root.appending(path: name)
        try StillMedia.encode(pixels, width: width, height: height, preset: .png).write(to: url)
        return url
    }

    /// N13-T06: a video gets its first frame, upright; one whose original is missing keeps the film symbol.
    @Test func aVideoGetsItsFirstFrameAndAMissingOriginalKeepsTheSymbol() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                     subdirectory: "Fixtures"))
        let copy = root.appending(path: "Clip.mov")
        try FileManager.default.copyItem(at: fixture, to: copy)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(copy)
        await video.operation?.value
        video.close()
        let clip = try #require(studio.clips.first, Comment(rawValue: video.issue ?? studio.error ?? "Import failed"))
        let asset = try #require(studio.mediaLibrary[clip.sourceAssetID])
        #expect(asset.mediaKind == .video)
        let library = try #require(studio.coordinator.map(Studio.SourceLibrary.init))

        let thumbnails = MediaThumbnails()
        await thumbnails.load(asset, from: library)
        let picture = try #require(thumbnails.image(for: asset))
        #expect(max(picture.width, picture.height) <= MediaThumbnails.maxPixelSize)
        // The fixture is a portrait clip: its picture is upright, so taller than wide.
        #expect(picture.height > picture.width && asset.height > asset.width)

        // With the original gone there is nothing to read, and the row keeps its symbol.
        try FileManager.default.removeItem(at: copy)
        #expect((try? library.sourceURL(asset.id)) == nil)
        let fresh = MediaThumbnails()
        await fresh.load(asset, from: library)
        #expect(fresh.image(for: asset) == nil)
    }

    @Test func everyPhotoGetsASmallUprightPictureOnceAndTheSourceIsUntouched() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let wide = try photo("Wide.png", width: 400, height: 100, in: root)
        let tall = try photo("Tall.png", width: 60, height: 240, in: root)
        let originalBytes = try Data(contentsOf: tall)
        studio.importStill(wide)
        studio.importStill(tall)
        try #require(studio.clips.count == 2, Comment(rawValue: studio.error ?? "Import failed"))
        let library = try #require(studio.coordinator.map(Studio.SourceLibrary.init))
        let thumbnails = MediaThumbnails()
        let assets = try studio.clips.map { try #require(studio.mediaLibrary[$0.sourceAssetID]) }

        for asset in assets { await thumbnails.load(asset, from: library) }

        let pictures = try assets.map { try #require(thumbnails.image(for: $0)) }
        #expect(pictures.allSatisfy { max($0.width, $0.height) <= MediaThumbnails.maxPixelSize })
        #expect(pictures[0].width > pictures[0].height && pictures[1].height > pictures[1].width)
        // Loading again reuses the picture.
        await thumbnails.load(assets[0], from: library)
        #expect(thumbnails.image(for: assets[0]) === pictures[0])
        // Reading a picture never changes the source.
        #expect(try Data(contentsOf: tall) == originalBytes)
        // Without a library there is nothing to read, and the photo keeps its symbol.
        let empty = MediaThumbnails()
        await empty.load(assets[0], from: nil)
        #expect(empty.image(for: assets[0]) == nil)
    }

    @Test func clickModifiersFallBackToTheKeyboardWhenNoClickIsBeingHandled() {
        // Outside a click there is no current mouse event, so the keyboard's state is used.
        #expect(MediaSelection.clickModifiers == NSEvent.modifierFlags)
    }
}
