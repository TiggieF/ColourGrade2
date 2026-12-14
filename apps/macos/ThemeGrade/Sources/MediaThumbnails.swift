import CoreGraphics
import Foundation
import Observation
import ThemeGradePersistence

/// Small pictures of the photos in the media list, so photos can be told apart when selecting several.
/// Each is read once from the library's checked source and kept by content, which never changes.
@MainActor @Observable
final class MediaThumbnails {
    /// Twice the 38-point row picture, for Retina screens.
    static let maxPixelSize = 96

    private(set) var images: [String: CGImage] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    /// Sources that could not be read, such as an original that needs relinking. They keep the photo symbol.
    @ObservationIgnored private var unavailable: Set<String> = []

    func image(for asset: AssetRecord) -> CGImage? { images[asset.sha256] }

    /// Reads the picture for a photo if it is not already known. Videos keep their symbol.
    func load(_ asset: AssetRecord, from library: Studio.SourceLibrary?) async {
        let key = asset.sha256
        guard asset.mediaKind == .still, let library, images[key] == nil,
              !loading.contains(key), !unavailable.contains(key) else { return }
        loading.insert(key)
        defer { loading.remove(key) }
        let size = Self.maxPixelSize
        let image = await Task.detached(priority: .utility) { try? library.thumbnail(asset, maxPixelSize: size) }.value
        if let image { images[key] = image } else { unavailable.insert(key) }
    }
}
