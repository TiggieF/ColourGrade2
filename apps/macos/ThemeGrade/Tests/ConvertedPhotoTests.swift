import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import ThemeGradeContracts
import UniformTypeIdentifiers
@testable import ThemeGrade
@testable import ThemeGradeMedia

/// Photos that are converted when they are opened have to give exactly what the stored 16-bit copy gave (N23-T05).
struct ConvertedPhotoTests {
    /// Every colour differs, so a single wrong rounding shows.
    static func picture(_ type: UTType, width: Int, height: Int, space: CFString = CGColorSpace.displayP3, depth: Int = 8,
                        clear: Bool = false, orientation: Int = 6) throws -> Data {
        var random = SystemRandomNumberGenerator()
        let space = try #require(CGColorSpace(name: space)), limit = depth == 16 ? 65535.0 : 255.0
        var bytes = Data(count: width * height * depth / 2)
        bytes.withUnsafeMutableBytes { raw in
            func put(_ index: Int, _ value: Double) {
                let code = UInt16(max(0, min(1, value)) * limit)
                if depth == 16 { raw.bindMemory(to: UInt16.self)[index] = code } else { raw[index] = UInt8(code) }
            }
            for y in 0..<height {
                for x in 0..<width {
                    let alpha = clear ? Double((x * 7 + y * 3) % 256) / 255 : 1, start = (y * width + x) * 4
                    let noise = Double(random.next() % 1000) / 10_000
                    put(start, alpha * (Double(x) / Double(width) + noise))
                    put(start + 1, alpha * (Double(y) / Double(height) - noise))
                    put(start + 2, alpha * (Double((x + y) % 512) / 512))
                    put(start + 3, alpha)
                }
            }
        }
        let order = depth == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0
        let alpha = clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let provider = try #require(CGDataProvider(data: bytes as CFData))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: depth, bitsPerPixel: depth * 4, bytesPerRow: width * depth / 2, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: order | alpha.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent))
        let file = NSMutableData()
        let writer = try #require(CGImageDestinationCreateWithData(file, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: orientation,
                                                   kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        try #require(CGImageDestinationFinalize(writer))
        return file as Data
    }

    private func check(_ name: String, _ file: Data, fileExtension: String? = nil) throws {
        let before = try #require(try StillMedia.phoneRendition(file, declareSRGB: true, fileExtension: fileExtension))
        let png = try StillMedia.encode(before.photo.rgba, width: before.photo.width, height: before.photo.height, preset: .png)
        let stored = try StillMedia.open(png)
        let now = try #require(try StillMedia.convert(file, declareSRGB: true, fileExtension: fileExtension))
        let image = try now.image()
        #expect(image.width == stored.width && image.height == stored.height, "\(name)")
        #expect(image.sourceDigest == ContentDigest.sha256(file), "\(name)")
        #expect(image.floatData == stored.floatData, "\(name): the full picture")
        #expect(try now.preview(maxEdge: 200).floatData == stored.preview(maxEdge: 200).floatData, "\(name): the small picture")
        #expect(try now.encoded() == png, "\(name): the copy earlier versions stored")
        for _ in 0..<3 {
            #expect(try StillMedia.convert(file, declareSRGB: true, fileExtension: fileExtension)?.pixelsSHA256 == now.pixelsSHA256, "\(name): again")
        }
    }

    @Test func convertingOnOpeningGivesWhatTheStoredCopyGave() throws {
        try check("16-bit Display P3 PNG", Self.picture(.png, width: 700, height: 400, depth: 16))
        try check("Display P3 JPEG", Self.picture(.jpeg, width: 701, height: 399))
        try check("Display P3 HEIC", Self.picture(.heic, width: 1024, height: 768))
        try check("ProPhoto TIFF", Self.picture(.tiff, width: 500, height: 300, space: CGColorSpace.rommrgb, depth: 16, orientation: 1))
        try check("See-through P3 PNG", Self.picture(.png, width: 300, height: 260, clear: true))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try check("Camera RAW", Data(contentsOf: CameraTestFixtures.make(in: folder).dng), fileExtension: "dng")
    }

    @Test func anOrdinaryPhotoIsLeftAsItIs() throws {
        #expect(try StillMedia.convert(Self.picture(.jpeg, width: 64, height: 48, space: CGColorSpace.sRGB)) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_TIMES"] != nil))
    func opensAPhonePhotoQuickly() throws {
        let file = try Self.picture(.heic, width: 4032, height: 3024)
        let png = try #require(try StillMedia.convert(file)).encoded()
        print("N23 sizes: HEIC \(file.count), stored copy \(png.count)")
        for _ in 0..<3 {
            var start = Date()
            _ = try StillMedia.openPreview(png)
            let before = Date().timeIntervalSince(start)
            start = Date()
            let found = try #require(try StillMedia.convert(file))
            let converted = Date().timeIntervalSince(start)
            _ = try found.preview()
            print("N23 opening 12 MP: stored copy \(before) s, from the original \(Date().timeIntervalSince(start)) s (converting \(converted) s)")
        }
    }
}
