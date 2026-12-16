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

    /// Always returns the best guess. Straight edges such as a sea horizon can look like a join.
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

    /// The three most likely vertical joins: positions where most rows change colour more than just beside the line.
    private static func joins(_ picture: StylePixels) throws -> [Join] {
        let strips = try Strips(picture.reduced(longEdge: 900))
        let rows = strips.rows, width = Double(strips.width), u = strips.strip
        let positions = strips.positions
        guard rows >= 20, positions.count > 20 else { return [] }
        var cover = [Double](repeating: 0, count: positions.count)
        for (n, x) in positions.enumerated() where Double(x) > 0.15 * width && Double(x) < 0.85 * width {
            if n.isMultiple(of: 64) { try Task.checkCancellation() }
            cover[n] = Double((0..<rows).count { strips.row($0, at: x).isHit }) / Double(rows)
        }
        var left = cover, found: [Join] = []
        for _ in 0..<3 {
            guard let n = left.indices.max(by: { left[$0] < left[$1] }), left[n] > 0 else { break }
            let x = positions[n]
            var mass = 0.0, centre = 0.0, far = 0.0
            for (m, other) in positions.enumerated() {
                if abs(other - x) <= 2 * u {
                    let w = max(0, cover[m] - cover[n] + 0.1)
                    mass += w
                    centre += w * Double(other)
                }
                if abs(other - x) > 6 * u { far = max(far, cover[m]) }
            }
            found.append(Join(line: centre / mass / width, score: score(strips, x, cover: cover[n], margin: cover[n] - far)))
            for (m, other) in positions.enumerated() where abs(other - x) <= 4 * u { left[m] = 0 }
        }
        return found
    }

    private static func score(_ strips: Strips, _ x: Int, cover: Double, margin: Double) -> Double {
        let rows = (0..<strips.rows).map { strips.row($0, at: x) }
        // The change must run the whole way along the line.
        var weakest = 1.0, start = 0
        for part in 0..<4 {
            let size = rows.count / 4 + (part < rows.count % 4 ? 1 : 0)
            weakest = min(weakest, Double(rows[start..<(start + size)].count { $0.isHit }) / Double(size))
            start += size
        }
        // Detail that carries on across the line.
        var ab = 0.0, aa = 0.0, bb = 0.0
        for n in 1..<rows.count {
            let a = simd_dot(rows[n].left - rows[n - 1].left, StylePixels.luma)
            let b = simd_dot(rows[n].right - rows[n - 1].right, StylePixels.luma)
            let size = max(0.01, (a * a + b * b).squareRoot() + 1e-6)
            ab += a * b / (size * size)
            aa += a * a / (size * size)
            bb += b * b / (size * size)
        }
        let carry = min(1, max(0, ab / (aa * bb + 1e-9).squareRoot()))
        // Whether one simple colour change explains the jump, judged on rows the fit did not use.
        var leftover = [Double](repeating: 0, count: rows.count)
        for half in 0..<2 {
            var normal = simd_double4x4(0), target = (SIMD4<Double>.zero, SIMD4<Double>.zero, SIMD4<Double>.zero), count = 0.0
            func input(_ r: Strips.Row) -> SIMD4<Double> { SIMD4(1, r.left.x - 0.5, r.left.y - 0.5, r.left.z - 0.5) }
            for (n, r) in rows.enumerated() where (n / 5) % 2 == half {
                let v = input(r), d = r.right - r.left
                normal += simd_double4x4(v * v.x, v * v.y, v * v.z, v * v.w)
                target.0 += v * d.x
                target.1 += v * d.y
                target.2 += v * d.z
                count += 1
            }
            normal += simd_double4x4(diagonal: SIMD4(0.001, 0.02, 0.02, 0.02) * max(1, count))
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
        let evidence = [cover, weakest, margin, carry, size, explained, spread,
                        cover * carry, size * carry, cover * explained, size * explained, cover * size, 1]
        return zip(evidence, weights).reduce(0) { $0 + $1.0 * $1.1 }
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    /// Logistic regression trained on made-up pairs and ordinary pictures.
    private static let weights: [Double] = [
        3.6494, -0.6192, 3.9285, 0.4196, 2.6724, 2.6037, -1.5379, 2.4537, 1.5545, -3.159, 2.3834, 2.9487, -7.1004
    ]
    private static let sureAbove = 0.4

    /// Mean colours of narrow strips on both sides of every possible line, in bands of rows.
    private struct Strips {
        struct Row {
            let left: SIMD3<Double>, right: SIMD3<Double>
            let jump: Double, side: Double
            var isHit: Bool { jump > max(1.5 * side, 0.015) }
        }

        let width: Int, rows: Int, strip: Int
        private let gap: Int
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

        func row(_ r: Int, at x: Int) -> Row {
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
    }
}
