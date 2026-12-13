import Foundation
import simd

extension ReferenceAlignment {
    typealias Point = SIMD2<Double>
    typealias Matrix = simd_double3x3

    static func project(_ m: Matrix, _ p: Point) -> Point {
        let q = m * SIMD3(p.x, p.y, 1)
        return Point(q.x, q.y) / q.z
    }

    /// Only reference samples are reprojected. The resulting LUT has no spatial inputs.
    static func projective(_ a: Frame, _ b: Frame, translation: SIMD2<Int>? = nil) throws -> Result? {
        guard min(a.width * a.height, b.width * b.height) * 2 >= max(a.width * a.height, b.width * b.height)
        else { return nil }
        let source = try Plane(a), target = try Plane(b)
        var warp: Matrix
        if let translation {
            warp = matrix_identity_double3x3
            warp.columns.2 = SIMD3(Double(translation.x), Double(translation.y), 1)
        } else {
            let matches = try pairFeatures(source, target)
            guard let initial = try consensus(matches, width: a.width, height: a.height) else { return nil }
            warp = initial
        }
        for _ in 0..<2 {
            guard let next = try refine(warp, source, target) else { return nil }
            warp = next
        }
        if let translation {
            // Reject tiny deviations caused by compression and small photometric changes.
            let estimated = project(warp, .zero)
            if simd_distance(estimated, Point(translation)) < 0.14 { return nil }
        }

        var pixels = [Float](repeating: 0, count: a.rgba.count)
        for y in 0..<a.height {
            try Task.checkCancellation()
            for x in 0..<a.width {
                let p = project(warp, Point(Double(x), Double(y)))
                guard let taps = target.taps(p) else { continue }
                let u = b.rgb(taps.i) * (1 - taps.fx) + b.rgb(taps.i + 1) * taps.fx
                let v = b.rgb(taps.i + b.width) * (1 - taps.fx) + b.rgb(taps.i + b.width + 1) * taps.fx
                let rgb = u * (1 - taps.fy) + v * taps.fy
                let j = (y * a.width + x) * 4
                for c in 0..<3 { pixels[j + c] = Float(rgb[c]) }
                pixels[j + 3] = 1
            }
        }
        guard let aligned = try Frame(pixels, a.width, a.height) else { return nil }
        return try validated(a, aligned, .zero, warp: warp)
    }

    /// A short low-pass filter reduces sensitivity to fractional sampling and noise.
    /// Negative entries and their bilinear footprints are excluded from every patch.
    private struct Plane {
        let w: Int, h: Int
        let luma: [Float]

        init(_ frame: Frame) throws {
            w = frame.width
            h = frame.height
            let l = frame.luma
            var filtered = [Float](repeating: -1, count: l.count)
            for y in 1..<(h - 1) {
                try Task.checkCancellation()
                for i in (y * w + 1)..<(y * w + w - 1) {
                    if min(l[i], l[i - 1], l[i + 1], l[i - w], l[i + w]) < 0 { continue }
                    filtered[i] = (4 * l[i] + l[i - 1] + l[i + 1] + l[i - w] + l[i + w]) * 0.125
                }
            }
            luma = filtered
        }

        func taps(_ p: Point) -> (i: Int, fx: Double, fy: Double)? {
            guard p.x >= 0, p.y >= 0, p.x < Double(w - 1), p.y < Double(h - 1) else { return nil }
            let x = Int(p.x), y = Int(p.y)
            let i = y * w + x
            guard min(luma[i], luma[i + 1], luma[i + w], luma[i + w + 1]) >= 0 else { return nil }
            return (i, p.x - Double(x), p.y - Double(y))
        }

        /// Extract an 8 × 8 contrast-normalised patch. The neighbourhood is
        /// centred on an integral tap at offset zero and spans offsets -4...3.
        func patch(_ p: Point, dx: Point = Point(1, 0), dy: Point = Point(0, 1)) -> SIMD64<Float>? {
            var values = SIMD64<Float>()
            for y in -4..<4 {
                for x in -4..<4 {
                    guard let (i, tx, ty) = taps(p + dx * Double(x) + dy * Double(y)) else { return nil }
                    let fx = Float(tx), fy = Float(ty)
                    let top = luma[i] + (luma[i + 1] - luma[i]) * fx
                    let bottom = luma[i + w] + (luma[i + w + 1] - luma[i + w]) * fx
                    values[(y + 4) * 8 + x + 4] = top + (bottom - top) * fy
                }
            }
            values -= SIMD64(repeating: values.sum() / 64)
            let energy = (values * values).sum()
            guard energy > 0.008 else { return nil }
            return values / energy.squareRoot()
        }

        struct Feature {
            let location: Point
            let values: SIMD64<Float>
            let signs: UInt64
        }

        /// One corner per cell. On the source, exclude held-out 32 px blocks
        /// including the filter footprint before proposing any geometry.
        func features(source: Bool) throws -> [Feature] {
            var answer: [Feature] = []
            let cell = max(8, Int((Double(w * h) / 1250).squareRoot().rounded(.up)))
            for sy in stride(from: 6, to: h - 6, by: cell) {
                try Task.checkCancellation()
                for sx in stride(from: 6, to: w - 6, by: cell) {
                    var best = 0.003, centre: Point?
                    for y in sy..<min(sy + cell, h - 6) {
                        for x in sx..<min(sx + cell, w - 6) {
                            if source && !training(x, y) { continue }
                            let i = y * w + x
                            var xx = 0.0, yy = 0.0, xy = 0.0
                            for j in [i, i - w, i + w, i - 1, i + 1] {
                                let gx = Double(luma[j + 1] - luma[j - 1])
                                let gy = Double(luma[j + w] - luma[j - w])
                                xx += gx * gx
                                yy += gy * gy
                                xy += gx * gy
                            }
                            let score = (xx * yy - xy * xy) / max(1e-9, xx + yy)
                            if score > best { best = score; centre = Point(Double(x), Double(y)) }
                        }
                    }
                    if let centre, let values = patch(centre) {
                        var signs: UInt64 = 0
                        for i in 0..<64 where values[i] > 0 { signs |= 1 << i }
                        answer.append(Feature(location: centre, values: values, signs: signs))
                    }
                }
            }
            return answer
        }
    }

    private static func training(_ x: Int, _ y: Int) -> Bool {
        (x / 32 + 2 * (y / 32)) % 5 != 0 && (5...26).contains(x % 32) && (5...26).contains(y % 32)
    }

    private struct Pair {
        let p: Point, q: Point
    }

    private static func pairFeatures(_ a: Plane, _ b: Plane) throws -> [Pair] {
        let left = try a.features(source: true), right = try b.features(source: false)
        var matches: [Pair] = []
        for source in left {
            try Task.checkCancellation()
            var best: Float = 0, next: Float = 0, candidate: Point?
            for target in right {
                // Coarse binary correlation rejects dissimilar patches without a dense dot product.
                guard (source.signs ^ target.signs).nonzeroBitCount <= 19 else { continue }
                let score = (source.values * target.values).sum()
                if score > best {
                    next = best
                    best = score
                    candidate = target.location
                } else if score > next { next = score }
            }
            if let candidate, best > 0.73, best - next > 0.055 {
                matches.append(Pair(p: source.location, q: candidate))
            }
        }
        return matches
    }

    /// Fit the eight free homography parameters in scaled pixel coordinates.
    /// Partial pivoting rejects collinear and nearly singular control sets.
    private static func solve(_ pairs: [Pair], width: Int, height: Int) -> Matrix? {
        guard pairs.count >= 4 else { return nil }
        let length = Double(max(width, height))
        var a = [SIMD8<Double>](repeating: .zero, count: 8), b = SIMD8<Double>()
        for pair in pairs {
            let p = pair.p / length, q = pair.q / length
            let u = SIMD8(p.x, p.y, 1, 0, 0, 0, -p.x * q.x, -p.y * q.x)
            let v = SIMD8(0, 0, 0, p.x, p.y, 1, -p.x * q.y, -p.y * q.y)
            for i in 0..<8 { a[i] += u * u[i] + v * v[i] }
            b += u * q.x + v * q.y
        }
        for j in 0..<8 {
            var pivot = j
            for i in j..<8 where abs(a[i][j]) > abs(a[pivot][j]) { pivot = i }
            guard abs(a[pivot][j]) > 1e-10 else { return nil }
            a.swapAt(j, pivot)
            let saved = b[j]
            b[j] = b[pivot]
            b[pivot] = saved
            b[j] /= a[j][j]
            a[j] /= a[j][j]
            for i in 0..<8 where i != j {
                b[i] -= b[j] * a[i][j]
                let row = a[j] * a[i][j]
                a[i] -= row
            }
        }
        let m = Matrix(rows: [SIMD3(b[0], b[1], b[2] * length), SIMD3(b[3], b[4], b[5] * length),
                              SIMD3(b[6] / length, b[7] / length, 1)])
        // Bound magnification, rotation, skew and denominator over the whole image.
        // Positive local area is mandatory. Reject reflections and horizon crossings.
        for x in [0, Double(width)] {
            for y in [0, Double(height)] {
                let p = Point(x, y), t = project(m, p)
                let dx = project(m, p + Point(1, 0)) - t
                let dy = project(m, p + Point(0, 1)) - t
                let z = (m * SIMD3(x, y, 1)).z
                guard (0.65...1.5).contains(z), (0.65...1.46).contains(dx.x),
                      (0.65...1.46).contains(dy.y), abs(dx.y) < 0.42, abs(dy.x) < 0.42,
                      dx.x * dy.y - dx.y * dy.x > 0.5 else { return nil }
            }
        }
        return m
    }

    /// Deterministic four-point hypotheses followed by an all-inlier refit.
    private static func consensus(_ pairs: [Pair], width: Int, height: Int) throws -> Matrix? {
        guard pairs.count >= 12 else { return nil }
        var best: [Pair] = [], seed: UInt64 = 377
        for iteration in 0..<192 {
            if iteration.isMultiple(of: 16) { try Task.checkCancellation() }
            var subset: [Pair] = []
            for _ in 0..<4 {
                seed = seed &* 6364136223846793005 &+ 1
                subset.append(pairs[Int(seed >> 32) % pairs.count])
            }
            guard let m = solve(subset, width: width, height: height) else { continue }
            let inliers = pairs.filter { simd_distance_squared(project(m, $0.p), $0.q) < 4 }
            if inliers.count > best.count { best = inliers }
        }
        guard best.count >= 12, best.count * 3 >= pairs.count else { return nil }
        return solve(best, width: width, height: height)
    }

    /// Locate the sub-pixel peak of patch correlations independently on each
    /// axis, then reject inconsistent displacements and fit the global motion.
    private static func refine(_ m: Matrix, _ a: Plane, _ b: Plane) throws -> Matrix? {
        var samples: [Pair] = []
        let step = max(8, Int((Double(a.w * a.h) / 550).squareRoot().rounded(.up)))
        for y in stride(from: 8, to: a.h - 8, by: step) {
            try Task.checkCancellation()
            for x in stride(from: 8, to: a.w - 8, by: step) where training(x, y) {
                let p = Point(Double(x), Double(y)), q = project(m, p)
                let dx = project(m, p + Point(1, 0)) - q
                let dy = project(m, p + Point(0, 1)) - q
                guard let from = a.patch(p) else { continue }
                func score(_ at: Point) -> Double {
                    guard let to = b.patch(at, dx: dx, dy: dy) else { return -1 }
                    return Double((from * to).sum())
                }
                let centre = score(q)
                guard centre > 0.76 else { continue }
                func subpixel(_ axis: Point) -> Double? {
                    let minus = score(q - axis), plus = score(q + axis)
                    let curvature = 2 * centre - minus - plus
                    guard min(minus, plus) > -1, curvature > 0.04 else { return nil }
                    let displacement = 0.5 * (plus - minus) / curvature
                    return abs(displacement) < 0.85 ? displacement : nil
                }
                guard let u = subpixel(Point(1, 0)), let v = subpixel(Point(0, 1)) else { continue }
                samples.append(Pair(p: p, q: q + Point(u, v)))
            }
        }
        guard samples.count >= 12, let fitted = solve(samples, width: a.w, height: a.h) else { return nil }
        let consistent = samples.filter { simd_distance_squared(project(fitted, $0.p), $0.q) < 0.25 }
        guard consistent.count * 3 >= samples.count * 2 else { return nil }
        return solve(consistent, width: a.w, height: a.h)
    }
}
