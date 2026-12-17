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
        return try warped(a, b, target, warp, translation: translation)
    }

    private static func warped(_ a: Frame, _ b: Frame, _ target: Plane, _ warp: Matrix, translation: SIMD2<Int>? = nil) throws -> Result? {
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
    private struct Plane: Sendable {
        let w: Int, h: Int
        let luma: [Float]

        init(_ frame: Frame) throws { try self.init(frame.luma, width: frame.width, height: frame.height) }

        init(_ l: [Float], width: Int, height: Int) throws {
            w = width
            h = height
            var filtered = [Float](repeating: -1, count: l.count)
            for y in 1..<(h - 1) {
                try Task.checkCancellation()
                for i in (y * w + 1)..<(y * w + w - 1) {
                    if l[i] < 0 || l[i - 1] < 0 || l[i + 1] < 0 || l[i - w] < 0 || l[i + w] < 0 { continue }
                    filtered[i] = (4 * l[i] + l[i - 1] + l[i + 1] + l[i - w] + l[i + w]) * 0.125
                }
            }
            luma = filtered
        }

        func taps(_ p: Point) -> (i: Int, fx: Double, fy: Double)? {
            guard p.x >= 0, p.y >= 0, p.x < Double(w - 1), p.y < Double(h - 1) else { return nil }
            let x = Int(p.x), y = Int(p.y)
            let i = y * w + x
            guard luma[i] >= 0, luma[i + 1] >= 0, luma[i + w] >= 0, luma[i + w + 1] >= 0 else { return nil }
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

        struct Feature: Sendable {
            let location: Point
            let values: SIMD64<Float>
            let signs: UInt64
        }

        /// One corner per cell. On the source, exclude held-out 32 px blocks
        /// including the filter footprint before proposing any geometry.
        func features(source: Bool) throws -> [Feature] {
            let cell = max(8, Int((Double(w * h) / 1250).squareRoot().rounded(.up)))
            let rows = Array(stride(from: 6, to: h - 6, by: cell))
            try Task.checkCancellation()
            return inParallel(rows.count) { row in
                var answer: [Feature] = []
                let sy = rows[row]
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
                return answer
            }.flatMap { $0 }
        }
    }

    private static func training(_ x: Int, _ y: Int) -> Bool {
        (x / 32 + 2 * (y / 32)) % 5 != 0 && (5...26).contains(x % 32) && (5...26).contains(y % 32)
    }

    private struct Pair: Sendable {
        let p: Point, q: Point
    }

    /// Every index on several threads, with the answers in order.
    static func inParallel<T: Sendable>(_ count: Int, _ work: @Sendable (Int) -> T) -> [T] {
        var answers = [T?](repeating: nil, count: count)
        answers.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer.baseAddress
            DispatchQueue.concurrentPerform(iterations: count) { slots?[$0] = work($0) }
        }
        return answers.map { $0! }
    }

    private static func pairFeatures(_ a: Plane, _ b: Plane) throws -> [Pair] {
        let left = try a.features(source: true), right = try b.features(source: false)
        try Task.checkCancellation()
        let share = 64
        return inParallel((left.count + share - 1) / share) {
            paired(left[($0 * share)..<min(left.count, ($0 + 1) * share)], right)
        }.flatMap { $0 }
    }

    private static func paired(_ left: ArraySlice<Plane.Feature>, _ right: [Plane.Feature]) -> [Pair] {
        var matches: [Pair] = []
        for source in left {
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

    /// A finished picture is often cropped and then saved at another size, so its detail is larger or smaller than the
    /// photo's (N20). Small copies are compared at several enlargements, and the one that most places agree on says where
    /// to start. Larger copies at the same enlargement then settle it. `validated` still has to agree at full size.
    static func rescaled(_ a: Frame, _ b: Frame) throws -> Result? {
        let photo = Shrinker(a), finished = Shrinker(b)
        let longest = Double(max(a.width, a.height)), other = Double(max(b.width, b.height))
        // Copies only ever shrink, so a small reference asks for a smaller copy of the photo.
        let first = min(1, 480 / longest, other / longest)
        guard let small = try photo.plane(first) else { return nil }
        let left = try small.features(source: false)
        guard left.count >= 12 else { return nil }
        // How much larger the detail looks than when both pictures are the same size.
        let enlargements = (-4...6).map { pow(1.08, Double($0)) }
        try Task.checkCancellation()
        let found = inParallel(enlargements.count) { i -> (plane: Plane, inliers: [Pair])? in
            guard let plane = try? finished.plane(first * longest / (enlargements[i] * other)),
                  let right = try? plane.features(source: false) else { return nil }
            return (plane, agreeing(paired(left[...], right)))
        }.compactMap { $0 }
        guard let best = found.max(by: { $0.inliers.count < $1.inliers.count }), best.inliers.count >= 10,
              let start = similarity(best.inliers) else { return nil }
        var warp = enlarged(start, from: (small, best.plane), to: (a, b))
        for edge in [first * longest, 800, longest] where edge <= longest {
            let ratio = (warp[0][0] + warp[1][1]) / 2
            guard let source = try photo.plane(edge / longest), let target = try finished.plane(edge / longest / ratio) else { continue }
            var local = shrunk(warp, from: (a, b), to: (source, target))
            for _ in 0..<2 {
                guard let next = try refine(local, source, target) else { break }
                local = next
                warp = enlarged(local, from: (source, target), to: (a, b))
            }
        }
        // One picture may hold far more pixels than the other. Averaging it first keeps the colour pairs fair.
        let ratio = (warp[0][0] + warp[1][1]) / 2
        var (source, reference) = (a, b)
        if ratio < 0.8, let less = try a.averaged(by: ratio) { source = less }
        if ratio > 1.3, let less = try b.averaged(by: 1 / ratio) { reference = less }
        warp = moved(warp, (Double(source.width) / Double(a.width), Double(source.height) / Double(a.height)),
                     (Double(reference.width) / Double(b.width), Double(reference.height) / Double(b.height)))
        return try warped(source, reference, Plane(reference), warp)
    }

    private static func enlarged(_ warp: Matrix, from planes: (Plane, Plane), to frames: (Frame, Frame)) -> Matrix {
        moved(warp, (Double(frames.0.width) / Double(planes.0.w), Double(frames.0.height) / Double(planes.0.h)),
              (Double(frames.1.width) / Double(planes.1.w), Double(frames.1.height) / Double(planes.1.h)))
    }

    private static func shrunk(_ warp: Matrix, from frames: (Frame, Frame), to planes: (Plane, Plane)) -> Matrix {
        moved(warp, (Double(planes.0.w) / Double(frames.0.width), Double(planes.0.h) / Double(frames.0.height)),
              (Double(planes.1.w) / Double(frames.1.width), Double(planes.1.h) / Double(frames.1.height)))
    }

    /// The same motion after both pictures change size. Pixel centres are whole numbers, so a resize moves them a little.
    private static func moved(_ warp: Matrix, _ source: (Double, Double), _ target: (Double, Double)) -> Matrix {
        func resize(_ by: (Double, Double)) -> Matrix {
            Matrix(rows: [SIMD3(by.0, 0, (by.0 - 1) / 2), SIMD3(0, by.1, (by.1 - 1) / 2), SIMD3(0, 0, 1)])
        }
        let result = resize(target) * warp * resize(source).inverse
        return result * (1 / result[2][2])
    }

    /// Averages over any rectangle in constant time, from running sums.
    private struct Shrinker: Sendable {
        let w: Int, h: Int
        private let light: [Double], missing: [Int32]

        init(_ frame: Frame) {
            w = frame.width
            h = frame.height
            var light = [Double](repeating: 0, count: (w + 1) * (h + 1)), missing = [Int32](repeating: 0, count: light.count)
            for y in 0..<h {
                var row = 0.0, gaps: Int32 = 0
                for x in 0..<w {
                    let value = frame.luma[y * w + x]
                    if value < 0 { gaps += 1 } else { row += Double(value) }
                    let i = (y + 1) * (w + 1) + x + 1
                    light[i] = light[i - w - 1] + row
                    missing[i] = missing[i - w - 1] + gaps
                }
            }
            self.light = light
            self.missing = missing
        }

        func plane(_ scale: Double) throws -> Plane? {
            let width = min(w, Int((Double(w) * scale).rounded())), height = min(h, Int((Double(h) * scale).rounded()))
            guard min(width, height) >= 32 else { return nil }
            let columns = (0...width).map { Double($0) * Double(w) / Double(width) }
            func sum(_ x: Double, _ y: Double) -> Double {
                let i = min(w - 1, Int(x)), j = min(h - 1, Int(y)), k = j * (w + 1) + i
                let u = x - Double(i), v = y - Double(j)
                return (light[k] * (1 - u) + light[k + 1] * u) * (1 - v) + (light[k + w + 1] * (1 - u) + light[k + w + 2] * u) * v
            }
            func gaps(_ x: Int, _ y: Int) -> Int32 { missing[y * (w + 1) + x] }
            var output = [Float](repeating: -1, count: width * height)
            for y in 0..<height {
                let top = Double(y) * Double(h) / Double(height), bottom = Double(y + 1) * Double(h) / Double(height)
                let (t, b) = (Int(top), min(h, Int(bottom.rounded(.up))))
                for x in 0..<width {
                    let (l, r) = (Int(columns[x]), min(w, Int(columns[x + 1].rounded(.up))))
                    // A partly transparent average can't be compared.
                    guard gaps(r, b) - gaps(l, b) - gaps(r, t) + gaps(l, t) == 0 else { continue }
                    let total = sum(columns[x + 1], bottom) - sum(columns[x], bottom) - sum(columns[x + 1], top) + sum(columns[x], top)
                    output[y * width + x] = Float(max(0, total / ((columns[x + 1] - columns[x]) * (bottom - top))))
                }
            }
            return try Plane(output, width: width, height: height)
        }
    }

    /// One size and one shift, which is all a crop can do.
    private static func similarity(_ pairs: [Pair]) -> Matrix? {
        guard pairs.count >= 2 else { return nil }
        let p = pairs.reduce(Point.zero) { $0 + $1.p } / Double(pairs.count)
        let q = pairs.reduce(Point.zero) { $0 + $1.q } / Double(pairs.count)
        var product = 0.0, size = 0.0
        for pair in pairs {
            product += simd_dot(pair.p - p, pair.q - q)
            size += simd_length_squared(pair.p - p)
        }
        guard size > 1 else { return nil }
        let scale = product / size
        guard (0.9...1.12).contains(scale) else { return nil }
        let shift = q - p * scale
        return Matrix(rows: [SIMD3(scale, 0, shift.x), SIMD3(0, scale, shift.y), SIMD3(0, 0, 1)])
    }

    /// The largest group of places that one size and one shift explain.
    private static func agreeing(_ pairs: [Pair]) -> [Pair] {
        guard pairs.count >= 10 else { return [] }
        var best: [Pair] = [], seed: UInt64 = 911
        for _ in 0..<400 {
            var two: [Pair] = []
            for _ in 0..<2 {
                seed = seed &* 6364136223846793005 &+ 1
                two.append(pairs[Int(seed >> 32) % pairs.count])
            }
            guard simd_distance_squared(two[0].p, two[1].p) > 900, let m = similarity(two) else { continue }
            let inliers = pairs.filter { simd_distance_squared(project(m, $0.p), $0.q) < 4 }
            if inliers.count > best.count { best = inliers }
        }
        return best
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
