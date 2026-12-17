import Foundation
import simd

/// Where the before and the after sit inside one picture (N17).
public struct PairLayout: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The same shot shown twice, side by side or stacked.
        case copies
        /// One shot, half before and half after.
        case split
    }

    public var kind: Kind
    /// True when the halves are left and right, false when they are top and bottom.
    public var sideBySide: Bool
    /// The dividing line as a fraction of the width, or of the height for stacked halves.
    public var line: Double

    public init(kind: Kind, sideBySide: Bool, line: Double) {
        self.kind = kind
        self.sideBySide = sideBySide
        self.line = line
    }

    public struct Guess: Equatable, Sendable {
        public let layout: PairLayout
        /// False when an ordinary picture could look the same, so a person should check the line.
        public let isSure: Bool

        public init(layout: PairLayout, isSure: Bool) {
            (self.layout, self.isSure) = (layout, isSure)
        }
    }

    /// Always returns the best guess. A straight edge, such as a sea horizon, can still look like a join.
    public static func find(_ rgba: [Float], width: Int, height: Int) throws -> Guess {
        let picture = try StylePixels(rgba, width: width, height: height)
        let turned = picture.transposed()
        let across = try repeats(picture), down = try repeats(turned)
        if max(across, down) >= 0.65 {
            return Guess(layout: PairLayout(kind: .copies, sideBySide: across >= down, line: 0.5), isSure: true)
        }
        var best = (score: -Double.infinity, sideBySide: true, line: 0.5)
        for (pixels, sideBySide) in [(picture, true), (turned, false)] {
            for join in try joins(pixels) where join.score > best.score { best = (join.score, sideBySide, join.line) }
        }
        return Guess(layout: PairLayout(kind: .split, sideBySide: best.sideBySide, line: best.line),
                     isSure: 1 / (1 + exp(-best.score)) >= sureAbove)
    }

    // MARK: - Two copies

    /// How well the directions of the picture's edges agree with themselves about half a picture away, 0 to 1.
    private static func repeats(_ picture: StylePixels) throws -> Double {
        let small = try picture.reduced(longEdge: 240)
        let w = small.width, h = small.height
        guard w >= 16, h >= 16 else { return 0 }
        let luma = small.colours.map { simd_dot($0, StylePixels.luma) }
        var weight = [Float](repeating: 0, count: w * h), ux = weight, uy = weight
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let gx = x > 0 && x < w - 1 ? luma[i + 1] - luma[i - 1] : 0
                let gy = y > 0 && y < h - 1 ? luma[i + w] - luma[i - w] : 0
                let size = (gx * gx + gy * gy).squareRoot()
                weight[i] = Float(size / (size + 0.02))
                ux[i] = Float(gx / (size + 1e-6))
                uy[i] = Float(gy / (size + 1e-6))
            }
        }
        var best = -1.0
        let slack = max(2, h / 30)
        for shift in Int(0.42 * Double(w))...Int(0.58 * Double(w)) {
            try Task.checkCancellation()
            for drop in -slack...slack {
                var agreement: Float = 0, mass: Float = 0
                weight.withUnsafeBufferPointer { weight in ux.withUnsafeBufferPointer { ux in uy.withUnsafeBufferPointer { uy in
                    for y in max(0, -drop)..<min(h, h - drop) {
                        var i = y * w, j = (y + drop) * w + shift
                        for _ in 0..<(w - shift) {
                            let both = weight[i] * weight[j]
                            mass += both
                            agreement += both * (ux[i] * ux[j] + uy[i] * uy[j])
                            i += 1
                            j += 1
                        }
                    }
                } } }
                let overlap = Double((h - abs(drop)) * (w - shift))
                if Double(mass) >= 0.01 * overlap { best = max(best, Double(agreement / mass)) }
            }
        }
        return best
    }

    // MARK: - One split shot

    private struct Join { let line: Double; let score: Double }

    /// The most likely vertical joins: up to three positions where most rows change colour more than just beside
    /// the line, and one drawn dividing line.
    private static func joins(_ picture: StylePixels) throws -> [Join] {
        let strips = try Strips(picture.reduced(longEdge: 900))
        let rows = strips.rows, width = strips.width, u = strips.strip, gap = strips.gap
        let positions = strips.positions
        guard rows >= 20, positions.count > 20 else { return [] }
        func isInside(_ x: Int) -> Bool { Double(x) > 0.15 * Double(width) && Double(x) < 0.85 * Double(width) }
        var cover = [Double](repeating: 0, count: positions.count)
        for (n, x) in positions.enumerated() where isInside(x) {
            if n.isMultiple(of: 64) { try Task.checkCancellation() }
            cover[n] = Double((0..<rows).count { strips.row($0, at: x, gap: gap).isHit }) / Double(rows)
        }
        func farCover(from x: Int, beyond distance: Int) -> Double {
            zip(positions, cover).reduce(0) { abs($1.0 - x) > distance ? max($0, $1.1) : $0 }
        }
        var left = cover, found: [Join] = []
        for _ in 0..<3 {
            guard let n = left.indices.max(by: { left[$0] < left[$1] }), left[n] > 0 else { break }
            let x = positions[n]
            var mass = 0.0, centre = 0.0
            for (m, other) in positions.enumerated() where abs(other - x) <= 2 * u {
                let w = max(0, cover[m] - cover[n] + 0.1)
                mass += w
                centre += w * Double(other)
            }
            found.append(Join(line: centre / mass / Double(width),
                              score: score(strips, x, gap: gap, far: farCover(from: x, beyond: 6 * u), drawn: 0)))
            for (m, other) in positions.enumerated() where abs(other - x) <= 4 * u { left[m] = 0 }
        }
        if let drawn = strips.drawnLine() {
            // Compare the picture on both sides of the drawn line, not the line itself.
            let wide = Int((Double(drawn.columns.count) / 2 + 1.5).rounded(.up))
            let middle = Double(drawn.columns.lowerBound + drawn.columns.upperBound) / 2
            let x = Int(middle.rounded(.toNearestOrEven)), edge = wide + 2 * u + 2
            if x > edge, x < width - edge {
                found.append(Join(line: middle / Double(width),
                                  score: score(strips, x, gap: wide, far: farCover(from: x, beyond: 6 * u + wide), drawn: drawn.score)))
            }
        }
        return found
    }

    private static func score(_ strips: Strips, _ x: Int, gap: Int, far: Double, drawn: Double) -> Double {
        let rows = (0..<strips.rows).map { strips.row($0, at: x, gap: gap) }, count = Double(rows.count)
        let cover = Double(rows.count { $0.isHit }) / count
        // The change must run the whole way along the line.
        var weakest = 1.0, start = 0
        for part in 0..<4 {
            let size = rows.count / 4 + (part < rows.count % 4 ? 1 : 0)
            weakest = min(weakest, Double(rows[start..<(start + size)].count { $0.isHit }) / Double(size))
            start += size
        }
        // Detail that carries on across the line, and how much detail there is.
        var ab = 0.0, aa = 0.0, bb = 0.0, leftDetail = 0.0, rightDetail = 0.0
        for n in 1..<rows.count {
            let a = simd_dot(rows[n].left - rows[n - 1].left, StylePixels.luma)
            let b = simd_dot(rows[n].right - rows[n - 1].right, StylePixels.luma)
            let size = max(0.01, (a * a + b * b).squareRoot() + 1e-6)
            ab += a * b / (size * size)
            aa += a * a / (size * size)
            bb += b * b / (size * size)
            leftDetail += a * a
            rightDetail += b * b
        }
        let carry = min(1, max(0, ab / (aa * bb + 1e-9).squareRoot()))
        let detail = min(0.05, (min(leftDetail, rightDetail) / (count - 1)).squareRoot()) * 20
        // Whether one simple colour change explains the jump, judged on rows the fit did not use.
        var leftover = [Double](repeating: 0, count: rows.count)
        for half in 0..<2 {
            var normal = simd_double4x4(0), target = (SIMD4<Double>.zero, SIMD4<Double>.zero, SIMD4<Double>.zero), used = 0.0
            func input(_ r: Strips.Row) -> SIMD4<Double> { SIMD4(1, r.left.x - 0.5, r.left.y - 0.5, r.left.z - 0.5) }
            for (n, r) in rows.enumerated() where (n / 5) % 2 == half {
                let v = input(r), d = r.right - r.left
                normal += simd_double4x4(v * v.x, v * v.y, v * v.z, v * v.w)
                target.0 += v * d.x
                target.1 += v * d.y
                target.2 += v * d.z
                used += 1
            }
            normal += simd_double4x4(diagonal: SIMD4(0.001, 0.02, 0.02, 0.02) * max(1, used))
            let inverse = normal.inverse
            let c = (inverse * target.0, inverse * target.1, inverse * target.2)
            for (n, r) in rows.enumerated() where (n / 5) % 2 != half {
                let v = input(r)
                leftover[n] = simd_length(r.right - r.left - SIMD3(simd_dot(v, c.0), simd_dot(v, c.1), simd_dot(v, c.2))) / 3.0.squareRoot()
            }
        }
        let jump = median(rows.map(\.jump)), size = min(jump, 0.15) * 5
        let explained = min(1, max(-1, 1 - median(leftover) / max(jump, 0.005)))
        let spread = min(median(rows.map(\.side)) / max(jump, 0.005), 2)
        let average = rows.reduce(0) { $0 + $1.jump } / count
        let uneven = min(2, (rows.reduce(0) { $0 + ($1.jump - average) * ($1.jump - average) } / count).squareRoot() / max(jump, 0.01))
        let (straight, sharp) = thinness(strips, rows, x, gap: gap)
        let reach = 4 * strips.strip
        let left = strips.texture(max(0, x - gap - reach)..<(x - gap)), right = strips.texture((x + gap)..<min(strips.width, x + gap + reach))
        let evidence = [cover, weakest, cover - far, carry, size, explained, spread, min(2, abs(log(left / right))),
                        straight, sharp, detail, uneven, drawn, 1]
        return zip(evidence, weights).reduce(0) { $0 + $1.0 * $1.1 }
    }

    /// A join is one pixel thick and stays in the same column. A horizon is softer and wanders.
    private static func thinness(_ strips: Strips, _ rows: [Strips.Row], _ x: Int, gap: Int) -> (straight: Double, sharp: Double) {
        let columns = max(0, x - gap - strips.strip)..<min(strips.width, x + gap + strips.strip + 1)
        var peaks: [Int] = [], hitPeaks: [Int] = [], steps: [Double] = []
        for (r, row) in rows.enumerated() {
            let change = row.right - row.left, length = simd_length(change), direction = change / max(length, 1e-6)
            var best = (step: -Double.infinity, at: 0)
            for c in columns.dropLast() {
                let step = simd_dot(strips.colour(r, c + 1) - strips.colour(r, c), direction)
                if step > best.step { best = (step, c - columns.lowerBound) }
            }
            peaks.append(best.at)
            if row.isHit { hitPeaks.append(best.at) }
            steps.append(min(1.5, max(0, best.step / max(length, 0.01))))
        }
        if hitPeaks.count > 5 { peaks = hitPeaks }
        var votes = [Int](repeating: 0, count: columns.count)
        for peak in peaks { votes[peak] += 1 }
        let usual = votes.firstIndex(of: votes.max() ?? 0) ?? 0
        return (Double(peaks.count { abs($0 - usual) <= 1 }) / Double(peaks.count), median(steps))
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    /// Logistic regression trained on made-up pairs and ordinary pictures from 57 photos.
    private static let weights: [Double] = [
        5.5266, 0.5119, 3.0452, 1.4195, 1.3992, 1.1236, -0.2968,
        -0.6605, 5.4288, 2.9888, 2.0302, -0.2276, 5.8149, -14.7755
    ]
    private static let sureAbove = 0.7

    /// Mean colours of narrow strips on both sides of every possible line, in bands of rows.
    private struct Strips {
        struct Row {
            let left: SIMD3<Double>, right: SIMD3<Double>
            let jump: Double, side: Double
            var isHit: Bool { jump > max(1.5 * side, 0.015) }
        }

        let width: Int, rows: Int, strip: Int, gap: Int
        private let sums: [SIMD3<Double>]

        init(_ picture: StylePixels) throws {
            width = picture.width
            let band = max(1, picture.height / 150)
            rows = picture.height / band
            strip = max(2, Int((0.005 * Double(width)).rounded()))
            gap = max(1, Int((0.003 * Double(width)).rounded()))
            var sums = [SIMD3<Double>](repeating: .zero, count: rows * (width + 1))
            for r in 0..<rows {
                try Task.checkCancellation()
                for x in 0..<width {
                    var value = SIMD3<Double>.zero
                    for y in (r * band)..<((r + 1) * band) { value += picture.colours[y * width + x] }
                    sums[r * (width + 1) + x + 1] = sums[r * (width + 1) + x] + value / Double(band)
                }
            }
            self.sums = sums
        }

        var positions: [Int] {
            let edge = gap + 2 * strip + 2
            return width > 2 * edge ? Array(edge..<(width - edge)) : []
        }

        func colour(_ r: Int, _ x: Int) -> SIMD3<Double> { sums[r * (width + 1) + x + 1] - sums[r * (width + 1) + x] }

        func row(_ r: Int, at x: Int, gap: Int) -> Row {
            func mean(_ a: Int, _ b: Int) -> SIMD3<Double> {
                (sums[r * (width + 1) + b] - sums[r * (width + 1) + a]) / Double(b - a)
            }
            func size(_ v: SIMD3<Double>) -> Double { simd_length(v) / 3.0.squareRoot() }
            let left = mean(x - gap - strip, x - gap), right = mean(x + gap, x + gap + strip)
            let beyondLeft = mean(x - gap - 2 * strip, x - gap - strip)
            let beyondRight = mean(x + gap + strip, x + gap + 2 * strip)
            return Row(left: left, right: right, jump: size(right - left),
                       side: max(size(left - beyondLeft), size(right - beyondRight)))
        }

        /// How much fine detail these columns hold.
        func texture(_ columns: Range<Int>) -> Double {
            func luma(_ r: Int, _ x: Int) -> Double { simd_dot(colour(r, x), StylePixels.luma) }
            var across = 0.0, down = 0.0
            for r in 0..<rows {
                for x in columns {
                    let value = luma(r, x)
                    if x + 1 < columns.upperBound { across += (luma(r, x + 1) - value) * (luma(r, x + 1) - value) }
                    if r + 1 < rows { down += (luma(r + 1, x) - value) * (luma(r + 1, x) - value) }
                }
            }
            across /= Double(rows * (columns.count - 1))
            down /= Double((rows - 1) * columns.count)
            return (across + down / 2).squareRoot() + 0.002
        }

        /// A thin line of one colour from edge to edge, with other colours on both sides of it.
        func drawnLine() -> (columns: Range<Int>, score: Double)? {
            func far(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { simd_abs(a - b).max() }
            func middle(_ values: [SIMD3<Double>]) -> SIMD3<Double> {
                SIMD3(median(values.map(\.x)), median(values.map(\.y)), median(values.map(\.z)))
            }
            let usual = (0..<width).map { x in middle((0..<rows).map { colour($0, x) }) }
            let plain = (0..<width).map { x in Double((0..<rows).count { far(colour($0, x), usual[x]) < 0.06 }) / Double(rows) }
            let widest = max(3, Int((0.025 * Double(width)).rounded(.toNearestOrEven)))
            var best: (columns: Range<Int>, score: Double)?
            var x = Int(0.13 * Double(width))
            while Double(x) < 0.87 * Double(width) {
                guard plain[x] >= 0.85 else { x += 1; continue }
                var last = x
                while last + 1 < width, plain[last + 1] >= 0.85, far(usual[last + 1], usual[x]) < 0.12 { last += 1 }
                if last - x + 1 <= widest, x > 4, last < width - 5 {
                    let line = middle(Array(usual[x...last]))
                    let apart = Double((0..<rows).count { far(colour($0, x - 3), line) > 0.06 && far(colour($0, last + 3), line) > 0.06 })
                    let score = apart / Double(rows) * (plain[x...last].max() ?? 0)
                    if score > best?.score ?? 0.3 { best = (x..<(last + 1), score) }
                }
                x = last + 1
            }
            return best
        }
    }
}
