import CoreImage
import Foundation
import ImageIO
import ThemeGradeContracts

struct CameraRawSettings: Codable, Sendable, Equatable {
    let decoder: String
    let model: String
    let black: [Double]
    let white: [Double]
    let matrix: [Double]
    let secondMatrix: [Double]?
    let neutral: [Double]
    let orientation: UInt32
    let temperature: Float
    let tint: Float
    let exposure: Float
    let baselineExposure: Float
    let boost: Float
    let shadowBoost: Float
    let mosaic: CameraDNGMetadata?
    let processing: Processing?

    // Preserve older development records, which only named the decoder version.
    struct Processing: Codable, Sendable, Equatable {
        let shadowBias: Float
        let gamutMapping: Bool
        let lensCorrection: Bool
        let highlightRecovery: Bool?
        let localToneMap: Float
        let luminanceNoiseReduction: Float
        let colourNoiseReduction: Float
        let sharpness: Float
        let contrast: Float
        let detail: Float
        let moireReduction: Float
        let exposureTime: Double?
        let aperture: Double?
        let iso: Int?
        let exposureBias: Double?

        init(_ filter: CIRAWFilter) {
            shadowBias = filter.shadowBias
            gamutMapping = filter.isGamutMappingEnabled
            lensCorrection = filter.isLensCorrectionEnabled
            if #available(macOS 26, *), filter.isHighlightRecoverySupported {
                highlightRecovery = filter.isHighlightRecoveryEnabled
            } else {
                highlightRecovery = nil
            }
            localToneMap = filter.localToneMapAmount
            luminanceNoiseReduction = filter.luminanceNoiseReductionAmount
            colourNoiseReduction = filter.colorNoiseReductionAmount
            sharpness = filter.sharpnessAmount
            contrast = filter.contrastAmount
            detail = filter.detailAmount
            moireReduction = filter.moireReductionAmount
            let exif = filter.properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
            exposureTime = exif?[kCGImagePropertyExifExposureTime as String] as? Double
            aperture = exif?[kCGImagePropertyExifFNumber as String] as? Double
            iso = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [Int])?.first
            exposureBias = exif?[kCGImagePropertyExifExposureBiasValue as String] as? Double
        }
    }
}

struct CameraRawFrame {
    let image: CIImage
    let recovery: CameraRecovery
    let settings: CameraRawSettings
    let digest: String
    var width: Int { Int(image.extent.width) }
    var height: Int { Int(image.extent.height) }

    static let rates = [24, 25, 30, 48, 50, 60]

    static func inputs(_ url: URL, sequence: Bool, fps: Int) throws -> [URL] {
        guard sequence else { return [url] }
        let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != ".DS_Store" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard rates.contains(fps), (2...(1800 * fps)).contains(files.count), let first = files.first else {
            throw ContractError.invalid("Choose a silent sequence of at least two frames, up to 30 minutes at a listed frame rate.")
        }
        let stem = first.deletingPathExtension().lastPathComponent
        let digits = String(stem.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        let prefix = stem.dropLast(digits.count)
        guard (1...12).contains(digits.count), let start = Int(digits) else {
            throw ContractError.invalid("Use a numbered CinemaDNG sequence such as shot0001.dng.")
        }
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let name = String(prefix) + String(format: "%0*lld", Int32(digits.count), Int64(start + index))
            guard file.pathExtension.lowercased() == "dng", file.deletingPathExtension().lastPathComponent == name else {
                throw ContractError.invalid("Choose one continuous numbered DNG sequence. Gaps, audio and extra files are unsupported.")
            }
        }
        return files
    }

    static func checkFile(_ url: URL) throws {
        try Task.checkCancellation()
        let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard url.pathExtension.lowercased() == "dng", attributes.isRegularFile == true,
              attributes.isSymbolicLink != true, (attributes.fileSize ?? Int.max) <= 512 * 1024 * 1024 else {
            throw ContractError.invalid("Choose a local DNG camera file up to 512 MiB.")
        }
    }

    static func read(_ url: URL, exposure: Float, recovery: CameraRecovery = .init()) throws -> Self {
        try recovery.validate()
        try checkFile(url)
        let bytes = try Data(contentsOf: url)
        try Task.checkCancellation()
        let metadata = try CameraDNGMetadata(reading: bytes)
        guard let filter = CIRAWFilter(imageData: bytes, identifierHint: "com.adobe.raw-image"),
              let dng = filter.properties[kCGImagePropertyDNGDictionary as String] as? [String: Any],
              let model = dng[kCGImagePropertyDNGUniqueCameraModel as String] as? String,
              !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, model.utf8.count <= 512,
              let neutral = dng[kCGImagePropertyDNGAsShotNeutral as String] as? [Double],
              neutral.count == 3, neutral.allSatisfy({ $0 > 0 && $0.isFinite }),
              let black = dng[kCGImagePropertyDNGBlackLevel as String] as? [Double],
              let white = dng[kCGImagePropertyDNGWhiteLevel as String] as? [Double],
              (1...256).contains(black.count), white.count == 1,
              black.allSatisfy({ $0.isFinite && $0 >= 0 }), white.allSatisfy(\.isFinite),
              let low = black.max(), let high = white.first, high > low, high <= Double((1 << metadata.bitDepth) - 1),
              let matrix = dng[kCGImagePropertyDNGColorMatrix1 as String] as? [Double],
              validMatrix(matrix) else {
            throw ContractError.unsupported("This Mac needs a mosaiced DNG with decoder support, model, black and white levels, camera matrix and as-shot white balance.")
        }
        let second = dng[kCGImagePropertyDNGColorMatrix2 as String] as? [Double]
        if dng[kCGImagePropertyDNGColorMatrix2 as String] != nil && second.map(validMatrix) != true {
            throw ContractError.unsupported("The second DNG camera matrix is incomplete or singular.")
        }
        filter.isDraftModeEnabled = false
        filter.scaleFactor = 1
        // Request decoder headroom before SDR output. Keep the original
        // decoder defaults when the user leaves these controls at zero.
        filter.extendedDynamicRangeAmount = recovery.extendedRange
        if #available(macOS 26, *), recovery.highlights > 0, filter.isHighlightRecoverySupported {
            filter.isHighlightRecoveryEnabled = true
        }
        filter.exposure = exposure
        try Task.checkCancellation()
        let native = filter.nativeSize
        let oriented = filter.orientation.rawValue >= 5 ? CGSize(width: native.height, height: native.width) : native
        guard !filter.isDraftModeEnabled, filter.scaleFactor == 1, filter.extendedDynamicRangeAmount == recovery.extendedRange,
              filter.exposure == exposure, !filter.decoderVersion.rawValue.isEmpty,
              let image = filter.outputImage, !image.extent.isInfinite, !image.extent.isEmpty,
              image.extent == image.extent.integral, image.extent.width * image.extent.height <= 60_000_000,
              max(image.extent.width, image.extent.height) <= 32_768,
              image.extent.size == oriented
        else { throw ContractError.unsupported("A full-resolution DNG rendition up to 60 MP is required.") }
        let settings = CameraRawSettings(decoder: filter.decoderVersion.rawValue, model: model,
            black: black, white: white, matrix: matrix, secondMatrix: second,
            neutral: neutral, orientation: filter.orientation.rawValue, temperature: filter.neutralTemperature,
            tint: filter.neutralTint, exposure: filter.exposure, baselineExposure: filter.baselineExposure,
            boost: filter.boostAmount, shadowBoost: filter.boostShadowAmount, mosaic: metadata,
            processing: CameraRawSettings.Processing(filter))
        return Self(image: image, recovery: recovery, settings: settings, digest: ContentDigest.sha256(bytes))
    }

    func verify(settings expected: CameraRawSettings, width: Int, height: Int, frame: Int? = nil) throws {
        guard settings.decoder == expected.decoder else {
            throw ContractError.unsupported("The RAW decoder changed. Develop the media again and review the result.")
        }
        guard settings == expected, self.width == width, self.height == height else {
            let position = frame.map { " at frame \($0)" } ?? ""
            throw ContractError.unsupported("RAW metadata or dimensions changed\(position). Develop each consistent shot separately.")
        }
    }

    func png() throws -> Data {
        try Task.checkCancellation()
        let context = CIContext()
        let developed: CIImage
        if recovery.enabled {
            guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
                throw ContractError.unsupported("The extended linear colour space is unavailable.")
            }
            // Process the same linear samples as the movie path, before
            // integer quantisation. Keep one mutable full-resolution buffer.
            let rowBytes = width * 4 * MemoryLayout<Float>.stride
            var buffer = Data(count: rowBytes * height)
            try buffer.withUnsafeMutableBytes { bytes in
                context.render(image, toBitmap: bytes.baseAddress!, rowBytes: rowBytes,
                               bounds: image.extent, format: .RGBAf, colorSpace: space)
                try recovery.apply(to: bytes.bindMemory(to: Float.self), domain: .rawLinear)
            }
            developed = CIImage(bitmapData: buffer, bytesPerRow: rowBytes, size: image.extent.size,
                                format: .RGBAf, colorSpace: space)
        } else {
            developed = image
        }
        try Task.checkCancellation()
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let png = context.pngRepresentation(of: developed, format: .RGBA16, colorSpace: srgb)
        else { throw ContractError.invalid("The Mac RAW decoder could not render a full-resolution image.") }
        return png
    }

    private static func validMatrix(_ m: [Double]) -> Bool {
        guard m.count == 9, m.allSatisfy(\.isFinite) else { return false }
        let determinant = m[0] * (m[4] * m[8] - m[5] * m[7])
            - m[1] * (m[3] * m[8] - m[5] * m[6])
            + m[2] * (m[3] * m[7] - m[4] * m[6])
        return determinant.isFinite && determinant != 0
    }
}
