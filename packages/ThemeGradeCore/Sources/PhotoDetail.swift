import Accelerate
import Foundation
import ThemeGradeContracts

/// Makes a photo clearer without inventing anything (N21). It measures the photo's own blur and grain, reverses that
/// much blur with the linear filter that has the least squared error for them, and raises fine texture between edges.
/// Only brightness changes, so each pixel keeps its hue.
public enum PhotoDetail {
    public struct Reading: Equatable, Sendable {
        /// The blur to remove, as the sigma of a Gaussian in photo pixels. Zero for a sharp photo.
        public let blur: Double
        /// The typical noise, and the noise in eight steps from dark to bright, on encoded brightness from 0 to 1.
        public let grain: Double
        public let noise: [Double]
    }

    private static let tile = 512
    private static let blurLimit = 3.0

    // MARK: Measuring

    /// Blurring a photo again weakens a sharp edge a lot and a soft edge little, whatever its contrast. That ratio on the
    /// photo's strongest edges gives its blur (Zhuo and Sim, 2011), so a soft background doesn't count as a soft photo.
    public static func measure(_ rgba: [Float], width: Int, height: Int) throws -> Reading {
        guard width > 0, height > 0, rgba.count == width * height * 4 else {
            throw ContractError.invalid("The photo could not be measured.")
        }
        let again = 1.5, margin = 8
        let smooth = gaussian(again)
        let parts = try tiles(width, height) { area -> Sample in
            let y = luma(rgba, width, height, area, margin: margin)
            let light = linear(y)
            let edges = gradient(light), softened = gradient(convolve(light, smooth))
            let peaks = extreme(softened, 1, largest: true)
            let grain = convolve(y, laplacian)
            var sample = Sample()
            for row in 0..<area.height {
                let start = y.index(margin, row + margin)
                for i in start..<(start + area.width) {
                    let h = softened.values[i]
                    sample.strength[min(4095, Int(h * 8192))] += 1
                    sample.tones[min(255, max(0, Int(y.values[i] * 256)))] += 1
                    if h >= 0.01, h >= peaks.values[i] * 0.9999 { sample.edges.append((h, edges.values[i])) }
                }
            }
            for top in stride(from: 0, to: area.height - 15, by: 16) {
                for left in stride(from: 0, to: area.width - 15, by: 16) {
                    var power = 0.0, mean = 0.0
                    for row in top..<(top + 16) {
                        let start = y.index(left + margin, row + margin)
                        for i in start..<(start + 16) {
                            power += Double(grain.values[i] * grain.values[i])
                            mean += Double(y.values[i])
                        }
                    }
                    sample.blocks.append((mean / 256, (power / 256).squareRoot()))
                }
            }
            return sample
        }
        let whole = parts.reduce(into: Sample()) { $0.add($1) }
        let noise = noiseLevels(whole.blocks)
        let typical = typicalNoise(noise, tones: whole.tones)
        return Reading(blur: rounded(blur(whole, again: again)), grain: rounded(typical), noise: noise.map(rounded))
    }

    private static func blur(_ sample: Sample, again: Double) -> Double {
        var above = Int(Double(sample.strength.reduce(0, +)) * 0.02), threshold = 0.0
        for bin in sample.strength.indices.reversed() {
            above -= sample.strength[bin]
            if above <= 0 { threshold = Double(bin) / 8192; break }
        }
        let widths = sample.edges.filter { Double($0.softened) >= threshold }.map { edge -> Double in
            let ratio = min(0.999, Double(edge.softened) / max(Double(edge.strength), 1e-6))
            return again * ratio / (1 - ratio * ratio).squareRoot()
        }.sorted()
        guard widths.count >= 200 else { return 0 }
        // Pixels, lenses and the gradient itself soften even a sharp photo by about 0.7 pixels.
        let width = widths[widths.count / 4]
        let sigma = 1.1 * max(0, width * width - 0.49).squareRoot()
        // A drawing with perfectly hard edges reads as 0.47, so anything below 0.5 is already sharp.
        return sigma < 0.5 ? 0 : min(blurLimit, sigma)
    }

    /// The quietest tenth of the 16-pixel blocks at each brightness. A filter that ignores slopes leaves mostly noise there.
    private static func noiseLevels(_ blocks: [(mean: Double, spread: Double)]) -> [Double] {
        func low(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 10] }
        let usable = blocks.filter { $0.mean > 0.02 && $0.mean < 0.98 }
        let steps = (0..<8).map { step in usable.filter { min(7, Int($0.mean * 8)) == step }.map(\.spread) }
        let known = steps.indices.filter { steps[$0].count >= 24 }
        guard let first = known.first, let last = known.last else {
            return Array(repeating: low(blocks.map(\.spread)), count: 8)
        }
        let levels = steps.map(low)
        return steps.indices.map { step in
            if step <= first { return levels[first] }
            if step >= last { return levels[last] }
            let below = known.last { $0 <= step } ?? first, above = known.first { $0 >= step } ?? last
            guard above > below else { return levels[below] }
            return levels[below] + (levels[above] - levels[below]) * Double(step - below) / Double(above - below)
        }
    }

    private static func typicalNoise(_ noise: [Double], tones: [Int]) -> Double {
        let levels = tones.indices.map { (level(noise, at: (Double($0) + 0.5) / 256), tones[$0]) }.sorted { $0.0 < $1.0 }
        var left = tones.reduce(0, +) / 2
        for (value, count) in levels {
            left -= count
            if left <= 0 { return value }
        }
        return levels.last?.0 ?? 0
    }

    private static func level(_ noise: [Double], at tone: Double) -> Double {
        let place = min(7, max(0, tone * 8 - 0.5)), below = min(6, Int(place))
        return noise[below] + (noise[below + 1] - noise[below]) * (place - Double(below))
    }

    private static func rounded(_ value: Double) -> Double { (value * 100_000).rounded() / 100_000 }

    private struct Sample: Sendable {
        var strength = [Int](repeating: 0, count: 4096)
        var tones = [Int](repeating: 0, count: 256)
        var edges: [(softened: Float, strength: Float)] = []
        var blocks: [(mean: Double, spread: Double)] = []

        mutating func add(_ other: Sample) {
            for i in strength.indices { strength[i] += other.strength[i] }
            for i in tones.indices { tones[i] += other.tones[i] }
            edges += other.edges
            blocks += other.blocks
        }
    }

    // MARK: Applying

    /// Works at any size of the photo it was measured on. A smaller copy shows less of the blur and the grain.
    public static func apply(_ detail: DetailV1, to rgba: [Float], width: Int, height: Int) throws -> [Float] {
        try detail.validated()
        guard width > 0, height > 0, rgba.count == width * height * 4 else {
            throw ContractError.invalid("The photo could not be made clearer.")
        }
        let longest = max(width, height)
        let scale = min(1, Double(longest) / Double(detail.edge))
        let sigma = detail.blur * scale
        let sharpens = detail.sharpness > 0 && sigma >= 0.3
        guard sharpens || detail.texture > 0 else { return rgba }

        let unit = Double(longest) / 1600
        func pixels(_ value: Double, atLeast: Int) -> Int { max(atLeast, Int((value * unit).rounded())) }
        let fine = pixels(1.5, atLeast: 1), medium = pixels(6, atLeast: 2)
        let around = pixels(2, atLeast: 2)
        let filter = sharpens ? restoring(sigma, noise: 0.03 + pow(100 * detail.grain * scale, 2)) : Kernel(radius: 0, values: [1])
        let margin = filter.radius + 2 * medium + fine + 2 * around + 2
        let tones = (0...256).map { Float(level(detail.noise, at: Double($0) / 256) * scale) }

        let parts = try tiles(width, height) { area -> [Float] in
            let y = luma(rgba, width, height, area, margin: margin)
            var result = y
            if sharpens {
                let open = varied(y, max(2, Int((1.5 * sigma).rounded())), around, noise: tones, factor: 1)
                let restored = encoded(convolve(linear(y), filter))
                let low = extreme(y, 1, largest: false), high = extreme(y, 1, largest: true)
                let amount = Float(detail.sharpness)
                for i in y.values.indices {
                    let slack = 0.3 * (high.values[i] - low.values[i])
                    let value = y.values[i] + amount * open.values[i] * (restored.values[i] - y.values[i])
                    result.values[i] = min(high.values[i] + slack, max(low.values[i] - slack, value))
                }
            }
            if detail.texture > 0 {
                let amount = Float(detail.texture)
                let open = varied(result, fine, around, noise: tones, factor: 2.5)
                let small = texture(result, fine, edge: 0.045), large = texture(result, medium, edge: 0.05)
                let low = extreme(result, around, largest: false), high = extreme(result, around, largest: true)
                // A pixel may pass the range around it by a hair, so texture comes out but no outline is drawn. The limit
                // is approached smoothly, because a hard one leaves small flat patches in soft areas.
                let slack = 0.02 * amount
                for i in y.values.indices {
                    let value = result.values[i], room = min(1, min(value, 1 - value) / 0.12)
                    let more = amount * open.values[i] * room * (2 * small.values[i] + 1.4 * large.values[i])
                    let left = (more > 0 ? high.values[i] - value : value - low.values[i]) + slack, size = abs(more)
                    result.values[i] = value + more * left / cbrt(left * left * left + size * size * size)
                }
            }
            return recoloured(rgba, width, area, from: y, to: result, margin: margin)
        }

        var output = rgba
        for (area, part) in zip(areas(width, height), parts) {
            for row in 0..<area.height {
                let target = ((row + area.y) * width + area.x) * 4
                output.replaceSubrange(target..<(target + area.width * 4),
                                       with: part[(row * area.width * 4)..<((row + 1) * area.width * 4)])
            }
        }
        return output
    }

    /// The best linear filter for this blur: H / (H² + N), where H is the blur at each frequency and N the noise against
    /// the usual 1/f² of photos. Nothing is raised by more than about six times.
    static func restoring(_ sigma: Double, noise: Double) -> Kernel {
        let radius = min(12, Int(4 * sigma + 2)), size = 128, side = 2 * radius + 1
        var response = [Double](repeating: 0, count: size * size)
        for row in 0..<size {
            for column in 0..<size {
                let v = Double(min(row, size - row)) / Double(size), u = Double(min(column, size - column)) / Double(size)
                let f2 = u * u + v * v, h = exp(-2 * .pi * .pi * sigma * sigma * f2)
                let gain = h / (h * h + noise * f2)
                response[row * size + column] = gain / pow(1 + pow(gain / 4, 4), 0.25)
            }
        }
        // The response is even in both directions, so the transform is a product of cosines.
        let waves = (0..<side).map { x in (0..<size).map { cos(2 * .pi * Double(x - radius) * Double($0) / Double(size)) } }
        var half = [Double](repeating: 0, count: side * size)
        for x in 0..<side {
            for row in 0..<size {
                half[x * size + row] = (0..<size).reduce(0) { $0 + response[row * size + $1] * waves[x][$1] }
            }
        }
        let window = (0..<side).map { min(1, 1 - cos(2 * .pi * Double($0 + 1) / Double(side + 1))) }
        var values = [Double](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                values[y * side + x] = window[x] * window[y] * (0..<size).reduce(0) { $0 + half[x * size + $1] * waves[y][$1] }
            }
        }
        let total = values.reduce(0, +)
        return Kernel(radius: radius, values: values.map { Float($0 / total) })
    }

    /// How far each place varies beyond its noise, from 0 to almost 1, so grain isn't raised. The mean nearby is taken away
    /// first. Otherwise a smooth slope, such as something out of focus, would pass for variation and its noise would grow.
    private static func varied(_ plane: Plane, _ radius: Int, _ around: Int, noise: [Float], factor: Float) -> Plane {
        let mean = box(plane, radius), side = Float(2 * radius + 1), left = 1 - 1 / (side * side)
        let power = box(plane.map2(mean) { ($0 - $1) * ($0 - $1) }, around)
        var result = plane
        for i in plane.values.indices {
            let level = max(0.002, factor * noise[min(256, max(0, Int(plane.values[i] * 256)))])
            let spread = max(0, power.values[i])
            result.values[i] = max(0, spread - level * level * left) / (spread + 1e-9)
        }
        return result
    }

    /// What a guided filter (He, Sun and Tang, 2010) takes away: small variation, but not edges stronger than `edge`.
    private static func texture(_ plane: Plane, _ radius: Int, edge: Float) -> Plane {
        let mean = box(plane, radius), power = box(plane.map2(plane) { $0 * $1 }, radius)
        var slope = plane, offset = plane
        for i in plane.values.indices {
            let spread = max(0, power.values[i] - mean.values[i] * mean.values[i])
            slope.values[i] = spread / (spread + edge * edge)
            offset.values[i] = (1 - slope.values[i]) * mean.values[i]
        }
        let a = box(slope, radius), b = box(offset, radius)
        var result = plane
        for i in plane.values.indices { result.values[i] -= a.values[i] * plane.values[i] + b.values[i] }
        return result
    }

    /// Scales each pixel's light by the change in brightness, which keeps its hue. Unchanged pixels stay exactly the same.
    private static func recoloured(_ rgba: [Float], _ width: Int, _ area: Area, from: Plane, to: Plane, margin: Int) -> [Float] {
        let before = linear(from), after = linear(to)
        var light = [Float](repeating: 0, count: area.width * area.height * 3), original = light
        for row in 0..<area.height {
            for column in 0..<area.width {
                let i = from.index(column + margin, row + margin), o = (row * area.width + column) * 3
                let s = ((row + area.y) * width + column + area.x) * 4
                for channel in 0..<3 { original[o + channel] = rgba[s + channel] }
                light[o] = min(4, max(0.25, (after.values[i] + 0.002) / (before.values[i] + 0.002)))
            }
        }
        var decoded = linear(original)
        for o in stride(from: 0, to: decoded.count, by: 3) {
            let ratio = light[o]
            for channel in 0..<3 { light[o + channel] = ratio; decoded[o + channel] = min(1, max(0, decoded[o + channel] * ratio)) }
        }
        let changed = encoded(decoded)
        var result = [Float](repeating: 1, count: area.width * area.height * 4)
        for row in 0..<area.height {
            for column in 0..<area.width {
                let o = (row * area.width + column) * 3, t = (row * area.width + column) * 4
                let s = ((row + area.y) * width + column + area.x) * 4
                for channel in 0..<3 { result[t + channel] = light[o] == 1 ? original[o + channel] : changed[o + channel] }
                result[t + 3] = rgba[s + 3]
            }
        }
        return result
    }

    // MARK: Planes

    struct Kernel: Sendable {
        let radius: Int
        let values: [Float]
    }

    private struct Area: Sendable { let x, y, width, height: Int }

    private struct Plane: Sendable {
        let width: Int, height: Int
        var values: [Float]
        func index(_ x: Int, _ y: Int) -> Int { y * width + x }
        func map2(_ other: Plane, _ change: (Float, Float) -> Float) -> Plane {
            Plane(width: width, height: height, values: zip(values, other.values).map(change))
        }
    }

    private static func areas(_ width: Int, _ height: Int) -> [Area] {
        stride(from: 0, to: height, by: tile).flatMap { y in
            stride(from: 0, to: width, by: tile).map { x in
                Area(x: x, y: y, width: min(tile, width - x), height: min(tile, height - y))
            }
        }
    }

    private final class Results<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int: Value] = [:]
        func store(_ value: Value, at index: Int) { lock.withLock { values[index] = value } }
        func ordered(_ count: Int) -> [Value] { lock.withLock { (0..<count).compactMap { values[$0] } } }
    }

    /// Works through the photo in tiles on every core, and stops between groups when the task is cancelled.
    private static func tiles<Value: Sendable>(_ width: Int, _ height: Int, _ work: @Sendable (Area) -> Value) throws -> [Value] {
        let list = areas(width, height), results = Results<Value>()
        let group = max(2, ProcessInfo.processInfo.activeProcessorCount * 2)
        for start in stride(from: 0, to: list.count, by: group) {
            try Task.checkCancellation()
            DispatchQueue.concurrentPerform(iterations: min(group, list.count - start)) { offset in
                results.store(work(list[start + offset]), at: start + offset)
            }
        }
        return results.ordered(list.count)
    }

    /// Encoded brightness of a tile and the pixels around it. The photo's edge pixels repeat outside it.
    private static func luma(_ rgba: [Float], _ width: Int, _ height: Int, _ area: Area, margin: Int) -> Plane {
        let w = area.width + 2 * margin, h = area.height + 2 * margin
        var rgb = [Float](repeating: 0, count: w * h * 3)
        rgba.withUnsafeBufferPointer { source in
            for row in 0..<h {
                let y = min(height - 1, max(0, row + area.y - margin))
                for column in 0..<w {
                    let x = min(width - 1, max(0, column + area.x - margin)), s = (y * width + x) * 4, t = (row * w + column) * 3
                    rgb[t] = source[s]; rgb[t + 1] = source[s + 1]; rgb[t + 2] = source[s + 2]
                }
            }
        }
        let light = linear(rgb)
        let y = (0..<(w * h)).map { 0.2126 * light[$0 * 3] + 0.7152 * light[$0 * 3 + 1] + 0.0722 * light[$0 * 3 + 2] }
        return Plane(width: w, height: h, values: encoded(y))
    }

    private static func linear(_ plane: Plane) -> Plane { Plane(width: plane.width, height: plane.height, values: linear(plane.values)) }
    private static func encoded(_ plane: Plane) -> Plane { Plane(width: plane.width, height: plane.height, values: encoded(plane.values)) }

    private static func linear(_ values: [Float]) -> [Float] {
        let powered = raised(values.map { (max(0, $0) + 0.055) / 1.055 }, to: 2.4)
        return values.indices.map { values[$0] <= 0.04045 ? values[$0] / 12.92 : powered[$0] }
    }

    private static func encoded(_ values: [Float]) -> [Float] {
        let powered = raised(values.map { max(0, $0) }, to: 1 / 2.4)
        return values.indices.map { values[$0] <= 0.0031308 ? max(0, values[$0]) * 12.92 : min(1, 1.055 * powered[$0] - 0.055) }
    }

    private static func raised(_ values: [Float], to power: Float) -> [Float] {
        var result = values, exponent = power, count = Int32(values.count)
        vvpowsf(&result, &exponent, values, &count)
        return result
    }

    private static let laplacian = Kernel(radius: 1, values: [1, -2, 1, -2, 4, -2, 1, -2, 1].map { $0 / 6 })

    private static func gaussian(_ sigma: Double) -> Kernel {
        let radius = Int((4 * sigma).rounded(.up))
        let line = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }, total = line.reduce(0, +)
        return Kernel(radius: radius, values: line.flatMap { a in line.map { Float(a * $0 / (total * total)) } })
    }

    private static func gradient(_ plane: Plane) -> Plane {
        var result = plane
        let w = plane.width, h = plane.height
        plane.values.withUnsafeBufferPointer { p in
            for y in 0..<h {
                let up = max(0, y - 1) * w, down = min(h - 1, y + 1) * w
                for x in 0..<w {
                    let dx = p[y * w + min(w - 1, x + 1)] - p[y * w + max(0, x - 1)], dy = p[down + x] - p[up + x]
                    result.values[y * w + x] = 0.5 * (dx * dx + dy * dy).squareRoot()
                }
            }
        }
        return result
    }

    private static func convolve(_ plane: Plane, _ kernel: Kernel) -> Plane {
        let side = UInt32(2 * kernel.radius + 1)
        return filtered(plane) { vImageConvolve_PlanarF(&$0, &$1, nil, 0, 0, kernel.values, side, side, 0,
                                                        vImage_Flags(kvImageEdgeExtend | kvImageDoNotTile)) }
    }

    /// The largest or smallest value within `radius` pixels.
    private static func extreme(_ plane: Plane, _ radius: Int, largest: Bool) -> Plane {
        let side = vImagePixelCount(2 * radius + 1), flags = vImage_Flags(kvImageDoNotTile)
        return filtered(plane) {
            largest ? vImageMax_PlanarF(&$0, &$1, nil, 0, 0, side, side, flags) : vImageMin_PlanarF(&$0, &$1, nil, 0, 0, side, side, flags)
        }
    }

    private static func filtered(_ plane: Plane, _ work: (inout vImage_Buffer, inout vImage_Buffer) -> vImage_Error) -> Plane {
        var source = plane.values, result = plane
        source.withUnsafeMutableBytes { from in
            result.values.withUnsafeMutableBytes { to in
                let (h, w) = (vImagePixelCount(plane.height), vImagePixelCount(plane.width))
                var a = vImage_Buffer(data: from.baseAddress, height: h, width: w, rowBytes: plane.width * 4)
                var b = vImage_Buffer(data: to.baseAddress, height: h, width: w, rowBytes: plane.width * 4)
                let status = work(&a, &b)
                precondition(status == kvImageNoError, "A tile filter was given sizes it doesn't support.")
            }
        }
        return result
    }

    /// The mean of a square, from running sums, so a wide one costs no more than a narrow one.
    private static func box(_ plane: Plane, _ radius: Int) -> Plane {
        let w = plane.width, h = plane.height, scale = 1 / Double((2 * radius + 1) * (2 * radius + 1))
        var across = [Double](repeating: 0, count: w * h), result = plane
        plane.values.withUnsafeBufferPointer { p in
            across.withUnsafeMutableBufferPointer { out in
                for y in 0..<h {
                    let row = y * w
                    var sum = Double(p[row]) * Double(radius)
                    for x in 0...radius { sum += Double(p[row + min(w - 1, x)]) }
                    for x in 0..<w {
                        out[row + x] = sum
                        sum += Double(p[row + min(w - 1, x + radius + 1)]) - Double(p[row + max(0, x - radius)])
                    }
                }
            }
        }
        across.withUnsafeBufferPointer { p in
            result.values.withUnsafeMutableBufferPointer { out in
                var sums = (0..<w).map { p[$0] * Double(radius) }
                for y in 0...radius { for x in 0..<w { sums[x] += p[min(h - 1, y) * w + x] } }
                sums.withUnsafeMutableBufferPointer { sum in
                    for y in 0..<h {
                        let next = min(h - 1, y + radius + 1) * w, last = max(0, y - radius) * w, row = y * w
                        for x in 0..<w {
                            out[row + x] = Float(sum[x] * scale)
                            sum[x] += p[next + x] - p[last + x]
                        }
                    }
                }
            }
        }
        return result
    }
}
