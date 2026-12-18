import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ThemeGradeMedia

/// N22: a photo opens at screen size straight from its file, in the colours that opening it whole would give.
final class ScreenSizePhotoTests: XCTestCase {
    func testTheFileGivesTheSameColoursAsTheWholePhotoForEveryKindOfFile() throws {
        let width = 317, height = 190
        for (type, depth) in [(UTType.jpeg, 8), (.png, 8), (.png, 16), (.tiff, 16)] {
            for orientation in 1...8 {
                let bytes = try file(width: width, height: height, type: type, depth: depth, orientation: orientation)
                XCTAssertTrue(try StillMedia.open(bytes).rgba.enumerated().allSatisfy { $0.offset % 4 != 3 || $0.element == 1 })
                for edge in [100, 61, 2000] {
                    let fast = try StillMedia.openPreview(bytes, maxEdge: edge), whole = try StillMedia.open(bytes)
                    let slow = whole.preview(maxEdge: edge), name = "\(type.identifier) \(depth) \(orientation) \(edge)"
                    XCTAssertEqual([fast.width, fast.height, fast.orientation], [slow.width, slow.height, slow.orientation], name)
                    XCTAssertEqual(fast.sourceDigest, slow.sourceDigest)
                    XCTAssertLessThan(zip(fast.rgba, slow.rgba).map { abs($0 - $1) }.max() ?? 1, 3e-7, name)
                }
            }
        }
    }

    func testTransparencyBehavesAsBefore() throws {
        let pixels = (0..<1200).flatMap { (i: Int) -> [Float] in [Float(i % 40) / 39, 0.4, 0.8, Float(i / 40) / 29] }
        let clear = try StillMedia.encode(pixels, width: 40, height: 30, preset: .png)
        XCTAssertEqual(try StillMedia.openPreview(clear, maxEdge: 16).rgba, try StillMedia.open(clear).preview(maxEdge: 16).rgba)
        let read = try StillMedia.readPreview(clear, maxEdge: 16)
        XCTAssertEqual([read.preview.width, read.width, read.height], [16, 40, 30])
    }

    /// The averaging itself, against the plain sum over every old pixel.
    func testShrinkingAveragesLightByCoveredArea() throws {
        let width = 23, height = 17, pixels = (0..<(width * height * 4)).map { (i: Int) -> Float in Float(i * 7919 % 1000) / 999 }
        let image = StillImage(width: width, height: height, orientation: 1, sourceDigest: "", profileWasDeclared: false, rgba: pixels)
        for (outWidth, outHeight) in [(7, 5), (23, 4), (1, 1), (22, 16)] {
            let small = image.resizedPreview(width: outWidth, height: outHeight, profile: .sRGB, checkCancellation: {})
            let stepX = Double(width) / Double(outWidth), stepY = Double(height) / Double(outHeight)
            for y in 0..<outHeight {
                for x in 0..<outWidth {
                    var sum = [0.0, 0, 0, 0]
                    for sy in 0..<height {
                        for sx in 0..<width {
                            let across = max(0, min(Double(x + 1) * stepX, Double(sx + 1)) - max(Double(x) * stepX, Double(sx)))
                            let down = max(0, min(Double(y + 1) * stepY, Double(sy + 1)) - max(Double(y) * stepY, Double(sy)))
                            let i = 4 * (sy * width + sx), alpha = Double(pixels[i + 3]) * across * down
                            for c in 0..<3 { sum[c] += alpha * StillMedia.linear(Double(pixels[i + c])) }
                            sum[3] += alpha
                        }
                    }
                    let i = 4 * (y * outWidth + x)
                    for c in 0..<3 { XCTAssertEqual(Double(small.rgba[i + c]), StillMedia.sRGB(sum[c] / sum[3]), accuracy: 1e-6) }
                    XCTAssertEqual(Double(small.rgba[i + 3]), sum[3] / (stepX * stepY), accuracy: 1e-6)
                }
            }
        }
    }

    private func file(width: Int, height: Int, type: UTType, depth: Int, orientation: Int) throws -> Data {
        var bytes = Data(count: width * height * 3 * depth / 8)
        for i in 0..<(width * height * 3) {
            // Smooth shapes with some fine detail in them.
            let x = Double(i / 3 % width) / Double(width), y = Double(i / 3 / width) / Double(height)
            let shape = sin(9 * x + Double(i % 3)) * cos(7 * y), grain = Double(i * 7919 % 100) / 100
            let value = 0.5 + 0.4 * shape + 0.1 * grain
            if depth == 8 { bytes[i] = UInt8(min(255, value * 255)) } else {
                let code = UInt16(min(65535, value * 65535))
                (bytes[2 * i], bytes[2 * i + 1]) = (UInt8(code & 255), UInt8(code >> 8))
            }
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let order = depth == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: depth, bitsPerPixel: depth * 3,
            bytesPerRow: width * 3 * depth / 8, space: space, bitmapInfo: CGBitmapInfo(rawValue: order | CGImageAlphaInfo.none.rawValue),
            provider: try XCTUnwrap(CGDataProvider(data: bytes as CFData)), decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
