import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum FixtureError: Error { case usage, encoding }

func writeStill(_ url: URL, type: UTType, width: Int, height: Int, orientation: Int,
                warmerReference: Bool) throws {
    var rgba: [UInt16] = []
    rgba.reserveCapacity(width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let patch = (x >= width / 2 ? 1 : 0) + (y >= height / 2 ? 2 : 0)
            let level = 12_000 + x * 230 + y * 120
            rgba.append(UInt16(warmerReference ? level + 20_000 : level))
            rgba.append(UInt16(warmerReference ? level + 7_000 : level + 4_000))
            rgba.append(UInt16(warmerReference ? level - 4_000 : level + 11_000))
            rgba.append(warmerReference ? 65_535 : [65_535, 32_768, 0, 49_152][patch])
        }
    }
    let bytes = rgba.withUnsafeBytes { Data($0) }
    let flags = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.last.rawValue
    guard let colourSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let provider = CGDataProvider(data: bytes as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64,
                              bytesPerRow: width * 8, space: colourSpace, bitmapInfo: CGBitmapInfo(rawValue: flags),
                              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        throw FixtureError.encoding
    }
    var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
    if type == .tiff {
        properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5,
                                                     kCGImagePropertyTIFFOrientation: orientation]
    }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw FixtureError.encoding }
}

guard CommandLine.arguments.count == 2 else { throw FixtureError.usage }
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try writeStill(root.appending(path: "Source.tiff"), type: .tiff, width: 72, height: 46, orientation: 6,
               warmerReference: false)
try writeStill(root.appending(path: "Reference.png"), type: .png, width: 92, height: 54, orientation: 1,
               warmerReference: true)
