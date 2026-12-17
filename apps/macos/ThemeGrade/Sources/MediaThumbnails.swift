import AVFoundation
import CoreGraphics
import Foundation
import Observation
import ThemeGradeMedia
import ThemeGradePersistence

/// Small pictures of the photos and videos in the media list, so they can be told apart when selecting several.
/// Each is read once from the library's checked source and kept by content, which never changes, and by a video's
/// colour format, which can.
/// A video's picture is its first frame (N13).
@MainActor @Observable
final class MediaThumbnails {
    /// Twice the 38-point row picture, for Retina screens.
    static let maxPixelSize = 96

    /// Pictures beyond this go, the ones not shown for longest first (N23).
    static let byteLimit = 48 * 1024 * 1024

    private(set) var images: [String: CGImage] = [:]
    private(set) var byteCount = 0
    /// Changes when every picture was cleared, so that the ones on screen are read again.
    private(set) var generation = 0
    @ObservationIgnored private var lastShown: [String: Int] = [:]
    @ObservationIgnored private var clock = 0
    @ObservationIgnored private var loading: Set<String> = []
    /// Sources that could not be read, such as an original that needs relinking. They keep the photo symbol.
    @ObservationIgnored private var unavailable: Set<String> = []
    /// Finding a video's original checks the whole file, so videos are read one at a time.
    @ObservationIgnored private var videoQueue: Task<Void, Never>?

    func image(for asset: AssetRecord) -> CGImage? {
        let key = Self.key(asset)
        clock += 1
        lastShown[key] = clock
        return images[key]
    }

    func clear() {
        images = [:]
        lastShown = [:]
        unavailable = []
        byteCount = 0
        generation += 1
    }

    private func keep(_ image: CGImage, as key: String) {
        images[key] = image
        byteCount += image.bytesPerRow * image.height
        clock += 1
        lastShown[key] = clock
        for old in images.keys.sorted(by: { lastShown[$0, default: 0] < lastShown[$1, default: 0] }) {
            guard byteCount > Self.byteLimit, old != key, let gone = images.removeValue(forKey: old) else { return }
            byteCount -= gone.bytesPerRow * gone.height
            lastShown[old] = nil
        }
    }

    private static func key(_ asset: AssetRecord) -> String { "\(asset.sha256) \(asset.colorFormat)" }

    /// Reads the picture for a photo or video if it is not already known. One that can't be read keeps its symbol.
    func load(_ asset: AssetRecord, from library: Studio.SourceLibrary?) async {
        let key = Self.key(asset)
        guard let library, images[key] == nil, !loading.contains(key), !unavailable.contains(key) else { return }
        loading.insert(key)
        defer { loading.remove(key) }
        let size = Self.maxPixelSize
        let image: CGImage?
        switch asset.mediaKind {
        case .still:
            image = await Task.detached(priority: .utility) { try? library.thumbnail(asset, maxPixelSize: size) }.value
        case .video:
            let previous = videoQueue
            let read = Task.detached(priority: .utility) { () -> CGImage? in
                await previous?.value
                return try? await library.videoThumbnail(asset, maxPixelSize: size)
            }
            videoQueue = Task { _ = await read.value }
            image = await read.value
        }
        if let image { keep(image, as: key) } else { unavailable.insert(key) }
    }
}

extension Studio.SourceLibrary {
    /// The first frame of a video, upright and no larger than `maxPixelSize`, from the library's checked source.
    func videoThumbnail(_ asset: AssetRecord, maxPixelSize: Int) async throws -> CGImage? {
        guard asset.mediaKind == .video else { return nil }
        if asset.colorFormat != AssetRecord.ordinaryColorFormat {
            // The system's picture of this clip would show other colours than the viewer does.
            let source = try await inspectVideo(assetID: asset.id, expectedDigest: asset.sha256)
            let accessing = source.url.startAccessingSecurityScopedResource()
            defer { if accessing { source.url.stopAccessingSecurityScopedResource() } }
            guard let frame = try await VideoMedia.openFrameSource(source).frame() else { return nil }
            let small = VideoMedia.preview(frame.rgba, source: source, maxEdge: maxPixelSize, profile: .rec709)
            return try VideoMedia.picture(small.rgba, width: small.width, height: small.height)
        }
        let url = try sourceURL(asset.id)
        try Task.checkCancellation()
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        return try await generator.image(at: .zero).image
    }
}
