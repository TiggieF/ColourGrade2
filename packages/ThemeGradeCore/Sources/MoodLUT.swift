import Foundation
import simd

/// Brings the light and colours of a reference to a photo of something else (colour contract 05, section 7.8).
///
/// Match to Reference holds back the warmth of another scene, because one picture can't show whether it came from the
/// light or the edit. Here the person has asked for both. The table is worked out in Oklab from three things at each
/// lightness: how light and dark are spread, the typical colour, and how strong the colours are around it.
public enum MoodLUT {
    /// How far the spread of light and dark moves toward the reference, and the most any tone may move.
    static let tone = 0.35, mostTone = 0.10
    /// How much of the photo's own typical colour is taken out. All of it would turn a pink room green.
    static let own = 0.25
    /// The most the typical colour may move, and how close the two must be to count as the same already.
    static let mostColour = 0.09, same = 0.03
    /// Colours this far from the typical one, such as a red car, take half of the move.
    static let unusual = 0.12
    /// How much of the change ordinary skin colours are spared.
    static let skinKept = 0.7

    typealias Lab = SIMD3<Double>
    private static let side = 33, steps = 40

    /// A 33³ .cube with encoded-sRGB input and output, at full strength. Nil when either picture has too little to measure.
    public static func fit(source: [Float], width: Int, height: Int,
                           reference: [Float], referenceWidth: Int, referenceHeight: Int) throws -> Data? {
        try mood(source: source, width: width, height: height, reference: reference, referenceWidth: referenceWidth,
                 referenceHeight: referenceHeight)?.table()
    }

    /// The change measured once, so its light and its colour can be given any strength without measuring again (N31).
    public static func mood(source: [Float], width: Int, height: Int,
                            reference: [Float], referenceWidth: Int, referenceHeight: Int) throws -> Mood? {
        let photo = try measured(source, width, height), target = try measured(reference, referenceWidth, referenceHeight)
        guard photo.count >= 256, target.count >= 256 else { return nil }
        return Mood(move: try Move(from: photo, to: target))
    }

    public struct Mood: Sendable {
        let move: Move

        /// The .cube with `light` of the change in light and dark and `colour` of the change in colour, each from 0 to 1.
        public func table(light: Double = 1, colour: Double = 1) throws -> Data {
            let light = min(1, max(0, light)), colour = min(1, max(0, colour))
            return try CalibratedLUT.encode(CalibratedLUT.grid.map { move.apply(to: $0, light: light, colour: colour) })
        }
    }

    private static func measured(_ rgba: [Float], _ width: Int, _ height: Int) throws -> [Lab] {
        let small = try StylePixels(rgba, width: width, height: height).reduced(longEdge: 256)
        return small.colours.indices.compactMap { small.opaque[$0] ? lab(small.colours[$0]) : nil }
    }

    /// The change at each of 41 lightness levels.
    struct Move: Sendable {
        private var light: [Double] = []
        private var typical: [SIMD2<Double>] = []
        private var offset: [SIMD2<Double>] = []
        private var gain: [Double] = []

        init(from photo: [Lab], to target: [Lab]) throws {
            let levels = (0...steps).map { Double($0) / Double(steps) }
            light = Self.tones(photo.map(\.x).sorted(), target.map(\.x).sorted(), levels)
            let now = try Self.bands(photo, at: levels), wanted = try Self.bands(target, at: light)
            for (i, x) in levels.enumerated() {
                let apart = simd_length_squared(wanted.centre[i] - now.centre[i])
                // Nothing to do where the two already have the same colour.
                var shift = (wanted.centre[i] - own * now.centre[i]) * (apart / (apart + same * same))
                let length = simd_length(shift)
                if length > 1e-9 { shift *= mostColour * tanh(length / mostColour) / length }
                // Black and white stay neutral.
                typical.append(now.centre[i])
                offset.append(shift * min(1, x / 0.15, (1.02 - x) / 0.12))
                gain.append(min(1.25, max(0.65, (0.02 + wanted.spread[i]) / (0.02 + now.spread[i]))))
            }
        }

        func apply(to rgb: SIMD3<Double>, light share: Double = 1, colour amount: Double = 1) -> SIMD3<Double> {
            let colour = lab(rgb), ab = SIMD2(colour.y, colour.z)
            let x = min(1, max(0, colour.x))
            let position = x * Double(steps), low = min(steps - 1, Int(position)), part = position - Double(low)
            func at(_ values: [Double]) -> Double { values[low] + part * (values[low + 1] - values[low]) }
            func at(_ values: [SIMD2<Double>]) -> SIMD2<Double> { values[low] + part * (values[low + 1] - values[low]) }
            let rest = ab - at(typical), spared = 1 - skinKept * skin(ab)
            let shift = at(offset) * (spared / (1 + simd_length_squared(rest) / (unusual * unusual)))
            let spread = rest * ((at(gain) - 1) * spared)
            let moved = amount == 1 ? ab + shift + spread : ab + (shift + spread) * amount
            // At full strength exactly the table it was before light and colour were separate.
            let lightness = share == 1 ? at(light) : x + share * (at(light) - x)
            return MoodLUT.rgb(Lab(lightness, moved.x, moved.y))
        }

        /// Part of the way from the photo's spread of tones to the reference's, always rising and never too steep.
        private static func tones(_ photo: [Double], _ target: [Double], _ levels: [Double]) -> [Double] {
            var knots = [(x: 0.0, move: 0.0)]
            for n in 0..<49 {
                let q = 0.02 + 0.96 * Double(n) / 48, from = quantile(photo, q)
                knots.append((from, min(mostTone, max(-mostTone, tone * (quantile(target, q) - from)))))
            }
            knots.append((1, 0))
            let raw = levels.map { x -> Double in
                let next = knots.firstIndex { $0.x > x } ?? knots.count - 1, a = knots[max(0, next - 1)], b = knots[next]
                return b.x > a.x ? a.move + (b.move - a.move) * min(1, (x - a.x) / (b.x - a.x)) : b.move
            }
            let weights = [1.0, 2, 3, 2, 1]
            var curve = levels.indices.map { i in
                i == 0 || i == steps ? levels[i]
                    : levels[i] + (0..<5).reduce(0) { $0 + weights[$1] / 9 * raw[min(steps, max(0, i + $1 - 2))] }
            }
            var total = 0.0
            let rises = (1...steps).map { min(1.7, max(0.5, (curve[$0] - curve[$0 - 1]) * Double(steps))) / Double(steps) }
            curve = [0] + rises.map { total += $0; return total }
            // White stays white.
            let drift = 1 - total
            var highest = 0.0
            return zip(levels, curve).map { x, y in
                highest = max(highest, min(1, max(0, y + drift * x * x * x * x)))
                return highest
            }
        }

        /// The typical colour near each lightness and how far colours are from it. Where a picture has little at a
        /// lightness, its overall colour counts more.
        private static func bands(_ picture: [Lab], at levels: [Double]) throws -> (centre: [SIMD2<Double>], spread: [Double]) {
            let overall = SIMD2(quantile(picture.map(\.y).sorted(), 0.5), quantile(picture.map(\.z).sorted(), 0.5))
            let usual = quantile(picture.map { simd_distance(SIMD2($0.y, $0.z), overall) }.sorted(), 0.5)
            var centres: [SIMD2<Double>] = [], spreads: [Double] = []
            for level in levels {
                try Task.checkCancellation()
                let weights = picture.map { exp(-0.5 * (($0.x - level) / 0.08) * (($0.x - level) / 0.08)) }
                let mass = max(1e-12, weights.reduce(0, +)), share = mass / Double(picture.count)
                var centre = SIMD2<Double>.zero, spread = 0.0
                for (colour, weight) in zip(picture, weights) { centre += SIMD2(colour.y, colour.z) * weight }
                centre /= mass
                for (colour, weight) in zip(picture, weights) { spread += simd_distance(SIMD2(colour.y, colour.z), centre) * weight }
                centres.append((share * centre + 0.03 * overall) / (share + 0.03))
                spreads.append((share * spread / mass + 0.03 * usual) / (share + 0.03))
            }
            return (centres, spreads)
        }

        private static func quantile(_ sorted: [Double], _ q: Double) -> Double {
            let position = q * Double(sorted.count - 1), low = Int(position), high = min(low + 1, sorted.count - 1)
            return sorted[low] + (position - Double(low)) * (sorted[high] - sorted[low])
        }
    }

    /// 1 for the hues and strengths of ordinary skin of any depth, 0 elsewhere. Sand and wood are close, and are spared too.
    static func skin(_ ab: SIMD2<Double>) -> Double {
        func step(_ x: Double, _ from: Double, _ to: Double) -> Double {
            let t = min(1, max(0, (x - from) / (to - from)))
            return t * t * (3 - 2 * t)
        }
        let hue = atan2(ab.y, ab.x) * 180 / .pi, strength = simd_length(ab)
        return exp(-0.5 * ((hue - 53) / 17) * ((hue - 53) / 17)) * step(strength, 0.015, 0.045) * (1 - step(strength, 0.15, 0.20))
    }

    // Oklab (Björn Ottosson, public domain), written by rows.
    private static let cones = [SIMD3(0.4122214708, 0.5363325363, 0.0514459929), SIMD3(0.2119034982, 0.6806995451, 0.1073969566),
                                SIMD3(0.0883024619, 0.2817188376, 0.6299787005)]
    private static let opponents = [SIMD3(0.2104542553, 0.7936177850, -0.0040720468), SIMD3(1.9779984951, -2.4285922050, 0.4505937099),
                                    SIMD3(0.0259040371, 0.7827717662, -0.8086757660)]
    private static let fromCones = simd_double3x3(rows: cones).inverse, fromOpponents = simd_double3x3(rows: opponents).inverse

    static func lab(_ rgb: SIMD3<Double>) -> Lab {
        let light = StylePixels.linear(rgb)
        let root = SIMD3(cbrt(simd_dot(cones[0], light)), cbrt(simd_dot(cones[1], light)), cbrt(simd_dot(cones[2], light)))
        return SIMD3(simd_dot(opponents[0], root), simd_dot(opponents[1], root), simd_dot(opponents[2], root))
    }

    /// Back to encoded sRGB. A colour the screen can't show loses colour, never lightness or hue.
    static func rgb(_ lab: Lab) -> SIMD3<Double> {
        func linear(_ share: Double) -> SIMD3<Double> {
            let root = fromOpponents * Lab(min(1, max(0, lab.x)), lab.y * share, lab.z * share)
            return fromCones * (root * root * root)
        }
        func fits(_ light: SIMD3<Double>) -> Bool { light.min() >= -1e-4 && light.max() <= 1 + 1e-4 }
        var light = linear(1)
        if !fits(light) {
            var low = 0.0, high = 1.0
            for _ in 0..<12 {
                let middle = (low + high) / 2
                if fits(linear(middle)) { low = middle } else { high = middle }
            }
            light = linear(low)
        }
        return simd_clamp(StylePixels.encoded(simd_clamp(light, .zero, .one)), .zero, .one)
    }
}
