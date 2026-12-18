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
        case .needsProfile: "This photo has no colour profile. Choose whether to treat it as sRGB."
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
    /// macOS converted this photo to other pixels than when it was imported, usually after an update (N23).
    public var isConvertedDifferently = false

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
        try checkCancellation()
        let width = width
        let resize = AreaResize(width: width, height: height, outWidth: outputWidth, outHeight: outputHeight)
        let pixels = rgba.withUnsafeBufferPointer { buffer -> [Float] in
            nonisolated(unsafe) let source = buffer.baseAddress!
            let isSRGB = profile == .sRGB
            return resize.run(encode: { isSRGB ? StillMedia.sRGB($0) : pow($0, 1 / 2.4) }) { y, line in
                let from = source + y * width * 4
                for x in 0..<width {
                    let alpha = Double(from[4 * x + 3])
                    func light(_ c: Int) -> Double {
                        let value = Double(from[4 * x + c])
                        return alpha * (isSRGB ? StillMedia.linear(value) : pow(max(0, min(value, 1)), 2.4))
                    }
                    line[x] = SIMD4(light(0), light(1), light(2), alpha)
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
    /// The JPEG quality used unless Settings says otherwise (N13).
    public static let defaultJPEGQuality = 0.95
    public static let jpegQualityRange = 0.5...1.0

    /// A quality held to the allowed range and to whole percent, so the receipt records what was used.
    public static func jpegQuality(_ value: Double) -> Double {
        guard value.isFinite else { return defaultJPEGQuality }
        return (min(max(value, jpegQualityRange.lowerBound), jpegQualityRange.upperBound) * 100).rounded() / 100
    }

    public static func open(_ url: URL, declareSRGB: Bool = false,
                            checkingCodec: ((String) throws -> Void)? = nil) throws -> StillImage {
        let accessible = url.startAccessingSecurityScopedResource()
        defer { if accessible { url.stopAccessingSecurityScopedResource() } }
        return try open(Data(contentsOf: url, options: .mappedIfSafe), declareSRGB: declareSRGB,
                        checkingCodec: checkingCodec)
    }

    public static func open(_ bytes: Data, declareSRGB: Bool = false,
                            checkingCodec: ((String) throws -> Void)? = nil) throws -> StillImage {
        let found = try checked(bytes, declareSRGB: declareSRGB, checkingCodec: checkingCodec)
        let width = found.image.width, height = found.image.height, orientation = found.orientation
        let original = try decodedRGBA(found.image)
        return StillImage(
            width: orientation >= 5 ? height : width, height: orientation >= 5 ? width : height,
            orientation: orientation, sourceDigest: ContentDigest.sha256(bytes), profileWasDeclared: !found.isTagged,
            rgba: orient(original, width: width, height: height, orientation: orientation)
        )
    }

    /// Checks that a file is an sRGB still that ThemeGrade reads as it is, before any pixel is decoded.
    /// `reducedFor` lets a JPEG decode at a half, quarter or eighth of its size when the picture is wanted at least
    /// twice smaller than that, for small tiles (N24). The size returned is always the whole photo's.
    static func checked(_ bytes: Data, declareSRGB: Bool, checkingCodec: ((String) throws -> Void)? = nil,
                        reducedFor maxEdge: Int? = nil) throws
        -> (image: CGImage, orientation: Int, isTagged: Bool, width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(source) == 1,
              let identifier = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier].contains(identifier),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw StillMediaError.unsupported("ThemeGrade can't read this file. Use a single JPEG, PNG, TIFF, HEIC, AVIF, WebP or another common photo format.")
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
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        var factor = 1
        if let maxEdge, identifier == UTType.jpeg.identifier,
           let reduced = [8, 4, 2].first(where: { max(width, height) / $0 >= 2 * maxEdge }) {
            factor = reduced
            options[kCGImageSourceSubsampleFactor] = factor
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary),
              image.colorSpace?.model == .rgb, image.bitsPerComponent == depth else {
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
            guard declareSRGB else { throw StillMediaError.needsProfile }
        }
        let orientation = props[kCGImagePropertyOrientation as String] as? Int ?? 1
        guard (1...8).contains(orientation) else { throw StillMediaError.decodeFailed }
        guard abs(image.width - (width + factor - 1) / factor) <= 1, abs(image.height - (height + factor - 1) / factor) <= 1 else {
            throw StillMediaError.decodeFailed
        }
        return (image, orientation, isTagged, width, height)
    }

    /// Still file types ThemeGrade can import, camera RAW included. PNG, JPEG and LZW or uncompressed TIFF that are
    /// already sRGB keep their normal route; the others are converted to sRGB when they are opened.
    public static let importTypes: [UTType] = {
        var types: [UTType] = [.png, .jpeg, .tiff, .heic, .heif, .webP, .bmp, .gif, .rawImage]
        for identifier in ["public.avif", "public.jpeg-2000", "com.adobe.photoshop-image"] {
            if let type = UTType(identifier) { types.append(type) }
        }
        return types
    }()

    private static func containerName(_ identifier: String) -> String? {
        switch identifier {
        case UTType.jpeg.identifier: "JPEG"
        case UTType.png.identifier: "PNG"
        case UTType.tiff.identifier: "TIFF"
        case UTType.heic.identifier: "HEIC"
        case UTType.heif.identifier: "HEIF"
        case UTType.webP.identifier: "WebP"
        case UTType.bmp.identifier: "BMP"
        case UTType.gif.identifier: "GIF"
        case "public.avif": "AVIF"
        case "public.jpeg-2000": "JPEG 2000"
        case "com.adobe.photoshop-image": "Photoshop"
        default: nil
        }
    }

    /// A readable name for a common colour profile, matched on the decoded colour space.
    package static func profileName(_ space: CGColorSpace?) -> String? {
        guard let decoded = space?.model == .indexed ? space?.baseColorSpace : space else { return nil }
        let known: [(CFString, String)] = [
            (CGColorSpace.sRGB, "sRGB"), (CGColorSpace.displayP3, "Display P3"),
            (CGColorSpace.adobeRGB1998, "Adobe RGB (1998)"), (CGColorSpace.rommrgb, "ProPhoto RGB"),
            (CGColorSpace.itur_2020, "Rec. 2020"), (CGColorSpace.itur_709, "Rec. 709"),
            (CGColorSpace.dcip3, "DCI-P3"), (CGColorSpace.linearSRGB, "Linear sRGB"),
            (CGColorSpace.genericRGBLinear, "Generic linear RGB"), (CGColorSpace.genericGrayGamma2_2, "Grey, gamma 2.2"),
            (CGColorSpace.linearGray, "Linear grey"), (CGColorSpace.genericCMYK, "Generic CMYK")
        ]
        for (name, title) in known where CGColorSpace(name: name) == decoded { return title }
        return nil
    }

    /// Convert a photo that is not plain sRGB into the SDR sRGB grading space: HDR and gain-map photos,
    /// other colour profiles (Display P3, Adobe RGB, ProPhoto RGB, Rec. 2020, greyscale, CMYK and
    /// custom ICC profiles), containers such as HEIC, AVIF and WebP, and camera RAW.
    /// Returns nil for an sRGB or untagged PNG, JPEG or TIFF, which keep their normal route.
    /// `convert` adds a checksum of the result, so a later conversion can be compared with this one.
    package static func phoneRendition(_ bytes: Data, declareSRGB: Bool = false,
                                       fileExtension: String? = nil) throws -> (photo: StillImage, input: String, treatment: String)? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String? else { return nil }
        if let type = rawType(identifier, fileExtension: fileExtension) { return try rawRendition(bytes, type: type) }
        guard let container = containerName(identifier),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }

        var gainMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        if #available(macOS 15, *), !gainMap {
            gainMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
        }
        let tag = properties[kCGImagePropertyProfileName as String] as? String
        let headroom = (properties["Headroom"] as? NSNumber)?.doubleValue
            ?? (properties["Headroom"] as? String).flatMap(Double.init) ?? 1
        let taggedHDR = tag?.localizedCaseInsensitiveContains("PQ") == true
            || tag?.localizedCaseInsensitiveContains("HLG") == true
        let tiffCompression = (properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any])?[kCGImagePropertyTIFFCompression as String] as? Int
        let direct = [UTType.jpeg.identifier, UTType.png.identifier].contains(identifier)
            || (identifier == UTType.tiff.identifier && [1, 5].contains(tiffCompression ?? 1))
        let options = [kCGImageSourceShouldCache: false] as [CFString: Any]
        // ImageIO decodes lazily, so this reads the colour space without decoding pixels.
        guard let base = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary),
              let space = base.colorSpace else { throw StillMediaError.decodeFailed }
        let named = profileName(space)
        let hdrCandidate = gainMap || taggedHDR || headroom > 1
        let plainSRGB = tag == nil || tag?.localizedCaseInsensitiveContains("srgb") == true || named == "sRGB"
        if direct && space.model == .rgb && !hdrCandidate && plainSRGB { return nil }

        guard CGImageSourceGetCount(source) == 1 else {
            throw StillMediaError.unsupported("Choose a single photo. Animated images, bursts and image sequences are unsupported.")
        }
        guard let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              (1...32_768).contains(width), (1...32_768).contains(height), width * height <= 100_000_000,
              let depth = properties[kCGImagePropertyDepth as String] as? Int,
              [1, 2, 4, 8, 10, 12, 16].contains(depth),
              identifier != UTType.jpeg.identifier || depth == 8 else {
            throw StillMediaError.unsupported("The photo is too large or uses an unsupported sample depth. Export a 16-bit or 8-bit copy.")
        }
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1
        guard (1...8).contains(orientation) else { throw StillMediaError.decodeFailed }
        guard [.rgb, .monochrome, .cmyk, .indexed].contains(space.model) else {
            throw StillMediaError.unsupported("This colour model isn't supported. Export an RGB, greyscale or CMYK copy.")
        }
        func sdrProfile(_ space: CGColorSpace?) -> String? {
            guard let space else { return nil }
            if space == CGColorSpace(name: CGColorSpace.displayP3) { return "Display P3" }
            if space == CGColorSpace(name: CGColorSpace.sRGB) { return "sRGB" }
            return nil
        }

        let hdr = space.model == .rgb && (CGColorSpaceUsesITUR_2100TF(space) || taggedHDR || headroom > 1)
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
        } else if tag != nil || (named != nil && !direct) {
            // HEIC and AVIF can describe colour in their headers instead of an ICC profile.
            image = base
            toneMap = false
            let model = space.model == .monochrome ? "greyscale" : space.model == .cmyk ? "CMYK" : nil
            input = named ?? tag ?? "Embedded profile"
            switch input {
            case "sRGB": treatment = "Decoded to SDR"
            case "Display P3": treatment = "Display P3 converted to sRGB"
            case "Adobe RGB (1998)", "ProPhoto RGB", "Rec. 2020", "DCI-P3":
                treatment = "\(input) converted to sRGB; colours outside sRGB are clipped"
            default: treatment = "\(input)\(model.map { " (\($0))" } ?? "") converted to sRGB"
            }
        } else {
            // No colour profile: use sRGB only when the person said so.
            guard declareSRGB else { throw StillMediaError.needsProfile }
            let assumed: CGColorSpace? = switch space.model {
            case .rgb: CGColorSpace(name: CGColorSpace.sRGB)
            case .monochrome: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)
            default: nil
            }
            image = assumed.flatMap { base.copy(colorSpace: $0) } ?? base
            toneMap = false
            input = "No colour profile"
            treatment = "Treated as sRGB as you chose"
        }
        guard image.width == width, image.height == height else { throw StillMediaError.decodeFailed }
        try Task.checkCancellation()
        let pixels = try decodedRGBA(image, toneMap: toneMap)
        let photo = StillImage(width: orientation >= 5 ? height : width, height: orientation >= 5 ? width : height,
                               orientation: orientation, sourceDigest: ContentDigest.sha256(bytes),
                               profileWasDeclared: false,
                               rgba: orient(pixels, width: width, height: height, orientation: orientation))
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
        // Whole numbers without transparency are already what the loop below would leave.
        if !toneMap, [.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo), !image.bitmapInfo.contains(.floatComponents) { return pixels }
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

    static func orient(_ input: [Float], width: Int, height: Int, orientation: Int) -> [Float] {
        guard orientation != 1 else { return input }
        let outputWidth = orientation >= 5 ? height : width
        let outputHeight = orientation >= 5 ? width : height
        return [Float](unsafeUninitializedCapacity: input.count) { output, count in
            for y in 0..<outputHeight {
                for x in 0..<outputWidth {
                    let point = switch orientation {
                    case 2: (width - 1 - x, y)
                    case 3: (width - 1 - x, height - 1 - y)
                    case 4: (x, height - 1 - y)
                    case 5: (y, x)
                    case 6: (y, height - 1 - x)
                    case 7: (width - 1 - y, height - 1 - x)
                    default: (width - 1 - y, x)
                    }
                    let start = (point.1 * width + point.0) * 4, dest = (y * outputWidth + x) * 4
                    for c in 0..<4 { output[dest + c] = input[start + c] }
                }
            }
            count = input.count
        }
    }

    public static func displayImage(_ rgba: [Float], width: Int, height: Int) throws -> CGImage {
        try image(rgba, width: width, height: height, depth: 8, background: nil, opaque: false)
    }

    /// The details worth keeping from a photo's file: date, camera, lens, exposure, artist and copyright (N33).
    /// The exported pixels are already upright and in sRGB, so orientation, size, colour space and maker notes
    /// aren't copied. The location (GPS and the IPTC place names) is copied only when `includeLocation` is set.
    public static func details(of data: Data, includeLocation: Bool) -> [String: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return [:] }
        var kept: [String: Any] = [kCGImagePropertyOrientation as String: 1]
        if var exif = all[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            for key in [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifColorSpace,
                        kCGImagePropertyExifMakerNote, kCGImagePropertyExifComponentsConfiguration, kCGImagePropertyExifSubjectArea] {
                exif[key as String] = nil
            }
            kept[kCGImagePropertyExifDictionary as String] = exif
        }
        if let aux = all[kCGImagePropertyExifAuxDictionary as String] { kept[kCGImagePropertyExifAuxDictionary as String] = aux }
        // Only who and what took the photo: the rest of TIFF describes how that file was laid out, such as an
        // iPhone photo's 512-pixel tiles, and is wrong for the exported file.
        if let tiff = all[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            let wanted = [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime,
                          kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright, kCGImagePropertyTIFFImageDescription]
                .map { $0 as String }
            let chosen = tiff.filter { wanted.contains($0.key) }
            if !chosen.isEmpty { kept[kCGImagePropertyTIFFDictionary as String] = chosen }
        }
        if var iptc = all[kCGImagePropertyIPTCDictionary as String] as? [String: Any] {
            iptc[kCGImagePropertyIPTCImageOrientation as String] = nil
            if !includeLocation {
                for key in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
                            kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCCountryPrimaryLocationName,
                            kCGImagePropertyIPTCContentLocationCode, kCGImagePropertyIPTCContentLocationName] {
                    iptc[key as String] = nil
                }
            }
            kept[kCGImagePropertyIPTCDictionary as String] = iptc
        }
        if includeLocation, let gps = all[kCGImagePropertyGPSDictionary as String] {
            kept[kCGImagePropertyGPSDictionary as String] = gps
        }
        return kept
    }

    public static func encode(
        _ rgba: [Float], width: Int, height: Int, preset: StillExportPreset, background: [Double]? = nil,
        quality: Double = StillMedia.defaultJPEGQuality, details: [String: Any] = [:]
    ) throws -> Data {
        let image = try image(
            rgba, width: width, height: height, depth: preset == .png ? 16 : 8,
            background: background, opaque: preset == .jpeg
        )
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            bytes, preset.type.identifier as CFString, 1, nil
        ) else { throw StillMediaError.exportFailed("The image encoder is unavailable.") }
        var options = details
        if preset == .jpeg { options[kCGImageDestinationLossyCompressionQuality as String] = Self.jpegQuality(quality) }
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

    static func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
    static func sRGB(_ x: Double) -> Double { x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055 }
}
