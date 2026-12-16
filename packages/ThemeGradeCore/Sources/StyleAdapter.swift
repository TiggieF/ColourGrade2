import Foundation
import simd

/// Moves a photo part of the way toward the picture a style was learned from (N17).
///
/// A ridge regression over 17 measurements and their squares. It was trained on made-up starts of
/// photos that ship with macOS, and it holds back moves no larger than its usual error on places it
/// had not seen. See `docs/next-stage-plans.md`, N17, for how well it does.
public enum StyleAdapter {
    public static let version = "style-adapter-1"

    /// How a picture starts: brightness levels, range and colourfulness.
    public struct Measurement: Codable, Equatable, Sendable {
        public let values: [Double]

        public init(values: [Double]) throws {
            guard values.count == StyleAdapter.mean.count, values.allSatisfy({ $0.isFinite && abs($0) < 1000 }) else {
                throw StyleLearningError.unusable("The style's starting point is damaged.")
            }
            self.values = values
        }

        public init(from decoder: Decoder) throws {
            try self.init(values: decoder.singleValueContainer().decode([Double].self))
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(values)
        }
    }

    /// Ordinary slider moves: added exposure, and factors for contrast and saturation.
    public struct Move: Equatable, Sendable {
        public let exposureEV: Double
        public let contrast: Double
        public let saturation: Double
        public static let none = Move(exposureEV: 0, contrast: 1, saturation: 1)

        public init(exposureEV: Double, contrast: Double, saturation: Double) {
            self.exposureEV = exposureEV
            self.contrast = contrast
            self.saturation = saturation
        }
    }

    /// Measures opaque encoded-sRGB pixels. Returns nil when too little of the picture is opaque.
    public static func measure(_ rgba: [Float], width: Int, height: Int) throws -> Measurement? {
        let small = try StylePixels(rgba, width: width, height: height).reduced(longEdge: 64)
        var luma: [Double] = [], chroma: [Double] = [], low: [Double] = [], high: [Double] = [], spread: [Double] = []
        for i in small.colours.indices where small.opaque[i] {
            let rgb = small.colours[i]
            let light = StylePixels.linear(rgb)
            let y = simd_dot(light, StylePixels.luma)
            luma.append(y)
            chroma.append(simd_length(light - SIMD3(repeating: y)) / max(y, 0.002))
            low.append(rgb.min())
            high.append(rgb.max())
            spread.append((rgb.max() - rgb.min()) / max(rgb.max(), 0.02))
        }
        guard luma.count >= 64 else { return nil }
        luma.sort(); chroma.sort(); low.sort(); high.sort(); spread.sort()
        func stops(_ y: Double) -> Double { log2(max(y, 1.0 / 512)) }
        let levels = [0.02, 0.1, 0.25, 0.5, 0.75, 0.9, 0.98].map { stops(quantile(luma, $0)) }
        let range = [quantile(low, 0.01), quantile(high, 0.99), quantile(low, 0.1)]
        let colour = [0.5, 0.9, 0.98].map { quantile(spread, $0) } + [0.5, 0.9, 0.98].map { log(quantile(chroma, $0) + 0.03) }
        let values = luma.map(stops), average = values.reduce(0, +) / Double(values.count)
        let deviation = (values.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Double(values.count)).squareRoot()
        return try Measurement(values: levels + range + colour + [deviation])
    }

    /// The move that takes a photo toward the style's own starting point.
    public static func move(from photo: Measurement, to style: Measurement) -> Move {
        func features(_ m: Measurement) -> [Double] {
            let z = zip(m.values, zip(mean, scale)).map { ($0 - $1.0) / $1.1 }
            return z + z.map { $0 * $0 }
        }
        let difference = zip(features(style), features(photo)).map { $0 - $1 }
        let raw = weights.map { zip($0, difference).reduce(0) { $0 + $1.0 * $1.1 } }
        // Hold back all three moves together when they are no larger than the usual error.
        let evidence = zip(raw, usualError).reduce(0) { $0 + ($1.0 / $1.1) * ($1.0 / $1.1) }
        let kept = evidence / (evidence + gate * gate)
        let moves = zip(raw, limits).map { min($1, max(-$1, $0 * kept)) }
        return Move(exposureEV: moves[0], contrast: exp(moves[1]), saturation: exp(moves[2]))
    }

    private static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        let position = q * Double(sorted.count - 1), low = Int(position), high = min(low + 1, sorted.count - 1)
        return sorted[low] + (position - Double(low)) * (sorted[high] - sorted[low])
    }

    // Trained numbers. Exposure in stops; contrast and saturation as natural logarithms.
    static let mean: [Double] = [
        -5.96897, -5.33454, -4.57208, -3.38145, -2.18783, -1.55049,
        -1.09532, 0.120516, 0.809088, 0.173131, 0.244158, 0.425477,
        0.507191, -1.0264, -0.380271, -0.138227, 1.44154
    ]
    static let scale: [Double] = [
        2.05111, 2.09791, 1.97835, 1.59686, 1.22427, 1.01404,
        0.794441, 0.108737, 0.139818, 0.134801, 0.202352, 0.258348,
        0.267025, 0.831534, 0.786405, 0.742749, 0.717299
    ]
    static let usualError: [Double] = [0.378149, 0.185666, 0.342148]
    static let limits: [Double] = [1, 0.5, 1.2]
    static let gate = 1.0
    static let weights: [[Double]] = [
        [
            0.016709, -0.000383, -0.004233, 0.000603, 0.004139, 0.004435,
            0.012661, 0.029327, 0.031092, 0.004172, 0.002176, -0.012149,
            -0.030439, 0.008248, -0.002124, -0.01739, -2.5e-05, -0.012557,
            -0.010688, -0.008466, -0.0101, 0.003594, 0.009443, 0.002744,
            0.016369, 0.010383, 0.006502, 0.000269, -0.002227, 0.016277,
            0.006719, 0.002929, 0.007644, 0.002546
        ],
        [
            -0.013557, 0.000721, 0.004897, 0.004848, 0.002661, 0.009877,
            0.025538, -0.022563, 0.033353, -0.003996, 0.003926, 0.019606,
            0.02996, 0.003085, 0.015046, 0.021543, 0.008126, 0.002761,
            0.002716, 0.000645, 0.011873, 0.010114, 0.00643, 0.002925,
            -0.009626, 0.008668, 0.00315, -0.003528, -0.00075, -0.011555,
            -0.005736, -0.001674, -0.002745, 0.003177
        ],
        [
            -0.015834, 0.008121, 0.011116, 0.006594, 0.007116, 0.019443,
            0.039912, -0.041954, 0.057077, -0.006821, 0.008721, 0.046819,
            0.076947, 0.010116, 0.03589, 0.056811, 0.008454, 0.004348,
            0.002113, 0.002082, 0.018666, 0.017828, 0.007932, 0.002812,
            -0.02126, 0.005967, -0.003542, -0.0035, 0.000451, -0.027021,
            -0.01188, -0.008101, -0.019545, 0.006478
        ]
    ]
}
