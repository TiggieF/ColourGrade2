import CoreGraphics
import Foundation
import ImageIO
import Testing
import ThemeGradeMedia
import UniformTypeIdentifiers
@testable import ThemeGrade

/// Photos in common colour profiles and containers are converted to the sRGB grading space.
struct ColourProfileImportTests {
    private func encode(_ image: CGImage, as type: UTType, frames: Int = 1) throws -> Data {
        let bytes = NSMutableData()
        let writer = try #require(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, frames, nil))
        for _ in 0..<frames { CGImageDestinationAddImage(writer, image, nil) }
        try #require(CGImageDestinationFinalize(writer))
        return bytes as Data
    }

    private func rgb(_ space: CFString?, _ type: UTType, components: [CGFloat] = [0.65, 0.3, 0.2]) throws -> Data {
        let colourSpace = try #require(space.flatMap { CGColorSpace(name: $0) } ?? CGColorSpaceCreateDeviceRGB())
        let context = try #require(CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: colourSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(try #require(CGColor(colorSpace: colourSpace, components: components + [1])))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let image = try #require(context.makeImage())
        return try encode(image, as: type)
    }

    @Test func adobeRGBConvertsThroughItsOwnPrimaries() throws {
        let converted = try #require(try StillMedia.phoneRendition(try rgb(CGColorSpace.adobeRGB1998, .jpeg)))
        #expect(converted.input.contains("JPEG · Adobe RGB (1998)"))
        #expect(converted.treatment.contains("clipped"))
        // Independent Adobe RGB (1998) to sRGB conversion: gamma 563/256, then the D65 linear matrix.
        let codes: [Double] = [166.0 / 255, 77.0 / 255, 51.0 / 255].map { pow($0, 563.0 / 256) }
        let matrix = [[1.398356, -0.398356, 0.0], [0.0, 1.0, 0.0], [0.0, -0.042929, 1.042929]]
        for channel in 0..<3 {
            let linear = zip(matrix[channel], codes).reduce(0.0) { $0 + $1.0 * $1.1 }
            let expected = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
            // JPEG chroma quantisation adds a little error on a flat patch.
            #expect(abs(Double(converted.photo.rgba[channel]) - expected) < 0.02)
        }
    }

    @Test func widerGamutsAndOtherModelsAreNamedAndConverted() throws {
        let prophoto = try #require(try StillMedia.phoneRendition(try rgb(CGColorSpace.rommrgb, .png)))
        #expect(prophoto.input.contains("PNG · ProPhoto RGB"))
        let rec2020 = try #require(try StillMedia.phoneRendition(try rgb(CGColorSpace.itur_2020, .tiff)))
        #expect(rec2020.input.contains("TIFF · Rec. 2020"))

        let grey = try #require(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        let greyContext = try #require(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: grey, bitmapInfo: CGImageAlphaInfo.none.rawValue))
        greyContext.setFillColor(try #require(CGColor(colorSpace: grey, components: [0.5, 1])))
        greyContext.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let greyImage = try #require(greyContext.makeImage())
        let greyPhoto = try #require(try StillMedia.phoneRendition(try encode(greyImage, as: .png)))
        let pixel = greyPhoto.photo.rgba
        #expect(abs(pixel[0] - pixel[1]) < 0.002 && abs(pixel[1] - pixel[2]) < 0.002)
        #expect(abs(Double(pixel[0]) - 0.5) < 0.03)

        let cmyk = try #require(CGColorSpace(name: CGColorSpace.genericCMYK))
        let cmykContext = try #require(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: cmyk, bitmapInfo: CGImageAlphaInfo.none.rawValue))
        cmykContext.setFillColor(try #require(CGColor(colorSpace: cmyk, components: [0, 0.6, 0.8, 0.1, 1])))
        cmykContext.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let cmykImage = try #require(cmykContext.makeImage())
        let print = try #require(try StillMedia.phoneRendition(try encode(cmykImage, as: .jpeg)))
        #expect(print.treatment.contains("CMYK") || print.input.contains("CMYK"))
        #expect(print.photo.rgba[0] > print.photo.rgba[2])
    }

    @Test func plainSRGBKeepsItsRouteAndUntaggedFilesAsk() throws {
        #expect(try StillMedia.phoneRendition(try rgb(CGColorSpace.sRGB, .png)) == nil)
        #expect(try StillMedia.phoneRendition(try rgb(CGColorSpace.sRGB, .jpeg)) == nil)

        let gif = try rgb(nil, .gif)
        let source = try #require(CGImageSourceCreateWithData(gif as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        if properties?[kCGImagePropertyProfileName as String] == nil {
            #expect(throws: StillMediaError.self) { try StillMedia.phoneRendition(gif) }
        }
        let declared = try #require(try StillMedia.phoneRendition(gif, declareSRGB: true))
        #expect(declared.input.hasPrefix("GIF · "))

        let frame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let animated = try encode(frame, as: .gif, frames: 2)
        #expect(throws: StillMediaError.self) { try StillMedia.phoneRendition(animated, declareSRGB: true) }
    }

    @Test func everyListedTypeHasAReadableContainer() {
        let identifiers = Set(StillMedia.importTypes.map(\.identifier))
        for type in [UTType.png, .jpeg, .tiff, .heic, .heif, .webP, .gif, .bmp] {
            #expect(identifiers.contains(type.identifier))
        }
    }
}
