import Foundation
import simd

/// Learns one colour change from a before-and-after picture (N17).
public enum StyleLearning {
    public struct Result: Sendable {
        /// A red-fastest 33³ .cube with encoded-sRGB input and output.
        public let cube: Data
        /// Median CIE76 difference on parts the final check did not learn from, before and after the style.
        public let before: Double
        public let after: Double
        /// How the before side starts, for adapting the style to other photos.
        public let start: StyleAdapter.Measurement
        /// The line actually used, after snapping to the nearest join.
        public let line: Double
        /// The style removes too little of the difference to trust without looking.
        public var isWeak: Bool { after > 0.65 * before || before - after < 1 }
    }

    typealias RGB = SIMD3<Double>

    /// Which half comes first is the person's call. This suggests the flatter, less colourful half as the before.
    public static func beforeComesFirst(_ rgba: [Float], width: Int, height: Int, layout: PairLayout) throws -> Bool {
        let (first, second) = try halves(StylePixels(rgba, width: width, height: height), layout, margin: 0.01)
        guard let a = try StyleAdapter.measure(first.rgba, width: first.width, height: first.height),
              let b = try StyleAdapter.measure(second.rgba, width: second.width, height: second.height) else { return true }
        return looksLessGraded(a, than: b)
    }

    /// The same suggestion for two separate pictures.
    public static func looksLessGraded(_ a: StyleAdapter.Measurement, than b: StyleAdapter.Measurement) -> Bool {
        // Colourfulness counts more than range: most looks add both.
        func strength(_ m: StyleAdapter.Measurement) -> Double { m.values[11] * 2 + m.values[10] + (m.values[8] - m.values[9]) * 0.5 }
        return strength(a) <= strength(b)
    }

    public static func learn(_ rgba: [Float], width: Int, height: Int, layout: PairLayout, beforeFirst: Bool) throws -> Result {
        guard (0.05...0.95).contains(layout.line) else {
            throw StyleLearningError.unusable("Move the line away from the edge of the picture.")
        }
        let picture = try StylePixels(rgba, width: width, height: height)
        switch layout.kind {
        case .copies: return try learnCopies(picture, layout, beforeFirst)
        case .split: return try learnSplit(picture, layout, beforeFirst)
        }
    }

    /// Learns from two separate pictures of the same shot.
    public static func learn(before: [Float], width: Int, height: Int,
                             after: [Float], afterWidth: Int, afterHeight: Int) throws -> Result {
        guard let aligned = try ReferenceAlignment.estimate(source: before, width: width, height: height,
            reference: after, referenceWidth: afterWidth, referenceHeight: afterHeight) else {
            throw StyleLearningError.unusable("The two pictures don't line up, so they may not show the same shot.")
        }
        guard let start = try StyleAdapter.measure(before, width: width, height: height) else {
            throw StyleLearningError.unusable("The before picture has too few solid pixels.")
        }
        // A smooth change first, so colours the picture never shows still move sensibly. The table adds the detail.
        let step = max(1, aligned.samples.count / 6000)
        let picked = stride(from: 0, to: aligned.samples.count, by: step).map { aligned.samples[$0] }
        let smooth = try SmoothLook(from: picked.map(\.source), to: picked.map(\.target), weights: picked.map { _ in 1 })
        guard let table = try CalibratedLUT.fit(samples: aligned.samples, validation: aligned.validation,
                                                startingFrom: smooth.callAsFunction) else {
            throw StyleLearningError.unusable("The two halves are too alike, or they change in more ways than colour.")
        }
        return Result(cube: table.data, before: table.before, after: table.after, start: start, line: 0.5)
    }

    // MARK: - Layouts

    private static func learnCopies(_ picture: StylePixels, _ layout: PairLayout, _ beforeFirst: Bool) throws -> Result {
        let (first, second) = try halves(picture, layout, margin: 0.004)
        let (before, after) = beforeFirst ? (first, second) : (second, first)
        let result = try learn(before: before.rgba, width: before.width, height: before.height,
                               after: after.rgba, afterWidth: after.width, afterHeight: after.height)
        return Result(cube: result.cube, before: result.before, after: result.after, start: result.start, line: layout.line)
    }

    private static func learnSplit(_ original: StylePixels, _ layout: PairLayout, _ beforeFirst: Bool) throws -> Result {
        let picture = layout.sideBySide ? original : original.transposed()
        let join = snap(picture, near: layout.line)
        let pairs = try seamPairs(picture, join, beforeFirst: beforeFirst)
        guard pairs.count >= 24 else {
            throw StyleLearningError.unusable("The picture is too small, or the line is too close to the edge.")
        }
        // Score alternate stretches of the line with a fit that did not see them.
        var before: [Double] = [], after: [Double] = []
        for held in 0..<2 {
            let used = pairs.filter { ($0.row / 6) % 2 != held }
            let check = try SmoothLook(from: used.map(\.before), to: used.map(\.after), weights: used.map(\.weight))
            for pair in pairs where (pair.row / 6) % 2 == held {
                let target = CalibratedLUT.lab(pair.after)
                before.append(simd_distance(CalibratedLUT.lab(pair.before), target))
                after.append(simd_distance(CalibratedLUT.lab(check(pair.before)), target))
            }
        }
        let look = try SmoothLook(from: pairs.map(\.before), to: pairs.map(\.after), weights: pairs.map(\.weight))
        let line = Double(join.lowerBound + join.upperBound) / 2 / Double(picture.width)
        let found = PairLayout(kind: .split, sideBySide: layout.sideBySide, line: line)
        let (first, second) = try halves(original, found, margin: 0.005)
        let half = beforeFirst ? first : second
        guard let start = try StyleAdapter.measure(half.rgba, width: half.width, height: half.height) else {
            throw StyleLearningError.unusable("The before side has too few solid pixels.")
        }
        return Result(cube: try CalibratedLUT.encode(CalibratedLUT.grid.map(look.callAsFunction)),
                      before: CalibratedLUT.median(before), after: CalibratedLUT.median(after), start: start, line: line)
    }

    struct Half {
        let rgba: [Float], width: Int, height: Int
    }

    static func halves(_ picture: StylePixels, _ layout: PairLayout, margin: Double) throws -> (Half, Half) {
        let size = Double(layout.sideBySide ? picture.width : picture.height)
        let low = Int((layout.line * size - margin * size).rounded()), high = Int((layout.line * size + margin * size).rounded())
        func cut(_ range: Range<Int>) throws -> Half {
            let columns = layout.sideBySide ? range : 0..<picture.width, rows = layout.sideBySide ? 0..<picture.height : range
            guard columns.count >= 16, rows.count >= 16 else {
                throw StyleLearningError.unusable("Move the line away from the edge of the picture.")
            }
            var rgba: [Float] = []
            rgba.reserveCapacity(columns.count * rows.count * 4)
            for y in rows {
                try Task.checkCancellation()
                for x in columns {
                    let i = y * picture.width + x, c = picture.colours[i]
                    rgba += [Float(c.x), Float(c.y), Float(c.z), picture.opaque[i] ? 1 : 0]
                }
            }
            return Half(rgba: rgba, width: columns.count, height: rows.count)
        }
        return try (cut(0..<max(0, low)), cut(min(Int(size), high)..<Int(size)))
    }

    // MARK: - Reading the join

    /// Finds the exact join beside a hand-placed line, including a plain divider bar. The range covers what to skip.
    static func snap(_ picture: StylePixels, near line: Double) -> Range<Int> {
        let w = picture.width, centre = Int((line * Double(w)).rounded())
        let reach = max(4, Int((0.01 * Double(w)).rounded()))
        let rows = stride(from: 0, to: picture.height, by: max(1, picture.height / 200)).map { $0 * w }
        func jump(_ x: Int) -> Double {
            rows.reduce(0) { total, row in
                let here = simd_length(picture.colours[row + x] - picture.colours[row + x - 1])
                let beside = max(simd_length(picture.colours[row + x - 1] - picture.colours[row + x - 2]),
                                 simd_length(picture.colours[row + x + 1] - picture.colours[row + x]))
                return total + min(0.3, max(0, here - beside))
            }
        }
        func isBar(_ x: Int) -> Bool {
            let column = rows.map { picture.colours[$0 + x] }
            let middle = RGB(CalibratedLUT.median(column.map(\.x)), CalibratedLUT.median(column.map(\.y)),
                             CalibratedLUT.median(column.map(\.z)))
            return Double(column.count { simd_length($0 - middle) < 0.035 }) >= 0.85 * Double(column.count)
        }
        let low = max(3, centre - reach), high = min(w - 4, centre + reach)
        guard low < high else { return centre..<centre }
        // A bar is plain where the picture on both sides is not.
        if let x = (low...high).filter(isBar).min(by: { abs($0 - centre) < abs($1 - centre) }) {
            var a = x, b = x + 1
            while a > 1, isBar(a - 1) { a -= 1 }
            while b < w - 1, isBar(b) { b += 1 }
            if b - a <= max(6, w / 12) { return a..<b }
        }
        let x = (low...high).max { jump($0) < jump($1) } ?? centre
        return x..<x
    }

    struct Pair { let before: RGB, after: RGB, weight: Double, row: Int }

    /// Mean colours just either side of the join, in short bands. Bands that change quickly beside the line count for less.
    static func seamPairs(_ picture: StylePixels, _ join: Range<Int>, beforeFirst: Bool) throws -> [Pair] {
        let strip = 6, band = min(8, max(2, picture.height / 60)), gap = min(3, max(1, picture.width / 400))
        let left = join.lowerBound - gap, right = join.upperBound + gap
        guard left >= 2 * strip, right + 2 * strip <= picture.width else {
            throw StyleLearningError.unusable("Move the line away from the edge of the picture.")
        }
        func mean(_ columns: Range<Int>, _ r: Int) -> RGB? {
            var sum = RGB.zero
            for y in (r * band)..<((r + 1) * band) {
                for x in columns {
                    guard picture.opaque[y * picture.width + x] else { return nil }
                    sum += StylePixels.linear(picture.colours[y * picture.width + x])
                }
            }
            return StylePixels.encoded(sum / Double(band * columns.count))
        }
        func biggest(_ v: RGB) -> Double { simd_abs(v).max() }
        return (0..<(picture.height / band)).compactMap { r in
            guard let l = mean((left - strip)..<left, r), let l2 = mean((left - 2 * strip)..<(left - strip), r),
                  let e = mean(right..<(right + strip), r), let e2 = mean((right + strip)..<(right + 2 * strip), r) else { return nil }
            let a = 0.5 * biggest(l - l2), b = 0.5 * biggest(e - e2)
            return Pair(before: beforeFirst ? l : e, after: beforeFirst ? e : l, weight: 1 / (0.0004 + a * a + b * b), row: r)
        }
    }
}

/// A smooth colour change: every input channel has one seven-point curve for every output channel.
///
/// The two sides of a join never show quite the same point. Fitting the change against the before colour
/// alone would read that mismatch as lost contrast, so the curves describe the change as a function of the
/// midpoint between the two sides, which treats them equally. The fit is robust weighted least squares with
/// penalties on bending and on any change at all: it is convex, has one answer, and stays near "no change"
/// where the picture gives no evidence.
struct SmoothLook: Sendable {
    typealias RGB = SIMD3<Double>
    private static let points = 7, size = 21
    private var shift: [RGB]

    init(from source: [RGB], to target: [RGB], weights: [Double]) throws {
        let n = source.count, size = Self.size, k = Self.points
        let total = weights.reduce(0, +)
        guard n >= 8, target.count == n, weights.count == n, total > 0 else {
            throw StyleLearningError.unusable("There are too few colours to learn from.")
        }
        shift = Array(repeating: .zero, count: size)
        // Bending and level penalties for one curve.
        var curve = [Double](repeating: 0, count: k * k)
        let bend = 0.1 * Double((k - 1) * (k - 1)) / 16, level = 0.05
        for i in 0..<k { curve[i * k + i] += level }
        for i in 0..<(k - 1) {
            for (a, u) in [(i, -1.0), (i + 1, 1.0)] {
                for (b, v) in [(i, -1.0), (i + 1, 1.0)] { curve[a * k + b] += level * Double(k - 1) * u * v }
            }
        }
        for i in 0..<(k - 2) {
            for (a, u) in [(i, 1.0), (i + 1, -2.0), (i + 2, 1.0)] {
                for (b, v) in [(i, 1.0), (i + 1, -2.0), (i + 2, 1.0)] { curve[a * k + b] += bend * u * v }
            }
        }
        let middles = zip(source, target).map { ($0 + $1) / 2 }, rows = middles.map(Self.basis)
        var trust = [Double](repeating: 1, count: n)
        for _ in 0..<12 {
            try Task.checkCancellation()
            var normal = [Double](repeating: 0, count: size * size), right = [RGB](repeating: .zero, count: size)
            for i in 0..<n {
                let w = weights[i] / total * trust[i], d = target[i] - source[i]
                for (a, u) in rows[i] where u != 0 {
                    right[a] += d * (w * u)
                    for (b, v) in rows[i] { normal[a * size + b] += w * u * v }
                }
            }
            for output in 0..<3 {
                var system = normal
                for input in 0..<3 {
                    // Mixing one channel into another costs more than moving a channel by itself.
                    let cost = 0.01 * (input == output ? 1 : 4.0)
                    for a in 0..<k {
                        for b in 0..<k { system[(input * k + a) * size + input * k + b] += cost * curve[a * k + b] }
                    }
                }
                let solved = try Self.solve(system, right.map { $0[output] })
                for a in 0..<size { shift[a][output] = solved[a] }
            }
            for i in 0..<n {
                let miss = simd_length(target[i] - source[i] - change(middles[i])) / 3.0.squareRoot()
                trust[i] = min(1, 0.04 / max(miss, 1e-9))
            }
        }
    }

    func callAsFunction(_ rgb: RGB) -> RGB {
        // The curves are read at the midpoint, which depends on the answer. Half steps settle within a few rounds.
        var middle = rgb
        for _ in 0..<12 { middle = 0.5 * middle + 0.5 * (rgb + 0.5 * change(middle)) }
        return simd_clamp(rgb + change(middle), RGB(repeating: 0), RGB(repeating: 1))
    }

    private func change(_ middle: RGB) -> RGB {
        var sum = RGB.zero
        for channel in 0..<3 {
            let p = min(1, max(0, middle[channel])) * Double(Self.points - 1), i = min(Int(p), Self.points - 2)
            let t = p - Double(i), at = channel * Self.points + i
            sum += shift[at] * (1 - t) + shift[at + 1] * t
        }
        return sum
    }

    private static func basis(_ rgb: RGB) -> [(Int, Double)] {
        (0..<3).flatMap { channel -> [(Int, Double)] in
            let p = min(1, max(0, rgb[channel])) * Double(points - 1), i = min(Int(p), points - 2), t = p - Double(i)
            return [(channel * points + i, 1 - t), (channel * points + i + 1, t)]
        }
    }

    /// Cholesky solve of a symmetric positive definite system.
    private static func solve(_ matrix: [Double], _ target: [Double]) throws -> [Double] {
        var a = matrix, x = target
        for j in 0..<size {
            for i in j..<size {
                var sum = a[i * size + j]
                for m in 0..<j { sum -= a[i * size + m] * a[j * size + m] }
                if i == j {
                    guard sum > 1e-14 else { throw StyleLearningError.unusable("The colours beside the line are all the same.") }
                    a[j * size + j] = sum.squareRoot()
                } else {
                    a[i * size + j] = sum / a[j * size + j]
                }
            }
        }
        for i in 0..<size {
            for m in 0..<i { x[i] -= a[i * size + m] * x[m] }
            x[i] /= a[i * size + i]
        }
        for i in stride(from: size - 1, through: 0, by: -1) {
            for m in (i + 1)..<size { x[i] -= a[m * size + i] * x[m] }
            x[i] /= a[i * size + i]
        }
        return x
    }
}
