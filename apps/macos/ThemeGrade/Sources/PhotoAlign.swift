import Foundation
import simd
import ThemeGradeCore

/// Lines up two photos of one scene by zoom and shift, from their brightness alone (N25).
///
/// Both photos become log₂ brightness at 1, 1/2, 1/4 and 1/8 size. On the smallest, every zoom from 0.55 to 1.8 and
/// every shift that leaves enough overlap is scored by normalised correlation, which ignores a difference in exposure or
/// contrast between the two. The best few are refined at each larger size with nearby zooms and shifts.
enum PhotoAlign {
    struct Plane {
        let width: Int
        let height: Int
        let values: [Float]
    }

    /// Where the second photo sits in the first: a pixel at p in the first shows what (p − shift + 0.5) / zoom − 0.5
    /// shows in the second, in full-size pixels.
    struct Placement: Equatable {
        var zoom: Double
        var shift: SIMD2<Double>
        var score: Double
    }

    static let coarseZooms: [Double] = (0...15).map { 0.55 * pow(1.082, Double($0)) }
    static let levels = 4
    static let keep = 3

    /// Log₂ brightness from the lines, with unreadable pixels set to the photo's median.
    static func plane(_ lines: [SIMD3<Double>?], width: Int, height: Int) -> Plane {
        let readable = lines.compactMap { $0?.x }
        let fill = readable.isEmpty ? 0 : Float(EvenOut.median(readable))
        return Plane(width: width, height: height, values: lines.map { $0.map { Float($0.x) } ?? fill })
    }

    static func half(_ plane: Plane) -> Plane {
        let width = max(1, plane.width / 2), height = max(1, plane.height / 2)
        var values = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let a = (2 * y) * plane.width + 2 * x, b = min(2 * y + 1, plane.height - 1) * plane.width + 2 * x
                let right = min(1, plane.width - 1 - 2 * x)
                values[y * width + x] = (plane.values[a] + plane.values[a + right] + plane.values[b] + plane.values[b + right]) / 4
            }
        }
        return Plane(width: width, height: height, values: values)
    }

    /// The plane at `scale` times its size, read between pixels.
    static func resized(_ plane: Plane, scale: Double) -> Plane {
        let width = max(2, Int((Double(plane.width) * scale).rounded())), height = max(2, Int((Double(plane.height) * scale).rounded()))
        var values = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let sy = min(Double(plane.height - 1), max(0, (Double(y) + 0.5) / scale - 0.5))
            let y0 = min(plane.height - 2, Int(sy)), fy = Float(sy - Double(y0))
            for x in 0..<width {
                let sx = min(Double(plane.width - 1), max(0, (Double(x) + 0.5) / scale - 0.5))
                let x0 = min(plane.width - 2, Int(sx)), fx = Float(sx - Double(x0))
                let i = y0 * plane.width + x0
                let top = plane.values[i] * (1 - fx) + plane.values[i + 1] * fx
                let bottom = plane.values[i + plane.width] * (1 - fx) + plane.values[i + plane.width + 1] * fx
                values[y * width + x] = top * (1 - fy) + bottom * fy
            }
        }
        return Plane(width: width, height: height, values: values)
    }

    static func pyramid(_ plane: Plane) -> [Plane] {
        var result = [plane]
        while result.count < levels, let last = result.last, last.width >= 16, last.height >= 16 { result.append(half(last)) }
        return result
    }

    /// The normalised correlation of the first plane with the second placed at (dx, dy) in the first's pixels, over their
    /// overlap; nil when the overlap is smaller than `minimum` pixels or flat.
    static func correlation(_ first: Plane, _ second: Plane, dx: Int, dy: Int, minimum: Int) -> Double? {
        let x0 = max(0, dx), x1 = min(first.width, second.width + dx)
        let y0 = max(0, dy), y1 = min(first.height, second.height + dy)
        guard x1 > x0, y1 > y0, (x1 - x0) * (y1 - y0) >= minimum else { return nil }
        var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0
        first.values.withUnsafeBufferPointer { a in
            second.values.withUnsafeBufferPointer { b in
                for y in y0..<y1 {
                    let rowA = y * first.width, rowB = (y - dy) * second.width - dx
                    var ra: Float = 0, rb: Float = 0, raa: Float = 0, rbb: Float = 0, rab: Float = 0
                    for x in x0..<x1 {
                        let u = a[rowA + x], v = b[rowB + x]
                        ra += u; rb += v; raa += u * u; rbb += v * v; rab += u * v
                    }
                    sa += Double(ra); sb += Double(rb); saa += Double(raa); sbb += Double(rbb); sab += Double(rab)
                }
            }
        }
        let n = Double((x1 - x0) * (y1 - y0))
        let va = saa - sa * sa / n, vb = sbb - sb * sb / n
        guard va > 1e-6 * n, vb > 1e-6 * n else { return nil }
        return (sab - sa * sb / n) / (va * vb).squareRoot()
    }

    /// The best placements, best first, each refined down to full size.
    static func align(_ first: Plane, _ second: Plane, minimumOverlap: Double) -> [Placement] {
        let firsts = pyramid(first), seconds = pyramid(second)
        let top = min(firsts.count, seconds.count) - 1
        func search(level: Int, zooms: [Double], shifts: (Double) -> [SIMD2<Int>]) -> [(zoom: Double, shift: SIMD2<Int>, score: Double)] {
            let f = firsts[level], minimum = max(20, Int(minimumOverlap * Double(f.width * f.height)))
            var found: [(zoom: Double, shift: SIMD2<Int>, score: Double)] = []
            for zoom in zooms {
                let s = resized(seconds[level], scale: zoom)
                for shift in shifts(zoom) {
                    if let score = correlation(f, s, dx: shift.x, dy: shift.y, minimum: minimum) { found.append((zoom, shift, score)) }
                }
            }
            return found
        }
        // Every shift on the smallest size; keep the best few that are not next to each other.
        let f = firsts[top], all = search(level: top, zooms: coarseZooms) { zoom in
            let sw = Int((Double(seconds[top].width) * zoom).rounded()), sh = Int((Double(seconds[top].height) * zoom).rounded())
            return (-(sh - 1)...(f.height - 1)).flatMap { y in (-(sw - 1)...(f.width - 1)).map { SIMD2($0, y) } }
        }.sorted { $0.score > $1.score }
        var chosen: [(zoom: Double, shift: SIMD2<Int>, score: Double)] = []
        for candidate in all where chosen.count < keep {
            let near = chosen.contains { abs(log($0.zoom / candidate.zoom)) < 0.1 && simd_reduce_max(simd_abs($0.shift &- candidate.shift)) <= 2 }
            if !near { chosen.append(candidate) }
        }
        // Each one refined at every larger size: shifts doubled, then nearby shifts and zooms tried.
        let steps: [[Double]] = [[0.96, 1, 1.04], [0.98, 1, 1.02], [0.99, 1, 1.01]]
        return chosen.map { start in
            var best = start
            for level in stride(from: top - 1, through: 0, by: -1) {
                let centre = best.shift &* 2, step = steps[min(steps.count - 1, top - 1 - level)]
                let refined = search(level: level, zooms: step.map { best.zoom * $0 }) { _ in
                    (-2...2).flatMap { y in (-2...2).map { centre &+ SIMD2($0, y) } }
                }
                if let better = refined.max(by: { $0.score < $1.score }) { best = better } else { best.shift = centre }
            }
            return Placement(zoom: best.zoom, shift: SIMD2(Double(best.shift.x), Double(best.shift.y)), score: best.score)
        }
    }
}
