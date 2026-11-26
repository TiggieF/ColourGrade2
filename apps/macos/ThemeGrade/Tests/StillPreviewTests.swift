import AppKit
import SwiftUI
import Testing
@testable import ThemeGrade

@MainActor
struct StillPreviewTests {
    @Test func portraitSplitQuarterUsesImageWidthInsideLetterboxes() throws {
        let bitmap = try renderPreview(source: CGSize(width: 40, height: 80),
                                       viewport: CGSize(width: 160, height: 80),
                                       fraction: 0.25)

        // The fitted image spans x = 60..<100 and the divider is at x = 70.
        let letterbox = try pixel(bitmap, x: 50, y: 40)
        let before = try pixel(bitmap, x: 65, y: 40)
        let after = try pixel(bitmap, x: 75, y: 40)
        #expect(letterbox.redComponent < 0.1 && letterbox.blueComponent < 0.1)
        #expect(before.redComponent > 0.9 && before.blueComponent < 0.1)
        #expect(after.redComponent < 0.1 && after.blueComponent > 0.9)
    }

    @Test func landscapeSplitStopsAtTheImageBounds() throws {
        let bitmap = try renderPreview(source: CGSize(width: 80, height: 40),
                                       viewport: CGSize(width: 160, height: 120),
                                       fraction: 0.75)

        // The fitted image spans y = 20..<100 and the divider is at x = 120.
        let letterbox = try pixel(bitmap, x: 120, y: 10)
        let before = try pixel(bitmap, x: 115, y: 60)
        let divider = try pixel(bitmap, x: 120, y: 60)
        let after = try pixel(bitmap, x: 125, y: 60)
        #expect(letterbox.redComponent < 0.1 && letterbox.greenComponent < 0.1 && letterbox.blueComponent < 0.1)
        #expect(before.redComponent > 0.9 && before.blueComponent < 0.1)
        #expect(divider.greenComponent > 0.3)
        #expect(after.redComponent < 0.1 && after.blueComponent > 0.9)
    }

    @Test(arguments: [0.0, 1.0])
    func splitEndpointsShowOnlyTheirSelectedImage(fraction: Double) throws {
        let bitmap = try renderPreview(source: CGSize(width: 40, height: 40),
                                       viewport: CGSize(width: 40, height: 40),
                                       fraction: fraction)

        for x in [0, 20, 39] {
            let sample = try pixel(bitmap, x: x, y: 20)
            #expect(sample.greenComponent < 0.3)
            if fraction == 0 {
                #expect(sample.redComponent < 0.1 && sample.blueComponent > 0.9)
            } else {
                #expect(sample.redComponent > 0.9 && sample.blueComponent < 0.1)
            }
        }
    }

    @Test(arguments: [0.5, 1.0])
    func transparentOriginalShowsTheCanvasThroughItsHalf(fraction: Double) throws {
        let bitmap = try renderPreview(source: CGSize(width: 40, height: 40),
                                       viewport: CGSize(width: 40, height: 40),
                                       fraction: fraction, originalAlpha: 0.5)

        let sample = try pixel(bitmap, x: 10, y: 20)
        #expect(sample.redComponent > 0.3 && sample.blueComponent < 0.1)
    }

    @Test func sourcePixelsUseTheSameImageBoundsAtRetinaScale() throws {
        let bitmap = try renderPreview(source: CGSize(width: 80, height: 40),
                                       viewport: CGSize(width: 44, height: 24),
                                       fraction: 0.25, sourcePixels: true, displayScale: 2)

        // At 2× the image still occupies 80 device pixels, and the divider sits 20 pixels inside it.
        let row = try (0..<bitmap.pixelsWide).map { try pixel(bitmap, x: $0, y: 24) }
        let imageColumns = row.indices.filter { row[$0].redComponent > 0.8 || row[$0].blueComponent > 0.8 }
        #expect(imageColumns.count == 80)
        let left = try #require(imageColumns.first)
        let before = row[left + 10]
        let divider = row[left + 20]
        let after = row[left + 30]
        #expect(before.redComponent > 0.9 && before.blueComponent < 0.1)
        #expect(divider.greenComponent > 0.3)
        #expect(after.redComponent < 0.1 && after.blueComponent > 0.9)
    }

    private func renderPreview(source: CGSize, viewport: CGSize, fraction: Double,
                               sourcePixels: Bool = false, displayScale: CGFloat = 1,
                               originalAlpha: CGFloat = 1) throws -> NSBitmapImageRep {
        let original = try fixture(size: source, red: 1, blue: 0, alpha: originalAlpha)
        let result = try fixture(size: source, red: 0, blue: 1)
        let preview = StillPreview(image: result, sourcePixels: sourcePixels,
                                   comparison: .init(original: original, fraction: fraction))
            .frame(width: viewport.width, height: viewport.height)
            .background(.black)
            .environment(\.displayScale, displayScale)
        let renderer = ImageRenderer(content: preview)
        renderer.scale = displayScale
        let rendered = try #require(renderer.cgImage)
        return NSBitmapImageRep(cgImage: rendered)
    }

    private func fixture(size: CGSize, red: CGFloat, blue: CGFloat, alpha: CGFloat = 1) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                             bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: red, green: 0, blue: blue, alpha: alpha)
        context.fill(CGRect(origin: .zero, size: size))
        return try #require(context.makeImage())
    }

    private func pixel(_ bitmap: NSBitmapImageRep, x: Int, y: Int) throws -> NSColor {
        try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
    }
}
