import Foundation
import ThemeGradeContracts

/// A spatial adjustment applied after the global table, before local layers
/// and saved appearance locks. Zero gain leaves the corresponding band alone.
public struct LocalContrast: Codable, Equatable, Sendable {
    public var shadows: Double
    public var midtones: Double
    public var highlights: Double
    public var skinRetention: Double = 0
    public var protectedColour: SIMD3<Double>?
    public var tolerance: Double = 0.12

    public init(shadows: Double, midtones: Double, highlights: Double) {
        self.shadows = shadows
        self.midtones = midtones
        self.highlights = highlights
    }

    enum CodingKeys: String, CodingKey {
        case shadows, midtones, highlights, tolerance
        case skinRetention = "skin_retention"
        case protectedColour = "protected_colour"
    }

    func validate() throws {
        guard [shadows, midtones, highlights].allSatisfy({ (-0.65...0.85).contains($0) }),
              [skinRetention, tolerance].allSatisfy({ (0...1).contains($0) }),
              protectedColour.map({ [$0.x, $0.y, $0.z].allSatisfy { (0...1).contains($0) } }) ?? true else {
            throw ContractError.invalid("Choose valid local contrast gains and sRGB protection values.")
        }
    }

    /// Only aligned training tiles are eligible. Measure the difference left
    /// over after the colour transform, so a steeper tone curve alone does
    /// not cause a second increase in contrast.
    public static func estimate(matched: [CalibrationSample], lut: CubeLUT) throws -> Self? {
        try Task.checkCancellation()
        let table = CubeTable(size: lut.size, vertices: lut.vertices)
        var blocks = [SIMD2<Int>: TextureBlock]()
        for (index, sample) in matched.enumerated() {
            if index.isMultiple(of: 2048) { try Task.checkCancellation() }
            let a = sample.source, b = sample.target
            guard sample.x >= 0, sample.y >= 0,
                  [a.x, a.y, a.z, b.x, b.y, b.z].allSatisfy({ (0...1).contains($0) }) else { continue }
            let rgb = table.trilinear([Float(a.x), Float(a.y), Float(a.z)][...])
            let prediction = lightness(rgb[0], rgb[1], rgb[2])
            let target = lightness(b.x, b.y, b.z)
            guard (0.03...0.97).contains(prediction), (0.03...0.97).contains(target) else { continue }
            let key = SIMD2(sample.x / 8, sample.y / 8)
            blocks[key, default: TextureBlock()].add(prediction, target)
        }
        var bands = [[Double]](repeating: [], count: 3)
        for block in blocks.values {
            guard let gain = block.residualGain else { continue }
            bands[min(2, Int(block.mean * 3))].append(gain)
        }
        try Task.checkCancellation()
        guard bands.contains(where: { $0.count >= 16 }) else { return nil }
        // Each block has one vote. Unsupported bands contribute no gain of their own.
        // Adjacent controls overlap smoothly in the renderer.
        let gains = bands.map { values -> Double in
            guard values.count >= 16 else { return 0 }
            let median = values.sorted()[values.count / 2]
            return abs(median) < 0.035 ? 0 : min(0.70, max(-0.50, median))
        }
        return Self(shadows: gains[0], midtones: gains[1], highlights: gains[2])
    }

    private static func lightness(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return sqrt(0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b))
    }
}

private struct TextureBlock {
    var count = 0.0
    var a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
    var mean: Double { a / count }

    mutating func add(_ x: Double, _ y: Double) {
        count += 1
        a += x
        b += y
        aa += x * x
        ab += x * y
        bb += y * y
    }

    var residualGain: Double? {
        guard count >= 8 else { return nil }
        let p = aa - a * a / count, q = bb - b * b / count
        // Reject flat noise, strong boundaries and non-corresponding texture.
        guard p > 0.006 * 0.006 * count, p < 0.09 * 0.09 * count,
              q > 0.003 * 0.003 * count, q < 0.12 * 0.12 * count,
              ab - a * b / count > 0.65 * sqrt(p * q) else { return nil }
        return sqrt(q / p) - 1
    }
}
