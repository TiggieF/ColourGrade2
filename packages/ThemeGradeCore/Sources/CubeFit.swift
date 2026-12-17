import Accelerate
import Foundation
import ThemeGradeContracts

/// Chooses a table's numbers so that reading between them follows a grade as closely as a table can.
///
/// Writing down the grade's own values is the obvious choice, and is worst where colours clip: the bend falls inside
/// a cell. So values are kept as they are before clipping, and then moved to lower the squared error at the grid
/// points and halfway between them. Where the right answer is black or white, going past it costs nothing, because
/// the app that reads the table cuts it off there. The problem is convex. An app that cuts the table's own values off
/// first shows about what the obvious table would.
enum CubeFit {
    /// Far enough past black and white for the bend, near enough that no app should object.
    static let range: ClosedRange<Float> = -0.5...1.5
    private static let passes = 12

    /// `sample` gives a grade's unclipped encoded RGBA for encoded RGBA pixels.
    static func table(size n: Int, sample: (_ grid: [Float], _ width: Int, _ height: Int) throws -> [Float]) throws -> CubeTable {
        let m = 2 * n - 1
        let wanted = try sample(grid(m), m * m, m)
        let share = squeezed([Float](repeating: 1, count: m * m * m), n)
        var channels: [[Float]] = []
        for channel in 0..<3 {
            let target = (0..<(m * m * m)).map { wanted[4 * $0 + channel] }
            channels.append(try solved(target, n, share))
        }
        var vertices = [Float](repeating: 0, count: n * n * n * 3)
        for channel in 0..<3 {
            for i in 0..<(n * n * n) { vertices[3 * i + channel] = channels[channel][i] }
        }
        return CubeTable(size: n, vertices: vertices)
    }

    private static func solved(_ target: [Float], _ n: Int, _ share: [Float]) throws -> [Float] {
        let m = 2 * n - 1
        // Where the right answer is white, anything above is right too, and the same for black.
        let most = target.map { $0 >= 1 ? Float.greatestFiniteMagnitude : max(0, $0) }
        let least = target.map { $0 <= 0 ? -Float.greatestFiniteMagnitude : min(1, $0) }
        var values = [Float](repeating: 0, count: n * n * n)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n { values[r + n * (g + n * b)] = target[2 * r + m * (2 * g + m * 2 * b)] }
            }
        }
        values = vDSP.clip(values, to: range)
        for _ in 0..<passes {
            try Task.checkCancellation()
            let now = spread(values, n)
            let nearest = vDSP.minimum(vDSP.maximum(now, least), most)
            let pull = squeezed(vDSP.subtract(nearest, now), n)
            // Each step is safe below 2, whatever the grade, because every point is an average of its corners.
            values = vDSP.clip(vDSP.add(values, vDSP.multiply(4.0 / 3, vDSP.divide(pull, share))), to: range)
        }
        return values
    }

    /// The table read at its own points and halfway between them: each axis in turn, red first.
    private static func spread(_ values: [Float], _ n: Int) -> [Float] {
        let m = 2 * n - 1
        var now = values
        // Blocks of `width` values sit next to each other along the axis being doubled.
        for (width, blocks) in [(1, n * n), (m, n), (m * m, 1)] {
            var next = [Float](repeating: 0, count: width * m * blocks)
            now.withUnsafeBufferPointer { from in
                next.withUnsafeMutableBufferPointer { to in
                    for block in 0..<blocks {
                        let a = from.baseAddress! + block * n * width, b = to.baseAddress! + block * m * width
                        var half: Float = 0.5
                        if width == 1 {
                            copy(n, a, 1, b, 2)
                            vDSP_vasm(a, 1, a + 1, 1, &half, b + 1, 2, vDSP_Length(n - 1))
                            continue
                        }
                        for i in 0..<n { copy(width, a + i * width, 1, b + 2 * i * width, 1) }
                        for i in 0..<(n - 1) {
                            vDSP_vasm(a + i * width, 1, a + (i + 1) * width, 1, &half, b + (2 * i + 1) * width, 1, vDSP_Length(width))
                        }
                    }
                }
            }
            now = next
        }
        return now
    }

    /// The opposite of `spread`: what each corner is given by the points it helps to make.
    private static func squeezed(_ values: [Float], _ n: Int) -> [Float] {
        let m = 2 * n - 1
        var now = values
        for (width, blocks) in [(m * m, 1), (m, n), (1, n * n)] {
            var next = [Float](repeating: 0, count: width * n * blocks)
            now.withUnsafeBufferPointer { from in
                next.withUnsafeMutableBufferPointer { to in
                    for block in 0..<blocks {
                        let a = from.baseAddress! + block * m * width, b = to.baseAddress! + block * n * width
                        var half: Float = 0.5
                        if width == 1 {
                            copy(n, a, 2, b, 1)
                            vDSP_vsma(a + 1, 2, &half, b, 1, b, 1, vDSP_Length(n - 1))
                            vDSP_vsma(a + 1, 2, &half, b + 1, 1, b + 1, 1, vDSP_Length(n - 1))
                            continue
                        }
                        for i in 0..<n {
                            let out = b + i * width
                            copy(width, a + 2 * i * width, 1, out, 1)
                            if i > 0 { vDSP_vsma(a + (2 * i - 1) * width, 1, &half, out, 1, out, 1, vDSP_Length(width)) }
                            if i < n - 1 { vDSP_vsma(a + (2 * i + 1) * width, 1, &half, out, 1, out, 1, vDSP_Length(width)) }
                        }
                    }
                }
            }
            now = next
        }
        return now
    }

    private static func copy(_ count: Int, _ from: UnsafePointer<Float>, _ fromStep: Int, _ to: UnsafeMutablePointer<Float>, _ toStep: Int) {
        vDSP_mmov(from, to, 1, vDSP_Length(count), vDSP_Length(fromStep), vDSP_Length(toStep))
    }

    private static func grid(_ size: Int) -> [Float] {
        var rgba = [Float]()
        rgba.reserveCapacity(size * size * size * 4)
        let last = Float(size - 1)
        for blue in 0..<size {
            for green in 0..<size {
                for red in 0..<size {
                    rgba.append(Float(red) / last)
                    rgba.append(Float(green) / last)
                    rgba.append(Float(blue) / last)
                    rgba.append(1)
                }
            }
        }
        return rgba
    }

    /// Encodes light past black and white too. Below black both curves carry on as a mirror image.
    static func encoded(_ light: [Float], as profile: ColorProfile) -> [Float] {
        let size = vForce.pow(bases: vDSP.absolute(light), exponents: [Float](repeating: 1 / 2.4, count: light.count))
        return light.indices.map { i in
            let value = light[i]
            if profile == .sRGB, abs(value) <= 0.0031308 { return 12.92 * value }
            let curve = profile == .sRGB ? 1.055 * size[i] - 0.055 : size[i]
            return value < 0 ? -curve : curve
        }
    }
}
