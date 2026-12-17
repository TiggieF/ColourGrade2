import Foundation
import simd

/// Learns one spatially invariant, encoded-sRGB look from registered colour pairs.
/// Coordinates separate the independent check from training. They are never LUT inputs.
public enum CalibratedLUT {
    public struct Result: Sendable {
        /// A red-fastest 33³ .cube with encoded-sRGB input and output.
        public let data: Data
        /// Median CIE76 ΔE on the held-out pairs, before and after the full-strength LUT.
        public let before: Double
        public let after: Double
        /// Clearly closer to the target than no change at all.
        public let isUseful: Bool
        /// What is left over on whole small areas: three quarters of them are within this. Noise averages out inside an
        /// area, so a high value means the same colour needed different changes in different places, which a table can't
        /// do. The last quarter is left out because people, boats and lights move between two pictures (N20).
        public let uneven: Double
    }

    /// A colour to keep as it is shown, wherever it appears. Coordinates don't matter to a colour table.
    public struct Kept: Sendable {
        public enum Closeness: Sendable {
            case exact, close
            /// The most any channel may move. Exact keeps 95% of pixels within 1.0 CIEDE2000.
            var slack: Double { self == .exact ? 0.002 : 0.008 }
        }
        public let colour: SIMD3<Double>, shown: SIMD3<Double>, closeness: Closeness

        /// One entry per small box of colours, holding the average of its pixels.
        public static func gather(_ pixels: [(colour: SIMD3<Double>, shown: SIMD3<Double>)], _ closeness: Closeness) -> [Kept] {
            var boxes: [SIMD3<Int>: (colour: SIMD3<Double>, shown: SIMD3<Double>, count: Double)] = [:]
            for pixel in pixels {
                let box = SIMD3<Int>((simd_clamp(pixel.colour, .zero, .one) * 64).rounded(.down))
                let sum = boxes[box] ?? (.zero, .zero, 0)
                boxes[box] = (sum.colour + pixel.colour, sum.shown + pixel.shown, sum.count + 1)
            }
            // A fixed order, so the same photo always gives the same table.
            return boxes.sorted { ($0.key.x, $0.key.y, $0.key.z) < ($1.key.x, $1.key.y, $1.key.z) }.map {
                Kept(colour: $0.value.colour / $0.value.count, shown: $0.value.shown / $0.value.count, closeness: closeness)
            }
        }
    }

    /// Like `fit`, but a brighter input never comes out darker, and kept colours stay as shown (N15).
    /// Keeping colours can leave little improvement, so only a match without them is refused as no use.
    /// A gentle fit copies the overall look and leaves out what only a few places show.
    public static func fitInOrder(samples: [CalibrationSample], validation: [CalibrationSample], keeping kept: [Kept] = [],
                                  gentle: Bool = false) throws -> Result? {
        try Task.checkCancellation()
        guard (256...300_000).contains(samples.count), (64...120_000).contains(validation.count) else { return nil }
        var places = Set<SIMD2<Int>>(minimumCapacity: validation.count + samples.count)
        for pair in validation + samples {
            guard valid(pair), places.insert(SIMD2(pair.x, pair.y)).inserted else { return nil }
        }
        let solution = try ConstrainedLUT.solve(samples, keeping: kept.map {
            .init(colour: simd_clamp($0.colour, .zero, .one), shown: simd_clamp($0.shown, .zero, .one), slack: $0.closeness.slack)
        }, smoothing: gentle ? ConstrainedLUT.gentleSmoothing : ConstrainedLUT.smoothing)
        let vertices = ConstrainedLUT.doubled(solution.vertices, side: ConstrainedLUT.side).map { RGB(SIMD3<Float>($0)) }
        let result = try checked(vertices, validation)
        return kept.isEmpty && !result.isUseful ? nil : result
    }

    private typealias RGB = SIMD3<Double>
    private static let side = 33
    private static let plane = side * side
    private static let count = side * plane
    private static let offsets = [0, 1, side, side + 1, plane, plane + 1, plane + side, plane + side + 1]

    /// Returns nil when there is insufficient independent evidence for a useful match.
    public static func fit(samples: [CalibrationSample], validation: [CalibrationSample]) throws -> Result? {
        try fit(samples: samples, validation: validation, startingFrom: nil)
    }

    /// `start` replaces "no change" as the look to stay near where the pairs show no colours.
    static func fit(samples: [CalibrationSample], validation: [CalibrationSample],
                    startingFrom start: ((SIMD3<Double>) -> SIMD3<Double>)?) throws -> Result? {
        try Task.checkCancellation()
        guard (256...300_000).contains(samples.count), (64...120_000).contains(validation.count) else { return nil }
        var coordinates = Set<SIMD2<Int>>(minimumCapacity: validation.count + samples.count)
        for (i, pair) in validation.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard valid(pair), coordinates.insert(SIMD2(pair.x, pair.y)).inserted else { return nil }
        }
        var cells: [Cell] = []
        cells.reserveCapacity(samples.count)
        for (i, pair) in samples.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard valid(pair), coordinates.insert(SIMD2(pair.x, pair.y)).inserted else { return nil }
            cells.append(Cell(pair.source))
        }
        let vertices = try solve(samples, cells, start.map { grid.map($0) })
        let result = try checked(vertices, validation)
        return result.isUseful ? result : nil
    }

    private static func checked(_ vertices: [RGB], _ validation: [CalibrationSample]) throws -> Result {
        var before = [Double]()
        var after = [Double]()
        var areas: [SIMD2<Int>: (error: SIMD3<Double>, count: Double)] = [:]
        for (i, pair) in validation.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            let target = lab(pair.target)
            let error = lab(Cell(pair.source).interpolate(vertices)) - target
            before.append(simd_distance(lab(pair.source), target))
            after.append(simd_length(error))
            let area = areas[SIMD2(pair.x / 16, pair.y / 16)] ?? (.zero, 0)
            areas[SIMD2(pair.x / 16, pair.y / 16)] = (area.error + error, area.count + 1)
        }
        let original = median(before), fitted = median(after)
        // A better median must also improve the mean. Reject small changes within measurement noise.
        let useful = after.reduce(0, +) < before.reduce(0, +) && fitted + 0.25 < original && fitted < original * 0.9
        let uneven = areas.values.map { simd_length($0.error / $0.count) }.sorted()
        return try Result(data: encode(vertices), before: original, after: fitted, isUseful: useful,
                          uneven: uneven[min(uneven.count - 1, uneven.count * 3 / 4)])
    }

    private static func valid(_ pair: CalibrationSample) -> Bool {
        func validRGB(_ rgb: RGB) -> Bool {
            (0...1).contains(rgb.x) && (0...1).contains(rgb.y) && (0...1).contains(rgb.z)
        }
        return validRGB(pair.source) && validRGB(pair.target)
    }

    /// Use the same eight weights and red-fastest index order as the native renderer.
    private struct Cell {
        let base: Int
        let weights: SIMD8<Double>

        init(_ rgb: RGB) {
            let position = rgb * Double(side - 1)
            let lower = simd_min(position.rounded(.down), RGB(repeating: Double(side - 2)))
            base = Int(lower.x) + Int(lower.y) * side + Int(lower.z) * plane
            let high = position - lower
            let low = 1 - high
            let slice = SIMD4(low.x * low.y, high.x * low.y, low.x * high.y, high.x * high.y)
            weights = SIMD8(lowHalf: slice * low.z, highHalf: slice * high.z)
        }

        func interpolate(_ grid: [RGB]) -> RGB {
            var value = RGB.zero
            for j in 0..<8 { value += grid[base + offsets[j]] * weights[j] }
            return value
        }
    }

    /// The table's input colours in red-fastest order.
    static var grid: [SIMD3<Double>] {
        (0..<count).map { i in RGB(Double(i % side), Double(i / side % side), Double(i / plane)) / Double(side - 1) }
    }

    private static func solve(_ samples: [CalibrationSample], _ cells: [Cell], _ start: [RGB]?) throws -> [RGB] {
        let identity = start ?? grid
        // Fit offsets from identity, or from the given starting look. Penalise large offsets in sparsely observed colours
        // and abrupt changes between adjacent vertices. No dense 33³ by 33³ matrix.
        let scale = max(0.15, Double(samples.count) / 100_000)
        let smoothing = 0.35 * scale
        let prior = 0.12 * scale
        var shifts = [RGB](repeating: .zero, count: count)
        for pass in 0..<16 {
            try Task.checkCancellation()
            var gradient = [RGB](repeating: .zero, count: count)
            var mass = [Double](repeating: 0, count: count)
            for i in cells.indices {
                if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                let cell = cells[i]
                let unchanged = start.map { cell.interpolate($0) } ?? samples[i].source
                let error = samples[i].target - unchanged - cell.interpolate(shifts)
                // Huber weights suppress misregistration, lettering and moving details.
                let weight = pass == 0 ? 1 : min(1, 0.038 * sqrt(3) / max(simd_length(error), 1e-12))
                for j in 0..<8 {
                    let index = cell.base + offsets[j]
                    let w = weight * cell.weights[j]
                    mass[index] += w
                    gradient[index] += error * w
                }
            }
            for i in shifts.indices {
                func smooth(_ j: Int) {
                    let difference = (shifts[i] - shifts[j]) * smoothing
                    gradient[i] -= difference
                    gradient[j] += difference
                }
                if i % side < side - 1 { smooth(i + 1) }
                if i / side % side < side - 1 { smooth(i + side) }
                if i < count - plane { smooth(i + plane) }
            }
            // Each interpolation row sums to one. Vertex mass bounds its data curvature,
            // and twice the six-neighbour degree bounds the smoothing contribution.
            for i in shifts.indices {
                let direction = gradient[i] - prior * shifts[i]
                let step = direction / (mass[i] + prior + 12 * smoothing)
                shifts[i] = simd_clamp(shifts[i] + step, -identity[i], 1 - identity[i])
            }
        }
        // Quantise once before scoring so the measured table is the exported Float32 table.
        return shifts.indices.map { RGB(SIMD3<Float>(identity[$0] + shifts[$0])) }
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) * 0.5
    }

    static func lab(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        func f(_ t: Double) -> Double {
            t > 216.0 / 24389 ? cbrt(t) : (24389.0 / 27 * t + 16) / 116
        }
        let light = RGB(linear(rgb.x), linear(rgb.y), linear(rgb.z))
        let x = f(simd_dot(light, RGB(0.4124564, 0.3575761, 0.1804375)) / 0.95047)
        let y = f(simd_dot(light, RGB(0.2126729, 0.7151522, 0.0721750)))
        let z = f(simd_dot(light, RGB(0.0193339, 0.1191920, 0.9503041)) / 1.08883)
        return RGB(116 * y - 16, 500 * (x - y), 200 * (y - z))
    }

    static func encode(_ vertices: [SIMD3<Double>]) throws -> Data {
        try Task.checkCancellation()
        let values = vertices.flatMap { [Float($0.x), Float($0.y), Float($0.z)] }
        let data = CubeTable(size: side, vertices: values).serialized()
        try Task.checkCancellation()
        return data
    }
}
