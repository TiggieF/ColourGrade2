import CoreImage
import Foundation
import ImageIO
import ThemeGradeContracts
import UniformTypeIdentifiers

extension StillMedia {
    /// The camera RAW type of a file, from its contents or else its name. Some makers' files look like plain TIFF inside.
    static func rawType(_ identifier: String, fileExtension: String?) -> UTType? {
        if let type = UTType(identifier), type.conforms(to: .rawImage) { return type }
        guard identifier == UTType.tiff.identifier || identifier == "public.data", let fileExtension,
              let named = UTType(filenameExtension: fileExtension.lowercased()), named.conforms(to: .rawImage) else { return nil }
        return named
    }

    /// Develops a camera RAW photo with the white balance the camera chose and the Mac's own profile for that camera.
    /// It is the same neutral start Photos and Preview show (N28).
    static func rawRendition(_ bytes: Data, type: UTType) throws -> (photo: StillImage, input: String, treatment: String) {
        guard let filter = CIRAWFilter(imageData: bytes, identifierHint: type.identifier), let image = filter.outputImage,
              !image.extent.isInfinite, !image.extent.isEmpty else {
            throw StillMediaError.unsupported("This Mac can’t read this camera’s RAW files. A macOS update may add them, or export a TIFF or JPEG copy.")
        }
        let bounds = image.extent.integral
        let width = Int(bounds.width), height = Int(bounds.height)
        guard (1...32_768).contains(width), (1...32_768).contains(height), width * height <= 100_000_000 else {
            throw StillMediaError.unsupported("The photo is too large. Export a copy of up to 100 megapixels.")
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw StillMediaError.decodeFailed }
        try Task.checkCancellation()
        var pixels = [Float](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            CIContext(options: [.cacheIntermediates: false])
                .render(image, toBitmap: base, rowBytes: width * 16, bounds: bounds, format: .RGBAf, colorSpace: space)
        }
        try Task.checkCancellation()
        // Fail closed on a decoder that returns nothing rather than saving a black photo.
        var brightest: Float = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            for channel in 0..<3 {
                guard pixels[index + channel].isFinite else { throw StillMediaError.decodeFailed }
                let value = min(max(pixels[index + channel], 0), 1)
                pixels[index + channel] = value
                brightest = max(brightest, value)
            }
            pixels[index + 3] = 1
        }
        guard brightest > 0 else { throw StillMediaError.decodeFailed }
        let tiff = filter.properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let camera = (tiff?[kCGImagePropertyTIFFModel as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let photo = StillImage(width: width, height: height, orientation: Int(filter.orientation.rawValue),
                               sourceDigest: ContentDigest.sha256(bytes), profileWasDeclared: false, rgba: pixels)
        return (photo, "Camera RAW · \(camera.flatMap { $0.isEmpty ? nil : $0 } ?? "unknown camera")",
                "Developed with the camera’s white balance (RAW \(filter.decoderVersion.rawValue))")
    }
}
