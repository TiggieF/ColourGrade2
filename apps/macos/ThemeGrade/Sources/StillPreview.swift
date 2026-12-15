import SwiftUI

struct StillPreview: View {
    struct Comparison {
        let original: CGImage
        let fraction: Double
    }

    @Environment(\.displayScale) private var displayScale
    let image: CGImage
    let sourcePixels: Bool
    let comparison: Comparison?
    /// With source pixels, the zoom where 1 is one photo pixel per screen pixel (N12).
    var zoom: Double = 1

    var body: some View {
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
        Image(decorative: image, scale: sourcePixels ? displayScale : 1)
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
