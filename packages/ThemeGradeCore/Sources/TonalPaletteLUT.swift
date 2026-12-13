import Foundation
import ThemeGradeContracts

/// Transfers a look between unrelated compositions by matching tone ranks.
/// Each input is a separate, straight-alpha, display-encoded sRGB preview.
/// No pixel positions, scene registration or assumed subject classes are used.
public enum TonalPaletteLUT {
    public static func fit(
        source: [Float], width: Int, height: Int,
        reference: [Float], referenceWidth: Int, referenceHeight: Int
    ) throws -> Data? {
        try Task.checkCancellation()
        let current = try Distribution(source, width: width, height: height)
        let desired = try Distribution(reference, width: referenceWidth, height: referenceHeight)
        guard current.hasRange, desired.hasRange else { return nil }
        let controls = try transfer(from: current, to: desired)
        guard controls.count > 3 else { return nil }

        let edge = 33
        var vertices: [Float] = []
        vertices.reserveCapacity(edge * edge * edge * 3)
        for b in 0..<edge {
            try Task.checkCancellation()
            for g in 0..<edge {
                for r in 0..<edge {
                    let rgb = SIMD3(Double(r), Double(g), Double(b)) / Double(edge - 1)
                    let adjusted = apply(controls, to: rgb)
                    vertices.append(Float(adjusted.x))
                    vertices.append(Float(adjusted.y))
                    vertices.append(Float(adjusted.z))
                }
            }
        }
        let data = CubeTable(size: edge, vertices: vertices).serialized()
        try Task.checkCancellation()
        return data
    }

    // Rec.709 weights on encoded RGB give a display-referred luma coordinate.
    private static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private struct Distribution {
        // Two signed channel-difference histograms per luma bin. This keeps
        // analysis memory constant and makes the result independent of layout.
        var counts = [Int](repeating: 0, count: 256)
        var redGreen = [Int](repeating: 0, count: 256 * 511)
        var blueGreen = [Int](repeating: 0, count: 256 * 511)
        var opaque = 0

        init(_ pixels: [Float], width: Int, height: Int) throws {
            guard (1...1280).contains(width), (1...1280).contains(height),
                  pixels.count == width * height * 4 else {
                throw ContractError.invalid("Expected an RGBA preview up to 1280 pixels per edge.")
            }
            for i in stride(from: 0, to: pixels.count, by: 4) {
                if i.isMultiple(of: 65_536) { try Task.checkCancellation() }
                let r = Double(pixels[i]), g = Double(pixels[i + 1]), b = Double(pixels[i + 2])
                let alpha = pixels[i + 3]
                guard (0...1).contains(r), (0...1).contains(g), (0...1).contains(b), (0...1).contains(alpha) else {
                    throw ContractError.invalid("Expected finite sRGB and alpha values in the range 0 to 1.")
                }
                guard alpha >= 0.98 else { continue }
                let bin = Int((luma(r, g, b) * 255).rounded())
                let zero = bin * 511 + 255
                counts[bin] += 1
                redGreen[zero + Int(((r - g) * 255).rounded())] += 1
                blueGreen[zero + Int(((b - g) * 255).rounded())] += 1
                opaque += 1
            }
        }

        var hasRange: Bool {
            opaque >= 256 && counts.filter { $0 > 0 }.count >= 8 &&
                percentile(95) - percentile(5) >= 24
        }

        func percentile(_ percent: Int) -> Int {
            Self.rank(counts, count: opaque, percent: percent)
        }

        static func rank(_ bins: [Int], count: Int, percent: Int) -> Int {
            var remaining = (count - 1) * percent / 100
            for (i, frequency) in bins.enumerated() {
                remaining -= frequency
                if remaining < 0 { return i }
            }
            return bins.count - 1
        }

        // Medians reject sparse titles and extreme colour swatches. Measuring
        // spread within each band avoids confusing split toning with saturation.
        func band(around bin: Int) -> (centre: SIMD2<Double>, spread: Double) {
            let range = max(0, bin - 11)...min(255, bin + 11)
            let count = counts[range].reduce(0, +)
            func statistics(_ histogram: [Int]) -> (Double, Double) {
                var bins = [Int](repeating: 0, count: 511)
                for row in range where counts[row] > 0 {
                    for index in bins.indices { bins[index] += histogram[row * 511 + index] }
                }
                let median = Self.rank(bins, count: count, percent: 50) - 255
                let iqr = Self.rank(bins, count: count, percent: 75) - Self.rank(bins, count: count, percent: 25)
                return (Double(median) / 255, Double(iqr) / 255)
            }
            let (r, rs) = statistics(redGreen)
            let (b, bs) = statistics(blueGreen)
            return (SIMD2(r, b), hypot(rs, bs))
        }
    }

    private struct Control {
        let x: Double
        let y: Double
        let centre: SIMD2<Double>
        let offset: SIMD2<Double>
        let gain: Double
        let radius: Double

        static func endpoint(_ x: Double) -> Self {
            .init(x: x, y: x, centre: .zero, offset: .zero, gain: 1, radius: 0.2)
        }
    }

    private static func transfer(from source: Distribution, to target: Distribution) throws -> [Control] {
        var controls: [Control] = [.endpoint(0)]
        for percentile in stride(from: 4, through: 96, by: 4) {
            try Task.checkCancellation()
            let low = source.percentile(percentile)
            let high = target.percentile(percentile)
            let x = Double(low) / 255, previous = controls[controls.count - 1]
            // Spacing and slope bounds limit noise amplification and protect
            // texture even when the two scenes have very different exposure.
            let dx = x - previous.x
            guard dx >= 0.035, x <= 0.965 else { continue }
            let floor = max(x - 0.21, previous.y + 0.30 * dx, 1 - 2.25 * (1 - x))
            let ceiling = min(x + 0.21, previous.y + 2.25 * dx, 1 - 0.30 * (1 - x))
            let y = max(floor, min(ceiling, Double(high) / 255))
            let a = source.band(around: low), b = target.band(around: high)
            let delta = b.centre - a.centre
            let offset = delta * (0.21 / max(0.21, hypot(delta.x, delta.y)))
            let gain = min(1.30, max(0.72, (0.08 + b.spread) / (0.08 + a.spread)))
            controls.append(.init(x: x, y: y, centre: a.centre, offset: offset,
                                  gain: gain, radius: min(0.34, 0.14 + a.spread)))
        }
        controls.append(.endpoint(1))
        return controls
    }

    private static func apply(_ controls: [Control], to rgb: SIMD3<Double>) -> SIMD3<Double> {
        let x = luma(rgb.x, rgb.y, rgb.z)
        var upper = 1
        while upper < controls.count - 1 && controls[upper].x < x { upper += 1 }
        let a = controls[upper - 1], b = controls[upper]
        let t = (x - a.x) / (b.x - a.x)
        let y = a.y + (b.y - a.y) * t
        let centre = a.centre + (b.centre - a.centre) * t
        let offset = a.offset + (b.offset - a.offset) * t
        let gain = a.gain + (b.gain - a.gain) * t
        let radius = a.radius + (b.radius - a.radius) * t
        let chroma = SIMD2(rgb.x - rgb.y, rgb.z - rgb.y)
        let distance = chroma - centre
        // Reduce the cast on unusual, saturated colours that the median did
        // not describe. A shared gain retains the direction of hue deviations.
        let weight = 1 / (1 + (distance * distance).sum() / (radius * radius))
        let mapped = chroma + (offset + distance * (gain - 1)) * weight
        let green = -luma(mapped.x, 0, mapped.y)
        let residual = SIMD3(green + mapped.x, green, green + mapped.y)
        // Compress along the hue ray until all channels fit. Independent
        // clipping would change hue and collapse the highlight gradient.
        var factor = 1.0
        if residual.max() > 1 - y { factor = (1 - y) / residual.max() }
        if residual.min() < -y { factor = min(factor, -y / residual.min()) }
        let out = residual * factor + SIMD3(repeating: y)
        return SIMD3(min(1, max(0, out.x)), min(1, max(0, out.y)), min(1, max(0, out.z)))
    }
}
