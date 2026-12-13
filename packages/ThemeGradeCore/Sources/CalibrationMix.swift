import Foundation
import simd
import ThemeGradeContracts

/// Controls act on the colour at the LUT input. A saved region lock is composited
/// separately by the renderer, after the LUT and local layers.
public struct CalibrationMix: Sendable, Equatable {
    public struct Guide: Sendable, Equatable {
        public var from: SIMD3<Double>
        public var to: SIMD3<Double>

        public init(from: SIMD3<Double>, to: SIMD3<Double>) {
            self.from = from
            self.to = to
        }
    }

    public static let maximumGuideCount = 4
    public var guides: [Guide] = []

    /// Compatibility with the original one-pair control.
    public var guide: Guide? {
        get { guides.first }
        set {
            if let newValue {
                if guides.isEmpty { guides.append(newValue) }
                else { guides[0] = newValue }
            } else if !guides.isEmpty {
                guides.removeFirst()
            }
        }
    }

    public var colour = 1.0
    public var tone = 1.0
    public var skinRetention = 0.0
    public var protectedColour: SIMD3<Double>?
    public var tolerance = 0.12

    public init() {}

    public func applying(to cube: CubeLUT) throws -> CubeLUT {
        try Task.checkCancellation()
        guard guides.count <= Self.maximumGuideCount else {
            throw ContractError.invalid("Use up to four colour guides.")
        }
        guard [colour, tone, skinRetention, tolerance].allSatisfy({ (0...1).contains($0) }),
              protectedColour.map(Self.valid) ?? true,
              guides.allSatisfy({ Self.valid($0.from) && Self.valid($0.to) }) else {
            throw ContractError.invalid("Choose valid sRGB colour and calibration amounts.")
        }
        if colour == 1 && tone == 1 && skinRetention == 0 && protectedColour == nil && guides.isEmpty {
            return cube
        }
        let radius = sqrt(3) / Double(cube.size - 1)
        let offsets = try guideOffsets(cube, radius: radius)
        var output = cube.vertices
        let size = cube.size
        let weights = SIMD3<Double>(0.2126, 0.7152, 0.0722)
        for k in 0..<(size * size * size) {
            if k.isMultiple(of: 2048) { try Task.checkCancellation() }
            let rgb = SIMD3(Double(k % size), Double(k / size % size), Double(k / (size * size))) / Double(size - 1)
            let i = k * 3
            let fitted = SIMD3(Double(output[i]), Double(output[i + 1]), Double(output[i + 2]))
            let delta = fitted - rgb + Self.correction(at: rgb, offsets: offsets)
            let luma = simd_dot(delta, weights)
            var shift = colour * delta + SIMD3(repeating: (tone - colour) * luma)
            var retain = skinRetention > 0 ? skinRetention * Self.skinWeight(rgb) : 0
            if let protectedColour {
                let distance = simd_distance(rgb, protectedColour)
                // Cover all eight corners of the cell containing the swatch.
                let core = max(radius, tolerance / 2)
                retain = max(retain, 1 - Self.smooth(core, core + max(tolerance, 0.04), distance))
            }
            // Keep the requested hue direction near the gamut boundary.
            var amount = 1 - retain
            for c in 0..<3 {
                if shift[c] > 0 { amount = min(amount, (1 - rgb[c]) / shift[c]) }
                if shift[c] < 0 { amount = min(amount, -rgb[c] / shift[c]) }
            }
            shift *= amount
            let value = simd_clamp(rgb + shift, .zero, SIMD3(repeating: 1))
            for c in 0..<3 { output[i + c] = Float(value[c]) }
        }
        return try CubeLUT.make(CubeTable(size: size, vertices: output), localContrast: cube.localContrast)
    }

    private typealias RGB = SIMD3<Double>
    private typealias Offset = (from: RGB, change: RGB, radius: Double)

    private static func valid(_ rgb: RGB) -> Bool {
        (0...1).contains(rgb.x) && (0...1).contains(rgb.y) && (0...1).contains(rgb.z)
    }

    private func guideOffsets(_ cube: CubeLUT, radius: Double) throws -> [Offset] {
        // Canonical ordering keeps the saved vertices identical when pairs are reordered.
        let ordered = guides.sorted { lhs, rhs in
            let a = lhs.from, b = rhs.from
            if a.x != b.x { return a.x < b.x }
            if a.y != b.y { return a.y < b.y }
            return a.z < b.z
        }
        let table = CubeTable(size: cube.size, vertices: cube.vertices)
        var result = [Offset]()
        for (index, pair) in ordered.enumerated() {
            if index > 0 && pair == ordered[index - 1] { continue }
            var support = radius
            for other in ordered where other != pair {
                let separation = simd_distance(other.from, pair.from)
                // Two swatches sharing LUT vertices cannot represent a sharp material
                // boundary. Allow modest local contrast, reject conflicting targets.
                if separation < 2 * radius && simd_distance(other.to, pair.to) > 2 * separation {
                    throw ContractError.invalid("Similar source colours have conflicting targets. Use a region to separate them.")
                }
                // Leave a transition band between adjacent, compatible constraints.
                support = min(support, separation * 0.45)
            }
            let sample = [Float(pair.from.x), Float(pair.from.y), Float(pair.from.z)]
            let predicted = table.trilinear(sample[...])
            result.append((pair.from, pair.to - RGB(predicted[0], predicted[1], predicted[2]), support))
        }
        return result
    }

    /// Normalised weights keep overlapping guides from adding the same shift twice.
    /// Each isolated swatch owns its eight interpolation vertices. For adjacent
    /// swatches, the reduced core radii ensure at most one owns a given vertex.
    private static func correction(at rgb: RGB, offsets: [Offset]) -> RGB {
        var shift = RGB.zero
        var weight = 1.0
        for offset in offsets {
            let d = simd_distance(rgb, offset.from)
            if d <= offset.radius { return offset.change }
            if d < 0.30 {
                let t = max(1e-12, smooth(offset.radius, 0.30, d))
                let influence = (1 - t) / t
                shift += influence * offset.change
                weight += influence
            }
        }
        return shift / weight
    }

    private static func smooth(_ a: Double, _ b: Double, _ value: Double) -> Double {
        let t = min(1, max(0, (value - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// A broad, luminance-independent warm hue band. It also affects similar
    /// non-skin colours, so use an explicit appearance lock for a particular face.
    private static func skinWeight(_ rgb: SIMD3<Double>) -> Double {
        let spread = rgb.x - rgb.z
        guard spread > 0 else { return 0 }
        let hue = (rgb.y - rgb.z) / spread
        let saturation = spread / rgb.x
        let warmth = smooth(-0.17, 0.16, hue) * (1 - smooth(0.59, 0.94, hue))
        return warmth * smooth(0.025, 0.15, saturation) * (1 - smooth(0.75, 0.98, saturation))
    }
}
