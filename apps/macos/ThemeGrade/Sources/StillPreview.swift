import SwiftUI
import ThemeGradeCore

struct StillPreview: View {
    struct Comparison {
        let original: CGImage
        let fraction: Double
    }

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colourVision) private var vision
    let image: CGImage
    let sourcePixels: Bool
    let comparison: Comparison?
    /// With source pixels, the zoom where 1 is one photo pixel per screen pixel (N12).
    var zoom: Double = 1

    var body: some View {
        picture.overlay(alignment: .top) {
            if vision != .typical {
                Text("Seen with \(vision.title.lowercased())").font(.callout)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule()).padding(8)
                    .help("View → See as Colour-Blind. Only the picture on screen changes.")
            }
        }
    }

    @ViewBuilder private var picture: some View {
        let baseImage = comparison.flatMap { $0.fraction == 1 ? $0.original : nil } ?? image
        if sourcePixels && zoom != 1 {
            withComparison(photo(baseImage).resizable()
                .frame(width: CGFloat(baseImage.width) / displayScale * zoom,
                       height: CGFloat(baseImage.height) / displayScale * zoom))
        } else if sourcePixels {
            withComparison(photo(baseImage))
        } else {
            withComparison(photo(baseImage).resizable().scaledToFit())
        }
    }

    private func photo(_ image: CGImage) -> Image {
        Image(decorative: ColourVisionImages.shared.image(image, vision), scale: sourcePixels ? displayScale : 1)
            .interpolation(sourcePixels && zoom >= 1 ? .none : .medium)
    }

    @ViewBuilder
    private func withComparison(_ content: some View) -> some View {
        if let comparison, comparison.fraction > 0, comparison.fraction < 1 {
            // The base image sets the bounds in either zoom mode. Each image owns
            // its half so transparent source pixels still show the viewer background.
            content.hidden().overlay {
                GeometryReader { bounds in
                    let size = bounds.size
                    let split = size.width * comparison.fraction
                    visibleRegion(of: comparison.original, size: size, left: 0, width: split)
                    visibleRegion(of: image, size: size, left: split, width: size.width - split)
                    Rectangle().fill(.white.opacity(0.85))
                        .frame(width: 1, height: size.height)
                        .position(x: split, y: size.height / 2)
                }
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        } else {
            content
        }
    }

    private func visibleRegion(of image: CGImage, size: CGSize, left: CGFloat, width: CGFloat) -> some View {
        photo(image).resizable()
            .frame(width: size.width, height: size.height)
            .mask {
                Rectangle().frame(width: width, height: size.height)
                    .position(x: left + width / 2, y: size.height / 2)
            }
    }
}

extension EnvironmentValues {
    /// What the viewer simulates; only the picture on screen changes (N27).
    @Entry var colourVision: ColourVision = .typical
}

/// The viewer's pictures as a colour-blind person sees them, made once per picture.
@MainActor final class ColourVisionImages {
    static let shared = ColourVisionImages()
    private var made: [(source: CGImage, vision: ColourVision, image: CGImage)] = []

    func image(_ source: CGImage, _ vision: ColourVision) -> CGImage {
        guard vision != .typical else { return source }
        if let found = made.first(where: { $0.source === source && $0.vision == vision }) { return found.image }
        guard let image = Self.simulated(source, vision) else { return source }
        made.append((source, vision, image))
        if made.count > 6 { made.removeFirst() }
        return image
    }

    nonisolated static func simulated(_ source: CGImage, _ vision: ColourVision) -> CGImage? {
        let width = source.width, height = source.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space, bitmapInfo: info) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        vision.simulate(&pixels)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
