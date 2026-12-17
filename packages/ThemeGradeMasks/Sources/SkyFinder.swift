import Foundation

/// How strongly one square of the photo looks like sky, and like ground or water, from a scene classifier.
public struct SkyHint: Equatable, Sendable {
    public let sky: Double
    public let ground: Double

    public init(sky: Double, ground: Double) {
        self.sky = sky
        self.ground = ground
    }
}

/// Finds the sky in a photo (N18).
///
/// A scene classifier says roughly where the sky is, one overlapping square at a time. A small logistic model
/// turns that hint, colour, texture and the position below the top edge into a chance for each pixel. The
/// outline is then the one minimum of a convex problem: stay near those chances, and only change where the
/// photo changes. A guided filter fits the result to the photo's edges at mask size.
public enum SkyFinder {
    /// The photo's whole-scene sky label must reach this before a sky is offered at all.
    public static let minimumLabel = 0.2
    /// A smaller sky than this share of the photo is not worth grading by itself.
    public static let minimumShare = 0.02

    /// The squares to classify: pixel rectangles row by row, with the number in each row.
    public static func squares(width: Int, height: Int) -> (side: Int, columns: [Int], rows: [Int]) {
        let side = max(1, Int(Double(min(width, height)) * 0.34))
        func starts(_ length: Int) -> [Int] {
            let count = max(2, Int((Double(length - side) / (Double(side) * 0.5)).rounded()) + 1)
            return (0..<count).map { (length - side) * $0 / (count - 1) }
        }
        return (side, starts(width), starts(height))
    }

    /// Coverage of the sky at mask size, or nil when there is too little of it.
    /// - Parameters:
    ///   - rgba: 8-bit sRGB pixels, four bytes each, in top-left row order.
    ///   - hints: one for each square from `squares`, row by row.
    ///   - subject: the main subject's coverage when one was found. It makes sky less likely there.
    public static func find(rgba: [UInt8], width: Int, height: Int, hints: [SkyHint], subject: MaskPlane?,
                            size: MaskRasterSize) throws -> MaskPlane? {
        let grid = squares(width: width, height: height)
        guard width >= 32, height >= 32, rgba.count == width * height * 4,
              hints.count == grid.columns.count * grid.rows.count else { throw MaskRasterError.invalidDimensions }
        let scale = Double(workingEdge) / Double(max(width, height))
        let w = max(8, Int((Double(width) * scale).rounded())), h = max(8, Int((Double(height) * scale).rounded()))
        let small = Lab(rgba: rgba, width: width, height: height, reducedTo: w, h)
        try Task.checkCancellation()
        let (sky, ground) = spread(hints, grid: grid, width: width, height: height, w: w, h: h)
        let chance = chances(small, sky: sky, ground: ground, subject: subject)
        var outline = smooth(chance, along: small)
        try Task.checkCancellation()
        keepSky(&outline, chance: chance, w: w, h: h)
        // A smooth wall can look like sky to the model alone, so the squares there must have seen some.
        let found = outline.indices.filter { outline[$0] > 0.5 }
        guard !found.isEmpty, found.reduce(0, { $0 + sky[$1] }) / Double(found.count) >= 0.03 else { return nil }
        let full = Lab(rgba: rgba, width: width, height: height, reducedTo: size.width, size.height)
        let coverage = try fit(enlarged(outline, w: w, h: h, to: size), to: full)
        guard coverage.reduce(0, { $0 + ($1 > 0.5 ? 1 : 0) }) >= minimumShare * Double(coverage.count) else { return nil }
        return try MaskPlane(size: size, samples: coverage.map { UInt16(($0 * 65535).rounded()) })
    }

    private static let workingEdge = 144

    // MARK: - The chance of sky at each pixel

    private static func chances(_ photo: Lab, sky: [Double], ground: [Double], subject: MaskPlane?) -> [Double] {
        let w = photo.width, h = photo.height, count = w * h
        let low = sky.min() ?? 0, high = sky.max() ?? 0
        let fine = texture(photo.l, w: w, h: h, radius: 1), coarse = texture(photo.l, w: w, h: h, radius: 4)

        // How much the colour changes between rows: its largest step and its total from the top edge down.
        var step = [Double](repeating: 0, count: count)
        for i in w..<count {
            let dl = photo.l[i] - photo.l[i - w], da = photo.a[i] - photo.a[i - w], db = photo.b[i] - photo.b[i - w]
            step[i] = (dl * dl + da * da + db * db).squareRoot()
        }
        step = blurred(step, w: w, h: h, rx: 1, ry: 0)
        var largest = step, total = step
        for i in w..<count {
            largest[i] = max(largest[i], largest[i - w])
            total[i] += total[i - w]
        }

        var rank = [Double](repeating: 0, count: count)
        for (place, i) in photo.l.indices.sorted(by: { (photo.l[$0], $0) < (photo.l[$1], $1) }).enumerated() {
            rank[i] = Double(place) / Double(count)
        }

        // The colour along the top edge, where the hint says sky.
        var top = (l: 0.0, a: 0.0, b: 0.0), mass = 0.0
        for i in 0..<(max(2, h / 12) * w) {
            let weight = sky[i] + 0.05
            top.l += weight * photo.l[i]
            top.a += weight * photo.a[i]
            top.b += weight * photo.b[i]
            mass += weight
        }

        var result = [Double](repeating: 0, count: count)
        var f = [Double](repeating: 0, count: mean.count)
        for y in 0..<h {
            let down = (Double(y) + 0.5) / Double(h)
            for x in 0..<w {
                let i = y * w + x, l = photo.l[i], a = photo.a[i], b = photo.b[i]
                let dl = l - top.l / mass, da = a - top.a / mass, db = b - top.b / mass
                f[0] = l; f[1] = a; f[2] = b; f[3] = fine[i]; f[4] = coarse[i]
                f[5] = down * 2 - 1
                f[6] = sky[i]
                f[7] = (sky[i] - low) / (high - low + 0.15)
                f[8] = ground[i]
                f[9] = log(largest[i] + 0.01) + 3
                f[10] = log(total[i] + 0.05)
                f[11] = rank[i] * 2 - 1
                f[12] = log((dl * dl + da * da + db * db).squareRoot() + 0.03) + 2
                f[13] = subject?.coverage(at: MaskPoint(x: (Double(x) + 0.5) / Double(w), y: down)) ?? 0
                f[14] = a * a + b * b
                result[i] = chance(of: &f)
            }
        }
        return result
    }

    /// Logistic regression on the measurements, their squares and their products.
    private static func chance(of f: inout [Double]) -> Double {
        let n = f.count
        for i in 0..<n { f[i] = (f[i] - mean[i]) / spreadOf[i] }
        var z = weights[weights.count - 1], k = 2 * n
        for i in 0..<n {
            z += f[i] * (weights[i] + f[i] * weights[n + i])
            for j in (i + 1)..<max(n, i + 1) {
                z += f[i] * f[j] * weights[k]
                k += 1
            }
        }
        return 1 / (1 + exp(-min(12, max(-12, z))))
    }

    /// Blends the squares' hints into one value for every pixel.
    private static func spread(_ hints: [SkyHint], grid: (side: Int, columns: [Int], rows: [Int]),
                               width: Int, height: Int, w: Int, h: Int) -> (sky: [Double], ground: [Double]) {
        func weights(_ starts: [Int], _ length: Int, _ count: Int) -> [[Double]] {
            let reach = 0.5 * Double(grid.side) / Double(length)
            return (0..<count).map { n in
                let at = (Double(n) + 0.5) / Double(count)
                return starts.map { start in
                    let d = (at - (Double(start) + Double(grid.side) / 2) / Double(length)) / reach
                    return exp(-0.5 * d * d / 0.35)
                }
            }
        }
        let across = weights(grid.columns, width, w), down = weights(grid.rows, height, h), n = grid.columns.count
        var sky = [Double](repeating: 0, count: w * h), ground = sky
        for y in 0..<h {
            // Weights separate, so combine the rows once for each line of pixels.
            var line = [(sky: Double, ground: Double, mass: Double)](repeating: (0, 0, 0), count: n)
            for (j, weight) in down[y].enumerated() {
                for i in 0..<n {
                    line[i].sky += weight * hints[j * n + i].sky
                    line[i].ground += weight * hints[j * n + i].ground
                    line[i].mass += weight
                }
            }
            for x in 0..<w {
                var s = 0.0, g = 0.0, mass = 0.0
                for (i, weight) in across[x].enumerated() {
                    s += weight * line[i].sky
                    g += weight * line[i].ground
                    mass += weight * line[i].mass
                }
                sky[y * w + x] = s / mass
                ground[y * w + x] = g / mass
            }
        }
        return (sky, ground)
    }

    private static func texture(_ l: [Double], w: Int, h: Int, radius: Int) -> [Double] {
        let mean = blurred(l, w: w, h: h, rx: radius, ry: radius)
        let square = blurred(l.map { $0 * $0 }, w: w, h: h, rx: radius, ry: radius)
        return mean.indices.map { log(max(square[$0] - mean[$0] * mean[$0], 0).squareRoot() + 0.004) + 3 }
    }

    // MARK: - The outline

    /// Minimises Σ w(aᵢ − aⱼ)² over neighbours + Σ u(aᵢ − pᵢ)². Neighbours with the same colour are tied tightly
    /// and confident pixels hold their value. Both terms are convex, so conjugate gradients reach the one answer.
    private static func smooth(_ p: [Double], along photo: Lab) -> [Double] {
        let w = photo.width, h = photo.height, count = w * h
        let pull = p.map { chance in 0.05 * ((2 * abs(chance - 0.5)) * (2 * abs(chance - 0.5)) + 0.02) }
        var right = [Double](repeating: 0, count: count), down = right, diagonal = pull
        func tie(_ i: Int, _ j: Int) -> Double {
            let dl = photo.l[i] - photo.l[j], da = 1.2 * (photo.a[i] - photo.a[j]), db = 1.2 * (photo.b[i] - photo.b[j])
            return exp(-150 * (dl * dl + da * da + db * db)) + 1e-4
        }
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                if x + 1 < w { right[i] = tie(i, i + 1); diagonal[i] += right[i]; diagonal[i + 1] += right[i] }
                if y + 1 < h { down[i] = tie(i, i + w); diagonal[i] += down[i]; diagonal[i + w] += down[i] }
            }
        }
        func apply(_ a: [Double]) -> [Double] {
            var out = [Double](repeating: 0, count: count)
            for i in 0..<count {
                out[i] += pull[i] * a[i]
                if right[i] != 0 { let d = right[i] * (a[i] - a[i + 1]); out[i] += d; out[i + 1] -= d }
                if down[i] != 0 { let d = down[i] * (a[i] - a[i + w]); out[i] += d; out[i + w] -= d }
            }
            return out
        }
        var a = p, r = apply(p), z = r, q = r, size = 0.0
        for i in 0..<count {
            r[i] = pull[i] * p[i] - r[i]
            z[i] = r[i] / diagonal[i]
            q[i] = z[i]
            size += r[i] * z[i]
        }
        for _ in 0..<200 where size > 1e-10 {
            let image = apply(q)
            var along = 0.0
            for i in 0..<count { along += q[i] * image[i] }
            let step = size / along
            var next = 0.0
            for i in 0..<count {
                a[i] += step * q[i]
                r[i] -= step * image[i]
                z[i] = r[i] / diagonal[i]
                next += r[i] * z[i]
            }
            for i in 0..<count { q[i] = z[i] + next / size * q[i] }
            size = next
        }
        return a
    }

    /// Keeps connected parts that reach the top edge, and enclosed parts the model is sure of.
    private static func keepSky(_ a: inout [Double], chance: [Double], w: Int, h: Int) {
        var seen = [Bool](repeating: false, count: a.count), keep = seen
        for start in a.indices where a[start] > 0.5 && !seen[start] {
            var part = [start], next = 0, sum = 0.0
            seen[start] = true
            while next < part.count {
                let i = part[next], x = i % w
                next += 1
                sum += chance[i]
                for j in [i - w, i + w, x > 0 ? i - 1 : -1, x + 1 < w ? i + 1 : -1]
                where a.indices.contains(j) && a[j] > 0.5 && !seen[j] {
                    seen[j] = true
                    part.append(j)
                }
            }
            guard Double(part.count) > 0.002 * Double(a.count),
                  start < w || sum / Double(part.count) > 0.8 else { continue }
            for i in part { keep[i] = true }
        }
        // One pixel more keeps the soft edge of each kept part.
        for y in 0..<h {
            for x in 0..<w {
                let near = (max(0, y - 1)...min(h - 1, y + 1)).contains { row in
                    (max(0, x - 1)...min(w - 1, x + 1)).contains { keep[row * w + $0] }
                }
                if !near { a[y * w + x] = 0 }
            }
        }
    }

    private static func enlarged(_ a: [Double], w: Int, h: Int, to size: MaskRasterSize) -> [Double] {
        var out = [Double](repeating: 0, count: size.width * size.height)
        for y in 0..<size.height {
            let v = min(Double(h - 1), max(0, (Double(y) + 0.5) * Double(h) / Double(size.height) - 0.5))
            let y0 = Int(v), y1 = min(h - 1, y0 + 1), ty = v - Double(y0)
            for x in 0..<size.width {
                let u = min(Double(w - 1), max(0, (Double(x) + 0.5) * Double(w) / Double(size.width) - 0.5))
                let x0 = Int(u), x1 = min(w - 1, x0 + 1), tx = u - Double(x0)
                let upper = a[y0 * w + x0] * (1 - tx) + a[y0 * w + x1] * tx
                let lower = a[y1 * w + x0] * (1 - tx) + a[y1 * w + x1] * tx
                out[y * size.width + x] = min(1, max(0, ((upper * (1 - ty) + lower * ty) - 0.5) * 3 + 0.5))
            }
        }
        return out
    }

    /// The guided filter of He, Sun and Tang with a colour guide: the outline follows the photo's own edges.
    private static func fit(_ p: [Double], to photo: Lab) throws -> [Double] {
        let w = photo.width, h = photo.height, guide = [photo.l, photo.a, photo.b], ridge = 4e-4
        func mean(_ v: [Double]) -> [Double] { blurred(v, w: w, h: h, rx: 5, ry: 5) }
        func product(_ x: [Double], _ y: [Double]) -> [Double] { x.indices.map { x[$0] * y[$0] } }
        let mp = mean(p), m = guide.map(mean)
        let shared = guide.map { mean(product($0, p)) }
        try Task.checkCancellation()
        let pairs = [(0, 0), (0, 1), (0, 2), (1, 1), (1, 2), (2, 2)].map { mean(product(guide[$0.0], guide[$0.1])) }
        try Task.checkCancellation()
        var slope = [[Double]](repeating: [Double](repeating: 0, count: p.count), count: 3), offset = mp
        for i in p.indices {
            let x = m[0][i], y = m[1][i], z = m[2][i]
            let a = pairs[0][i] - x * x + ridge, b = pairs[1][i] - x * y, c = pairs[2][i] - x * z
            let d = pairs[3][i] - y * y + ridge, e = pairs[4][i] - y * z, f = pairs[5][i] - z * z + ridge
            let u = shared[0][i] - x * mp[i], v = shared[1][i] - y * mp[i], t = shared[2][i] - z * mp[i]
            // The inverse of a symmetric 3 × 3 matrix. The ridge keeps it positive definite.
            let A = d * f - e * e, B = c * e - b * f, C = b * e - c * d
            let determinant = a * A + b * B + c * C
            let s0 = (A * u + B * v + C * t) / determinant
            let s1 = (B * u + (a * f - c * c) * v + (b * c - a * e) * t) / determinant
            let s2 = (C * u + (b * c - a * e) * v + (a * d - b * b) * t) / determinant
            slope[0][i] = s0
            slope[1][i] = s1
            slope[2][i] = s2
            offset[i] = mp[i] - s0 * x - s1 * y - s2 * z
        }
        try Task.checkCancellation()
        let slopes = slope.map(mean), offsets = mean(offset)
        return p.indices.map { i in
            let value = slopes[0][i] * guide[0][i] + slopes[1][i] * guide[1][i] + slopes[2][i] * guide[2][i] + offsets[i]
            return min(1, max(0, (value - 0.15) / 0.7))
        }
    }

    // MARK: - Pixels

    /// CIE L*a*b* from sRGB (D65), divided by 100, 60 and 60.
    private struct Lab {
        let width: Int, height: Int
        private(set) var l: [Double], a: [Double], b: [Double]

        /// Averages the encoded pixels each output pixel covers.
        init(rgba: [UInt8], width: Int, height: Int, reducedTo w: Int, _ h: Int) {
            self.width = w
            self.height = h
            l = Array(repeating: 0, count: w * h)
            a = l
            b = l
            let across = Self.shares(width, w), down = Self.shares(height, h)
            let table = (0...1020).map { step -> Double in
                let v = Double(step) / 1020
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            func linear(_ v: Double) -> Double {
                let at = v * 4, i = min(1019, Int(at))
                return table[i] + (table[i + 1] - table[i]) * (at - Double(i))
            }
            func curve(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16 / 116 }
            for y in 0..<h {
                for x in 0..<w {
                    var red = 0.0, green = 0.0, blue = 0.0
                    for (row, wy) in down[y] {
                        for (column, wx) in across[x] {
                            let i = (row * width + column) * 4, weight = wx * wy
                            red += weight * Double(rgba[i])
                            green += weight * Double(rgba[i + 1])
                            blue += weight * Double(rgba[i + 2])
                        }
                    }
                    let r = linear(red), g = linear(green), b = linear(blue)
                    let fx = curve((0.412453 * r + 0.357580 * g + 0.180423 * b) / 0.950456)
                    let light = 0.212671 * r + 0.715160 * g + 0.072169 * b, fy = curve(light)
                    let fz = curve((0.019334 * r + 0.119193 * g + 0.950227 * b) / 1.088754)
                    let i = y * w + x
                    l[i] = light > 0.008856 ? (116 * fy - 16) / 100 : 9.033 * light
                    a[i] = 500 * (fx - fy) / 60
                    self.b[i] = 200 * (fy - fz) / 60
                }
            }
        }

        private static func shares(_ length: Int, _ count: Int) -> [[(Int, Double)]] {
            let step = Double(length) / Double(count)
            return (0..<count).map { n in
                let low = Double(n) * step, high = low + step
                let covered = (Int(low)...min(length - 1, max(Int(low), Int(high.rounded(.up)) - 1))).map { i in
                    (i, max(0, min(high, Double(i + 1)) - max(low, Double(i))))
                }
                let total = covered.reduce(0) { $0 + $1.1 }
                return covered.map { ($0.0, $0.1 / total) }
            }
        }
    }

    /// A box average that mirrors the picture at its edges.
    private static func blurred(_ v: [Double], w: Int, h: Int, rx: Int, ry: Int) -> [Double] {
        func pass(_ v: [Double], length: Int, lines: Int, step: Int, next: Int, r: Int) -> [Double] {
            guard r > 0 else { return v }
            var out = v
            let share = 1 / Double(2 * r + 1)
            func mirrored(_ i: Int) -> Int {
                let held = i < 0 ? -i : i >= length ? 2 * length - 2 - i : i
                return min(length - 1, max(0, held))
            }
            v.withUnsafeBufferPointer { source in
                out.withUnsafeMutableBufferPointer { target in
                    for line in 0..<lines {
                        let first = line * next
                        var sum = 0.0
                        for i in -r...r { sum += source[first + mirrored(i) * step] }
                        for i in 0..<length {
                            target[first + i * step] = sum * share
                            sum += source[first + mirrored(i + r + 1) * step] - source[first + mirrored(i - r) * step]
                        }
                    }
                }
            }
            return out
        }
        let across = pass(v, length: w, lines: h, step: 1, next: w, r: rx)
        return pass(across, length: h, lines: w, step: w, next: 1, r: ry)
    }

    // MARK: - The model
    // Fitted on 16 December 2026 to 83 of the pictures that come with macOS, 39 of them with a marked sky.

    private static let mean: [Double] = [
        0.47227, -0.00622, 0.01139, -0.76197, -0.09234, -0.00245, 0.3509, 0.34035, 0.21157, 1.2942, 0.55178, -0.0024,
        0.98869, 0.14906, 0.15455
    ]
    private static let spreadOf: [Double] = [
        0.26125, 0.17972, 0.3494, 1.0375, 1.0269, 0.57789, 0.32235, 0.30658, 0.21714, 1.1415, 1.4286, 0.57803,
        0.88065, 0.35382, 0.26518
    ]
    /// Measurements, their squares, their products in order, then the constant.
    private static let weights: [Double] = [
        0.5044, 0.08561, -0.09244, -0.25455, -0.13896, -0.45106, 0.37608, 0.49034, -0.29157, -0.51055, -0.4042, 0.27673,
        -0.2845, -0.13198, 0.03101, 0.0563, -0.11321, 0.10484, 0.08089, 0.06253, -0.06318, 0.08405, 0.05299, -0.00548,
        0.19295, 0.02494, -0.02749, 0.0778, -0.28364, -0.09206, -0.03389, 0.07334, 0.02174, 0.08143, -0.11583, 0.15436,
        0.12154, 0.04955, -0.00702, -0.02401, 0.02218, 0.19177, -0.13849, -0.08615, 0.07461, 0.0185, 0.02888, -0.0553,
        0.04869, 0.05135, 0.04576, -0.05552, -0.01111, -0.01662, 0.03566, -0.08055, -0.02253, -0.0598, -0.01225, 0.03136,
        -0.21294, -0.09363, 0.17869, -0.05522, 0.0058, 0.08421, -0.08321, 0.04194, -0.24289, 0.01707, 0.06314, -0.01531,
        -0.04616, 0.0504, 0.06851, 0.03722, -0.00697, 0.00045, 0.01068, -0.07245, 0.06776, -0.01794, -0.04088, 0.01648,
        0.04059, 0.03582, 0.04506, 0.00592, -0.03827, -0.0343, 0.09514, 0.07394, 0.05094, 0.03765, -0.04225, -0.0063,
        -0.00424, 0.08974, 0.13897, 0.03365, -0.01178, 0.07842, 0.1561, 0.12052, 0.04842, -0.06156, -0.01281, -0.0558,
        0.00715, 0.11627, 0.10241, -0.00859, -0.11089, -0.06999, -0.04712, -0.02694, -0.05255, 0.02772, 0.12715, 0.02768,
        0.09219, -0.01951, 0.11288, 0.08123, 0.16695, -0.02311, 0.08274, 0.02428, 0.10932, 0.14606, -0.06371, 0.02485,
        0.00973, -0.01257, -0.06216, -1.4929
    ]
}
