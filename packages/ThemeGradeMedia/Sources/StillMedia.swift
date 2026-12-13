import CoreGraphics
import Darwin
import Foundation
import ImageIO
import ThemeGradeContracts
import UniformTypeIdentifiers

public enum StillMediaError: LocalizedError {
    case unsupported(String)
    case needsProfile
    case decodeFailed
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .unsupported(detail), let .exportFailed(detail): detail
        case .needsProfile: "Choose the source colour profile before grading. This image has no verified colour tag."
        case .decodeFailed: "The image could not be decoded."
        }
    }
}

public struct StillImage: Sendable {
    public let width: Int
    public let height: Int
    public let orientation: Int
    public let sourceDigest: String
    public let profileWasDeclared: Bool
    public let rgba: [Float]

    public var floatData: Data { rgba.withUnsafeBytes { Data($0) } }

    public func preview(maxEdge: Int = 1280, profile: ColorProfile = .sRGB) -> StillImage {
        preview(maxEdge: maxEdge, profile: profile, checkCancellation: {})
    }

    public func preview(maxEdge: Int = 1280, profile: ColorProfile = .sRGB,
                        checkCancellation: () throws -> Void) rethrows -> StillImage {
        try checkCancellation()
        let edge = max(width, height)
        guard edge > maxEdge, maxEdge > 0 else { return self }
        let scale = Double(maxEdge) / Double(edge)
        let outputWidth = max(1, Int((Double(width) * scale).rounded()))
        let outputHeight = max(1, Int((Double(height) * scale).rounded()))
        return try resizedPreview(width: outputWidth, height: outputHeight, profile: profile, checkCancellation: checkCancellation)
    }

    func resizedPreview(width outputWidth: Int, height outputHeight: Int, profile: ColorProfile,
                        checkCancellation: () throws -> Void) rethrows -> StillImage {
        guard width != outputWidth || height != outputHeight else { return self }
        let stepX = Double(width) / Double(outputWidth)
        let stepY = Double(height) / Double(outputHeight)
        func decode(_ value: Double) -> Double { profile == .sRGB ? StillMedia.linear(value) : pow(max(0, min(value, 1)), 2.4) }
        func encode(_ value: Double) -> Double { profile == .sRGB ? StillMedia.sRGB(value) : pow(value, 1 / 2.4) }
        var pixels = [Float](repeating: 0, count: outputWidth * outputHeight * 4)
        for y in 0..<outputHeight {
            try checkCancellation()
            let top = Double(y) * stepY
            let bottom = Double(y + 1) * stepY
            for x in 0..<outputWidth {
                let left = Double(x) * stepX
                let right = Double(x + 1) * stepX
                var red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0
                for sy in Int(top)..<min(height, Int(ceil(bottom))) {
                    for sx in Int(left)..<min(width, Int(ceil(right))) {
                        let weight = (min(bottom, Double(sy + 1)) - max(top, Double(sy)))
                            * (min(right, Double(sx + 1)) - max(left, Double(sx)))
                        let i = (sy * width + sx) * 4
                        let covered = Double(rgba[i + 3]) * weight
                        red += decode(Double(rgba[i])) * covered
                        green += decode(Double(rgba[i + 1])) * covered
                        blue += decode(Double(rgba[i + 2])) * covered
                        alpha += covered
                    }
                }
                let index = (y * outputWidth + x) * 4
                pixels[index + 3] = Float(alpha / (stepX * stepY))
                if alpha > 1e-8 {
                    pixels[index] = Float(encode(red / alpha))
                    pixels[index + 1] = Float(encode(green / alpha))
                    pixels[index + 2] = Float(encode(blue / alpha))
                }
            }
        }
        return StillImage(
            width: outputWidth, height: outputHeight, orientation: orientation,
            sourceDigest: sourceDigest, profileWasDeclared: profileWasDeclared, rgba: pixels
        )
    }
}

public enum StillExportPreset: String, CaseIterable, Identifiable, Sendable {
    case png = "still_png16_srgb"
    case jpeg = "still_jpeg_srgb"

    public var id: String { rawValue }
    public var title: String { self == .png ? "16-bit PNG" : "JPEG" }
    public var fileExtension: String { self == .png ? "png" : "jpg" }
    var type: UTType { self == .png ? .png : .jpeg }
}

public enum StillMedia {
    public static func open(_ url: URL, declareSRGB: Bool = false,
                            checkingCodec: ((String) throws -> Void)? = nil) throws -> StillImage {
        let accessible = url.startAccessingSecurityScopedResource()
        defer { if accessible { url.stopAccessingSecurityScopedResource() } }
        return try open(Data(contentsOf: url, options: .mappedIfSafe), declareSRGB: declareSRGB,
                        checkingCodec: checkingCodec)
    }

    public static func open(_ bytes: Data, declareSRGB: Bool = false,
                            checkingCodec: ((String) throws -> Void)? = nil) throws -> StillImage {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(source) == 1,
              let identifier = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier].contains(identifier),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw StillMediaError.unsupported("Import a single PNG, RGB JPEG or supported TIFF still.")
        }
        guard let width = props[kCGImagePropertyPixelWidth as String] as? Int,
              let height = props[kCGImagePropertyPixelHeight as String] as? Int,
              (1...32_768).contains(width), (1...32_768).contains(height),
              width * height <= 100_000_000,
              let depth = props[kCGImagePropertyDepth as String] as? Int,
              [8, 16].contains(depth), (identifier != UTType.jpeg.identifier || depth == 8) else {
            throw StillMediaError.unsupported("The image dimensions or sample depth exceed still support.")
        }
        if identifier == UTType.tiff.identifier,
           let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
           let compression = tiff[kCGImagePropertyTIFFCompression as String] as? Int,
           ![1, 5].contains(compression) {
            throw StillMediaError.unsupported("Use an uncompressed or LZW TIFF.")
        }
        let codec = identifier == UTType.png.identifier ? "png\(depth)"
            : (identifier == UTType.jpeg.identifier ? "jpeg" : "tiff")
        try checkingCodec?(codec)
        guard let image = CGImageSourceCreateImageAtIndex(
            source, 0, [kCGImageSourceShouldCache: false] as CFDictionary
        ), image.colorSpace?.model == .rgb, image.bitsPerComponent == depth else {
            throw StillMediaError.unsupported("Use an RGB still with 8- or 16-bit integer components.")
        }
        let profile = (props[kCGImagePropertyProfileName as String] as? String)?.lowercased()
        let pngProperties = props[kCGImagePropertyPNGDictionary as String] as? [String: Any]
        let explicitSRGB = pngProperties?[kCGImagePropertyPNGsRGBIntent as String] != nil
        let recognized = profile?.contains("srgb") == true
        if profile != nil && !recognized {
            throw StillMediaError.unsupported("This colour profile is outside the verified SDR still profiles.")
        }
        // ImageIO can synthesize an sRGB profile name for an untagged JPEG.
        // Require an actual EXIF declaration or an embedded ICC segment.
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let explicitJPEG = (exif?[kCGImagePropertyExifColorSpace as String] as? Int) == 1
        let isTagged = identifier == UTType.jpeg.identifier
            ? recognized && (explicitJPEG || jpegHasICC(bytes)) : explicitSRGB || recognized
        if !isTagged {
            guard identifier == UTType.jpeg.identifier else {
                throw StillMediaError.unsupported("Use a tagged sRGB PNG or TIFF.")
            }
            guard declareSRGB else { throw StillMediaError.needsProfile }
        }
        let orientation = props[kCGImagePropertyOrientation as String] as? Int ?? 1
        guard (1...8).contains(orientation) else { throw StillMediaError.decodeFailed }
        let original = try decodedRGBA(image)
        let oriented = orient(original, width: width, height: height, orientation: orientation)
        return StillImage(
            width: orientation >= 5 ? height : width, height: orientation >= 5 ? width : height,
            orientation: orientation, sourceDigest: ContentDigest.sha256(bytes),
            profileWasDeclared: !isTagged, rgba: oriented
        )
    }

    /// Import a supported phone photo into the existing SDR grading space.
    /// The caller stores the resulting PNG16, so replay never invokes ImageIO's HDR conversion.
    package static func phoneRendition(_ bytes: Data) throws -> (photo: StillImage, input: String, treatment: String)? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String? else { return nil }
        let heic = identifier == UTType.heic.identifier
        guard heic || [UTType.jpeg.identifier, UTType.png.identifier, UTType.tiff.identifier].contains(identifier),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }

        var gainMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        if #available(macOS 15, *), !gainMap {
            gainMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
        }
        let tag = properties[kCGImagePropertyProfileName as String] as? String
        let headroom = (properties["Headroom"] as? NSNumber)?.doubleValue
            ?? (properties["Headroom"] as? String).flatMap(Double.init) ?? 1
        let taggedP3 = tag?.localizedCaseInsensitiveContains("display p3") == true
        let taggedHDR = tag?.localizedCaseInsensitiveContains("PQ") == true
            || tag?.localizedCaseInsensitiveContains("HLG") == true
        guard heic || gainMap || taggedP3 || taggedHDR || headroom > 1 else { return nil }
        guard CGImageSourceGetCount(source) == 1 else {
            throw StillMediaError.unsupported("Choose a single photo. Bursts and image sequences are unsupported.")
        }
        guard let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              (1...32_768).contains(width), (1...32_768).contains(height), width * height <= 100_000_000,
              let depth = properties[kCGImagePropertyDepth as String] as? Int,
              (heic ? [8, 10, 12, 16] : [8, 16]).contains(depth),
              identifier != UTType.jpeg.identifier || depth == 8 else {
            throw StillMediaError.unsupported("The photo dimensions or sample depth exceed still import support.")
        }
        if identifier == UTType.tiff.identifier,
           let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
           let compression = tiff[kCGImagePropertyTIFFCompression as String] as? Int,
           ![1, 5].contains(compression) {
            throw StillMediaError.unsupported("Use an uncompressed or LZW TIFF.")
        }
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1
        guard (1...8).contains(orientation) else { throw StillMediaError.decodeFailed }
        let options = [kCGImageSourceShouldCache: false] as [CFString: Any]
        guard let base = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary),
              let space = base.colorSpace, space.model == .rgb else { throw StillMediaError.decodeFailed }
        func sdrProfile(_ space: CGColorSpace?) -> String? {
            guard let space else { return nil }
            if space == CGColorSpace(name: CGColorSpace.displayP3) { return "Display P3" }
            if space == CGColorSpace(name: CGColorSpace.sRGB) { return "sRGB" }
            return nil
        }

        let hdr = CGColorSpaceUsesITUR_2100TF(space) || taggedHDR || headroom > 1
        let image: CGImage
        let toneMap: Bool
        let input: String
        let treatment: String
        if gainMap || hdr {
            var request = options
            request[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToSDR
            let sdr = CGImageSourceCreateImageAtIndex(source, 0, request as CFDictionary)
            let baseProfile = sdrProfile(base.colorSpace)
            // An SDR-tagged primary image with HDR headroom can also expose its SDR
            // rendition on systems that do not report the ISO auxiliary item.
            let canUseBase = gainMap || (!taggedHDR && baseProfile != nil && headroom > 1)
            if canUseBase, let sdr, let profile = sdrProfile(sdr.colorSpace), isSDRImage(sdr) {
                image = sdr
                toneMap = false
                input = (gainMap ? "HDR gain map · " : "HDR photo · ") + profile
                treatment = "Used the SDR photo rendition"
            } else if #available(macOS 15, *), hdr {
                request[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToHDR
                guard let expanded = CGImageSourceCreateImageAtIndex(source, 0, request as CFDictionary),
                      let expandedSpace = expanded.colorSpace, expandedSpace.model == .rgb,
                      CGColorSpaceUsesITUR_2100TF(expandedSpace) || (gainMap && !isSDRImage(expanded)) else {
                    throw StillMediaError.unsupported("ThemeGrade could not verify the HDR photo. Export an sRGB copy and try again.")
                }
                image = expanded
                toneMap = true
                input = CGColorSpaceUsesITUR_2100TF(expandedSpace)
                    ? (CGColorSpaceIsPQBased(expandedSpace) ? "PQ" : "HLG") : "HDR gain map"
                treatment = "HDR tone mapped to SDR"
            } else {
                throw StillMediaError.unsupported("This HDR photo needs a supported SDR base or HDR tone mapping on macOS 15 or later. You can import an sRGB copy.")
            }
        } else {
            guard let profile = sdrProfile(space), tag != nil else {
                throw StillMediaError.unsupported("This photo needs a verified sRGB or Display P3 colour profile.")
            }
            image = base
            toneMap = false
            input = profile
            treatment = profile == "sRGB" ? "Decoded to SDR" : "Display P3 converted to sRGB"
        }
        guard image.width == width, image.height == height else { throw StillMediaError.decodeFailed }
        try Task.checkCancellation()
        let pixels = try decodedRGBA(image, toneMap: toneMap)
        let photo = StillImage(width: orientation >= 5 ? height : width, height: orientation >= 5 ? width : height,
                               orientation: orientation, sourceDigest: ContentDigest.sha256(bytes),
                               profileWasDeclared: false,
                               rgba: orient(pixels, width: width, height: height, orientation: orientation))
        let container = heic ? "HEIC" : identifier == UTType.jpeg.identifier ? "JPEG" : identifier == UTType.png.identifier ? "PNG" : "TIFF"
        return (photo, "\(container) · \(input) · \(depth)-bit · orientation \(orientation)", treatment)
    }

    private static func isSDRImage(_ image: CGImage) -> Bool {
        if let space = image.colorSpace, CGColorSpaceUsesITUR_2100TF(space) { return false }
        if #available(macOS 15, *), image.contentHeadroom > 1 { return false }
        return true
    }

    private static func jpegHasICC(_ bytes: Data) -> Bool {
        let signature = Array("ICC_PROFILE\0".utf8)
        return bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard raw.count > 2, raw[0] == 0xff, raw[1] == 0xd8 else { return false }
            var cursor = 2
            while cursor < raw.count && raw[cursor] == 0xff {
                while cursor < raw.count && raw[cursor] == 0xff { cursor += 1 }
                guard cursor + 3 <= raw.count else { return false }
                let marker = raw[cursor]
                if marker == 0xda || marker == 0xd9 { break }
                let length = Int(raw[cursor + 1]) * 256 + Int(raw[cursor + 2])
                guard length >= 2, cursor + 1 + length <= raw.count else { return false }
                if marker == 0xe2, length > signature.count + 4,
                   raw[(cursor + 3)..<(cursor + 3 + signature.count)].elementsEqual(signature) {
                    return true
                }
                cursor += 1 + length
            }
            return false
        }
    }

    private static func decodedRGBA(_ image: CGImage, toneMap: Bool = false) throws -> [Float] {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw StillMediaError.decodeFailed }
        let width = image.width
        let height = image.height
        var pixels = [Float](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let flags = CGBitmapInfo.floatComponents.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 32, bytesPerRow: width * 16, space: space, bitmapInfo: flags
            ) else { throw StillMediaError.decodeFailed }
            context.setBlendMode(.copy)
            context.interpolationQuality = .none
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            if toneMap {
                guard #available(macOS 15, *),
                      context.draw(image, in: bounds, by: .referenceWhiteBased, options: nil) else {
                    throw StillMediaError.unsupported("This Mac could not convert the HDR photo to SDR.")
                }
            } else {
                context.draw(image, in: bounds)
            }
        }
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = pixels[index + 3]
            guard (0...1).contains(alpha) else { throw StillMediaError.decodeFailed }
            for channel in 0..<3 {
                let component = pixels[index + channel]
                guard component.isFinite else { throw StillMediaError.decodeFailed }
                pixels[index + channel] = alpha <= 1e-8 ? 0 : component / alpha
            }
        }
        return pixels
    }

    private static func orient(_ input: [Float], width: Int, height: Int, orientation: Int) -> [Float] {
        guard orientation != 1 else { return input }
        let outputWidth = orientation >= 5 ? height : width
        let outputHeight = orientation >= 5 ? width : height
        var output = input
        for y in 0..<outputHeight {
            for x in 0..<outputWidth {
                let point: (Int, Int)
                switch orientation {
                case 2: point = (width - 1 - x, y)
                case 3: point = (width - 1 - x, height - 1 - y)
                case 4: point = (x, height - 1 - y)
                case 5: point = (y, x)
                case 6: point = (y, height - 1 - x)
                case 7: point = (width - 1 - y, height - 1 - x)
                default: point = (width - 1 - y, x)
                }
                let start = (point.1 * width + point.0) * 4
                let dest = (y * outputWidth + x) * 4
                output.replaceSubrange(dest..<(dest + 4), with: input[start..<(start + 4)])
            }
        }
        return output
    }

    public static func displayImage(_ rgba: [Float], width: Int, height: Int) throws -> CGImage {
        try image(rgba, width: width, height: height, depth: 8, background: nil, opaque: false)
    }

    public static func encode(
        _ rgba: [Float], width: Int, height: Int, preset: StillExportPreset, background: [Double]? = nil
    ) throws -> Data {
        let image = try image(
            rgba, width: width, height: height, depth: preset == .png ? 16 : 8,
            background: background, opaque: preset == .jpeg
        )
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            bytes, preset.type.identifier as CFString, 1, nil
        ) else { throw StillMediaError.exportFailed("The image encoder is unavailable.") }
        let options = preset == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.95] : [:]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let check = CGImageSourceCreateWithData(bytes as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(check, 0, nil),
              decoded.width == width, decoded.height == height, decoded.bitsPerComponent == (preset == .png ? 16 : 8) else {
            throw StillMediaError.exportFailed("The encoded still did not pass the reopen check.")
        }
        return bytes as Data
    }

    private static func image(
        _ rgba: [Float], width: Int, height: Int, depth: Int, background: [Double]?, opaque: Bool
    ) throws -> CGImage {
        guard (1...32_768).contains(width), (1...32_768).contains(height), width * height <= 100_000_000,
              rgba.count == width * height * 4, rgba.allSatisfy(\.isFinite) else {
            throw StillMediaError.exportFailed("Invalid still output pixels.")
        }
        if let background, background.count != 3 || !background.allSatisfy({ (0...1).contains($0) }) {
            throw StillMediaError.exportFailed("The selected background is outside the supported colour range.")
        }
        if opaque && background == nil && stride(from: 3, to: rgba.count, by: 4).contains(where: { rgba[$0] < 1 }) {
            throw StillMediaError.exportFailed("Choose a background for the transparent image before exporting JPEG.")
        }
        let maxCode = depth == 16 ? 65535.0 : 255.0
        let byteStride = depth / 8
        var bytes = Data(count: rgba.count * byteStride)
        bytes.withUnsafeMutableBytes { storage in
            let output = storage.bindMemory(to: UInt8.self)
            for index in stride(from: 0, to: rgba.count, by: 4) {
                let alpha = Double(rgba[index + 3])
                for channel in 0..<4 {
                    var value = Double(rgba[index + channel])
                    if opaque && channel == 3 { value = 1 }
                    if opaque, channel < 3, alpha < 1, let background {
                        value = sRGB(alpha * linear(value) + (1 - alpha) * background[channel])
                    }
                    let code = UInt16(floor(max(0, min(1, value)) * maxCode + 0.5))
                    let i = (index + channel) * byteStride
                    output[i] = UInt8(truncatingIfNeeded: code)
                    if depth == 16 { output[i + 1] = UInt8(code >> 8) }
                }
            }
        }
        let order = depth == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0
        let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : .last
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: bytes as CFData),
              let result = CGImage(
                width: width, height: height, bitsPerComponent: depth, bitsPerPixel: depth * 4,
                bytesPerRow: width * depth / 2, space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: order | alpha.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .relativeColorimetric
              ) else { throw StillMediaError.exportFailed("The output bitmap could not be created.") }
        return result
    }

    public static func publish(_ data: Data, to destination: URL) throws {
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        let final = parent.appendingPathComponent(destination.lastPathComponent)
        let temporary = parent.appendingPathComponent(".themegrade-" + UUID().uuidString)
        try data.write(to: temporary, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let handle = try FileHandle(forWritingTo: temporary)
        defer { try? handle.close() }
        try handle.synchronize()
        guard Darwin.link(temporary.path, final.path) == 0 else {
            throw StillMediaError.exportFailed("Export could not publish a new file at this destination. Choose an unused name.")
        }
    }

    public static func publishBundle(_ files: [String: Data], to destination: URL) throws {
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        let final = parent.appendingPathComponent(destination.lastPathComponent)
        let temporary = parent.appendingPathComponent(".themegrade-" + UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: temporary) }
        for (name, data) in files {
            guard !name.isEmpty, ![".", ".."].contains(name), !name.contains("/") else {
                throw StillMediaError.exportFailed("Invalid bundle member name.")
            }
            let file = temporary.appendingPathComponent(name)
            try publish(data, to: file)
            guard try Data(contentsOf: file) == data else {
                throw StillMediaError.exportFailed("The written bundle member could not be verified.")
            }
        }
        guard Darwin.renamex_np(temporary.path, final.path, UInt32(RENAME_EXCL)) == 0 else {
            throw StillMediaError.exportFailed("Choose a new folder name for the LUT and manifest.")
        }
    }

    static func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
    static func sRGB(_ x: Double) -> Double { x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055 }
}
