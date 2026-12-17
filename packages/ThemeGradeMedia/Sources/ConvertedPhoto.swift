import Foundation
import ThemeGradeContracts

/// A photo that isn't plain sRGB, such as one from a phone or a camera RAW file, turned into sRGB when it is opened (N23).
/// The library keeps only the original and a checksum of the converted pixels.
public struct ConvertedPhoto: Sendable {
    /// Upright, as the photo is shown.
    public let width: Int
    public let height: Int
    public let orientation: Int
    public let sourceDigest: String
    /// What the file was, and what was done with it, in words.
    public let input: String
    public let treatment: String
    /// Identifies every pixel in 16-bit steps. If macOS ever converts the photo differently, this changes.
    public let pixelsSHA256: String
    private let codes: [UInt16]
    private let isOpaque: Bool

    init(_ photo: StillImage, input: String, treatment: String) throws {
        (width, height, orientation, sourceDigest) = (photo.width, photo.height, photo.orientation, photo.sourceDigest)
        (self.input, self.treatment) = (input, treatment)
        let rows = height, length = width * 4
        let sound = UnsafeMutablePointer<Bool>.allocate(capacity: rows)
        defer { sound.deallocate() }
        codes = photo.rgba.withUnsafeBufferPointer { source in
            [UInt16](unsafeUninitializedCapacity: rows * length) { output, count in
                nonisolated(unsafe) let from = source.baseAddress!, to = output.baseAddress!, sound = sound
                DispatchQueue.concurrentPerform(iterations: rows) { y in
                    var highest: Float = 0, opaque = true
                    for index in y * length..<(y + 1) * length {
                        let value = from[index]
                        highest = max(highest, abs(value))
                        to[index] = UInt16(floor(max(0, min(1, Double(value))) * 65535 + 0.5))
                        if index % 4 == 3, to[index] != 65535 { opaque = false }
                    }
                    (sound + y).initialize(to: highest.isFinite && opaque)
                }
                count = rows * length
            }
        }
        if (0..<rows).allSatisfy({ sound[$0] }) {
            isOpaque = true
        } else {
            guard photo.rgba.allSatisfy(\.isFinite) else { throw StillMediaError.decodeFailed }
            isOpaque = false
        }
        var facts = Data("\(width) \(height)\n".utf8)
        codes.withUnsafeBytes { facts.append(contentsOf: $0) }
        pixelsSHA256 = ContentDigest.sha256(facts)
    }

    /// The photo at full size. `digest` names it when the library knows it by another file.
    public func image(named digest: String? = nil) throws -> StillImage {
        let pixels: [Float]
        if isOpaque {
            let values = PixelLevels.converted.values
            pixels = codes.map { values[Int($0)] }
        } else {
            // See-through edges are rounded once more by the file format, as they were when the copy was stored.
            pixels = try StillMedia.open(encoded()).rgba
        }
        return StillImage(width: width, height: height, orientation: orientation, sourceDigest: digest ?? sourceDigest,
                          profileWasDeclared: false, rgba: pixels)
    }

    /// The same colours at screen size.
    public func preview(maxEdge: Int = 1280, named digest: String? = nil) throws -> StillImage {
        guard isOpaque else { return try image(named: digest).preview(maxEdge: maxEdge) }
        let small = codes.withUnsafeBufferPointer { StillMedia.shrink($0.baseAddress!, width: width, height: height, maxEdge: maxEdge, levels: .converted) }
        return StillImage(width: small.width, height: small.height, orientation: orientation, sourceDigest: digest ?? sourceDigest,
                          profileWasDeclared: false, rgba: small.rgba)
    }

    /// The 16-bit PNG that earlier versions of ThemeGrade stored for such a photo.
    public func encoded() throws -> Data {
        try StillMedia.encode(codes.map { Float($0) / 65535 }, width: width, height: height, preset: .png)
    }
}

extension StillMedia {
    /// Converts a photo that isn't plain sRGB. Nil means the file can be read as it is.
    public static func convert(_ bytes: Data, declareSRGB: Bool = false, fileExtension: String? = nil) throws -> ConvertedPhoto? {
        guard let found = try phoneRendition(bytes, declareSRGB: declareSRGB, fileExtension: fileExtension) else { return nil }
        try Task.checkCancellation()
        return try ConvertedPhoto(found.photo, input: found.input, treatment: found.treatment)
    }
}
