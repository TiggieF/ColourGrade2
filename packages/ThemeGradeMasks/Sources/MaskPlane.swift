import Foundation
import ThemeGradeContracts

public enum MaskRasterError: Error, Equatable, Sendable {
    case invalidDimensions
    case invalidPlaneLength
    case invalidSampleIndex
    case invalidShape
    case invalidFeatherRadius
    case invalidOpacity
    case resourceLimit
}

public struct MaskRasterSize: Equatable, Sendable {
    public static let maximumDimension = 512

    public let width: Int
    public let height: Int
    var count: Int { width * height }

    public init(width: Int, height: Int) throws {
        guard (1...Self.maximumDimension).contains(width),
              (1...Self.maximumDimension).contains(height) else {
            throw MaskRasterError.invalidDimensions
        }
        self.width = width
        self.height = height
    }

    /// Computes the baseline raster from the already oriented source dimensions.
    public init(orientedSourceWidth width: Int, orientedSourceHeight height: Int) throws {
        guard width > 0, height > 0 else { throw MaskRasterError.invalidDimensions }
        let longest = max(width, height)
        let limit = Self.maximumDimension
        if longest <= limit {
            try self.init(width: width, height: height)
            return
        }

        let denominator = UInt(longest)
        let numerator = UInt(min(width, height)).multipliedFullWidth(by: UInt(limit))
        let (quotient, remainder) = denominator.dividingFullWidth(numerator)
        // Compare twice the remainder with the denominator without doubling a large integer.
        let roundsUp = remainder >= denominator - remainder
        let shorter = max(1, Int(quotient) + (roundsUp ? 1 : 0))
        try self.init(width: width >= height ? limit : shorter, height: height >= width ? limit : shorter)
    }
}

/// A scalar plane in top-left row-major order.
public struct MaskPlane: Equatable, Sendable {
    public let size: MaskRasterSize
    let samples: [UInt16]

    public init(size: MaskRasterSize, samples: [UInt16]) throws {
        guard samples.count == size.count else { throw MaskRasterError.invalidPlaneLength }
        self.size = size
        self.samples = samples
    }

    public init(size: MaskRasterSize, littleEndianBytes: Data) throws {
        guard littleEndianBytes.count == size.count * 2 else { throw MaskRasterError.invalidPlaneLength }
        self.size = size
        self.samples = littleEndianBytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var decoded: [UInt16] = []
            decoded.reserveCapacity(size.count)
            for offset in stride(from: 0, to: raw.count, by: 2) {
                decoded.append(UInt16(raw[offset]) | (UInt16(raw[offset + 1]) << 8))
            }
            return decoded
        }
    }

    public var littleEndianBytes: Data {
        samples.map(\.littleEndian).withUnsafeBytes { Data($0) }
    }

    public var sha256: String {
        ContentDigest.sha256(littleEndianBytes)
    }

    /// Averages a larger picture of coverage values from 0 to 1 down to mask size.
    public static func averaging(width: Int, height: Int, to size: MaskRasterSize,
                                 value: (_ x: Int, _ y: Int) -> Double) throws -> MaskPlane {
        guard width > 0, height > 0 else { throw MaskRasterError.invalidDimensions }
        var samples = [UInt16](repeating: 0, count: size.count)
        for row in 0..<size.height {
            let top = row * height / size.height, bottom = max(top + 1, (row + 1) * height / size.height)
            for column in 0..<size.width {
                let left = column * width / size.width, right = max(left + 1, (column + 1) * width / size.width)
                var sum = 0.0
                for y in top..<bottom { for x in left..<right { sum += value(x, y) } }
                let mean = sum / Double((bottom - top) * (right - left))
                samples[row * size.width + column] = UInt16((min(1, max(0, mean.isFinite ? mean : 0)) * 65535).rounded())
            }
        }
        return try MaskPlane(size: size, samples: samples)
    }

    /// The stronger of two coverages everywhere.
    public func union(_ other: MaskPlane) throws -> MaskPlane {
        guard other.size == size else { throw MaskRasterError.invalidPlaneLength }
        return try MaskPlane(size: size, samples: zip(samples, other.samples).map(max))
    }

    /// Removes the coverage wherever another plane has any, and one sample further, so interpolation never blends them.
    public func leavingOut(_ other: MaskPlane) throws -> MaskPlane {
        guard other.size == size else { throw MaskRasterError.invalidPlaneLength }
        var kept = samples
        let w = size.width, h = size.height
        for row in 0..<h {
            for column in 0..<w where other.samples[row * w + column] != 0 {
                for y in max(0, row - 1)...min(h - 1, row + 1) {
                    for x in max(0, column - 1)...min(w - 1, column + 1) { kept[y * w + x] = 0 }
                }
            }
        }
        return try MaskPlane(size: size, samples: kept)
    }

    /// True when interpolated coverage of the two planes meets anywhere.
    public func touches(_ other: MaskPlane) throws -> Bool { try leavingOut(other) != self }

    /// The share of the picture that is covered, from 0 to 1.
    public var share: Double { samples.reduce(0.0) { $0 + Double($1) } / (65535 * Double(size.count)) }

    /// The centre of the covered part, or nil when nothing is covered.
    public var centre: MaskPoint? {
        var x = 0.0, y = 0.0, mass = 0.0
        for (i, sample) in samples.enumerated() where sample != 0 {
            let weight = Double(sample)
            x += weight * (Double(i % size.width) + 0.5)
            y += weight * (Double(i / size.width) + 0.5)
            mass += weight
        }
        return mass > 0 ? MaskPoint(x: x / mass / Double(size.width), y: y / mass / Double(size.height)) : nil
    }

    /// Inside the closed source extent, bilinear interpolation repeats edge texels.
    public func coverage(at point: MaskPoint) -> Double {
        guard point.isOnSource else { return 0 }

        let x = point.x * Double(size.width) - 0.5
        let y = point.y * Double(size.height) - 0.5
        let left = Int(x.rounded(.down))
        let top = Int(y.rounded(.down))
        let tx = x - Double(left)
        let ty = y - Double(top)
        let x0 = min(max(left, 0), size.width - 1)
        let x1 = min(max(left + 1, 0), size.width - 1)
        let y0 = min(max(top, 0), size.height - 1)
        let y1 = min(max(top + 1, 0), size.height - 1)

        let topLeft = Double(samples[y0 * size.width + x0])
        let topRight = Double(samples[y0 * size.width + x1])
        let bottomLeft = Double(samples[y1 * size.width + x0])
        let bottomRight = Double(samples[y1 * size.width + x1])
        let a = topLeft + (topRight - topLeft) * tx
        let b = bottomLeft + (bottomRight - bottomLeft) * tx
        return (a + (b - a) * ty) / Double(UInt16.max)
    }

    /// Blends the provided working-linear RGB adjustment, preserving the source alpha bit-for-bit.
    public func applyingLocalAdjustment(to pixel: SIMD4<Float>, adjustedRGB: SIMD3<Float>, opacity: Double,
                                        at point: MaskPoint) throws -> SIMD4<Float> {
        guard (0...1).contains(opacity) else { throw MaskRasterError.invalidOpacity }
        let weight = coverage(at: point) * opacity
        if weight == 0 { return pixel }
        if weight == 1 { return SIMD4(adjustedRGB.x, adjustedRGB.y, adjustedRGB.z, pixel.w) }

        let current = SIMD3(Double(pixel.x), Double(pixel.y), Double(pixel.z))
        let adjusted = SIMD3(Double(adjustedRGB.x), Double(adjustedRGB.y), Double(adjustedRGB.z))
        let result = current * (1 - weight) + adjusted * weight
        return SIMD4(Float(result.x), Float(result.y), Float(result.z), pixel.w)
    }
}
