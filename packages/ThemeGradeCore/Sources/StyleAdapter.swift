import Foundation
import simd

/// Moves a photo part of the way toward the picture a style was learned from (N17).
///
/// A ridge regression over 17 measurements and their squares. It was trained on made-up starts of 57
/// photos that ship with macOS, and it holds back moves no larger than its usual error on kinds of scene
/// it had not seen. See `docs/next-stage-plans.md`, N17, for how well it does.
public enum StyleAdapter {
    /// Names the 17 measurements, which are saved with every style. The trained numbers may change without it.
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

    /// Ordinary slider moves: added exposure, factors for contrast and saturation, and how the curve moves the darks.
    public struct Move: Equatable, Sendable {
        public let exposureEV: Double
        public let contrast: Double
        public let saturation: Double
        /// Where black goes on the curve: raised above 0 for a style learned from a faded picture, or taken back out.
        public let black: Double
        /// A further lift of the darks, so a style with steep shadows doesn't turn them black.
        public var lift = 0.0
        public static let none = Move(exposureEV: 0, contrast: 1, saturation: 1, black: 0)

        public init(exposureEV: Double, contrast: Double, saturation: Double, black: Double) {
            self.exposureEV = exposureEV
            self.contrast = contrast
            self.saturation = saturation
            self.black = black
        }

        /// The photo's own curve with this move on top of it.
        public func curve(from curve: [Double]) -> [Double] {
            curve.map { y in
                let moved = black >= 0 ? black + (1 - black) * y : max(0, (y + black) / (1 + black))
                return min(1, max(0, moved + lift * (1 - moved)))
            }
        }
    }

    /// A style may turn this share of what the photo shows to black, and no more.
    public static let blackShare = 0.02
    /// The most the darks may be lifted, as a distance on the curve.
    public static let mostLift = 0.35

    /// How far the darks may be lifted for a style. 0 when the photo's darks already sit where the style's own
    /// picture had them, so a photo like that one is left alone.
    public static func liftLimit(for photo: Measurement, style: Measurement) -> Double {
        func level(_ stops: Double) -> Double { StylePixels.encoded(SIMD3(repeating: exp2(stops))).x }
        let gap = max(level(style.values[0]) - level(photo.values[0]), level(style.values[1]) - level(photo.values[1]))
        return min(mostLift, max(0, 4 * gap))
    }

    /// The share of visible pixels that are black once graded. Both pictures are encoded sRGB, RGBA and the same size.
    public static func blackened(from photo: [Float], to graded: [Float]) -> Double {
        func luma(_ rgba: [Float], _ i: Int) -> Double {
            simd_dot(StylePixels.linear(SIMD3(Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2]))), StylePixels.luma)
        }
        var visible = 0, black = 0
        for i in stride(from: 0, to: min(photo.count, graded.count) - 3, by: 4) where photo[i + 3] >= 0.999 {
            // L* 5 and L* 2.
            guard luma(photo, i) > 5 / 903.3 else { continue }
            visible += 1
            if luma(graded, i) < 2 / 903.3 { black += 1 }
        }
        return visible == 0 ? 0 : Double(black) / Double(visible)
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
            let z = zip(m.values, zip(mean, scale)).map { min(4, max(-4, ($0 - $1.0) / $1.1)) }
            return z + z.map { $0 * $0 }
        }
        let difference = zip(features(style), features(photo)).map { $0 - $1 }
        let raw = weights.map { zip($0, difference).reduce(0) { $0 + $1.0 * $1.1 } }
        // Hold back all the moves together when they are no larger than the usual error.
        let evidence = zip(raw, usualError).reduce(0) { $0 + ($1.0 / $1.1) * ($1.0 / $1.1) }
        let kept = evidence / (evidence + gate * gate)
        let moves = zip(raw, limits).map { min($1, max(-$1, $0 * kept)) }
        return Move(exposureEV: moves[0], contrast: exp(moves[1]), saturation: exp(moves[2]), black: moves[3])
    }

    private static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        let position = q * Double(sorted.count - 1), low = Int(position), high = min(low + 1, sorted.count - 1)
        return sorted[low] + (position - Double(low)) * (sorted[high] - sorted[low])
    }

    // Trained numbers. Exposure in stops, contrast and saturation as natural logarithms, black as a level on the curve.
    static let mean: [Double] = [
        -5.56511, -4.41245, -3.51512, -2.49443, -1.67742, -1.21698,
        -0.826561, 0.101153, 0.873964, 0.167989, 0.405783, 0.58447,
        0.648477, -0.55222, 0.047659, 0.277678, 1.29384
    ]
    static let scale: [Double] = [
        1.96772, 1.85496, 1.65466, 1.30144, 0.966733, 0.753647,
        0.566814, 0.110109, 0.110517, 0.152756, 0.296895, 0.296687,
        0.28791, 0.859474, 0.748586, 0.729457, 0.622908
    ]
    static let usualError: [Double] = [0.317639, 0.152006, 0.286544, 0.056492]
    static let limits: [Double] = [1, 0.5, 1.2, 0.2]
    static let gate = 1.6
    static let weights: [[Double]] = [
        [
            -0.000593, -0.004239, 0.00081, 0.002678, 0.003092, -0.000198,
            0.021782, 0.022461, 0.076996, -0.012993, -0.004091, -0.013733,
            -0.005603, 0.003453, -0.004078, 0.008347, -0.001318, -0.013834,
            -0.001883, -0.004812, 0.006259, 0.005996, 0.004206, 0.006807,
            0.003818, 0.002505, -0.003815, 0.003687, -3.6e-05, 0.006405,
            0.000502, -0.000972, -0.006491, 0.003368
        ],
        [
            -0.005027, -0.004781, -0.004617, 0.007236, 0.0031, -0.006128,
            0.018316, -0.0258, 0.048929, 0.005386, -0.006988, 0.005349,
            0.031868, 0.001026, -0.009087, -0.004872, 0.00458, 0.009642,
            0.001487, -0.001117, 0.009121, 0.002416, 0.000524, 0.001257,
            0.000113, 0.001321, 0.002687, 0.006326, -0.008418, -0.011458,
            -0.007148, 0.002048, 0.001885, -0.003262
        ],
        [
            0.026245, -0.016827, -0.021623, 0.01102, 0.013214, -0.001979,
            -0.017149, -0.060586, 0.082382, 0.013377, -0.054439, 0.067628,
            0.221344, 0.012303, -0.031138, -0.014807, 0.002869, 0.027213,
            -0.011366, 0.004622, 0.019599, 3e-06, -0.01415, -0.003124,
            -0.00271, 0.00493, 0.028956, 0.02781, -0.020013, -0.115228,
            -0.01235, 0.000141, 0.007156, -0.007287
        ],
        [
            -0.002775, 0.001271, 0.002229, -0.00123, -0.000579, 0.000336,
            0.000496, 0.012476, -0.01336, -0.000202, 0.004974, -0.006583,
            -0.02212, -0.001309, 0.004589, 0.002278, -0.000875, -0.003101,
            0.000843, 5.4e-05, -0.001588, 0.000455, 0.000611, -0.000352,
            0.000286, -0.003176, -0.00237, -0.004354, 0.002334, 0.013105,
            0.001889, -0.002053, -0.000327, 0.001245
        ]
    ]
}
