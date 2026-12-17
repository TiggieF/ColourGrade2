import Accelerate
import Foundation
import simd
import ThemeGradeContracts

/// Solves one colour table under limits (N15): tones keep their order, values stay in range, and chosen colours
/// stay as they are shown.
///
/// The problem is convex. ADMM splits it: a sparse linear system handles the pairs, smoothness and protected colours
/// together, and an exact projection handles order and range. The system is the same for red, green and blue.
/// Order between neighbouring grid points is enough for order everywhere, because the table is read trilinearly.
enum ConstrainedLUT {
    typealias RGB = SIMD3<Double>

    /// A colour whose result may be no further than `slack` from `shown` in any channel.
    struct Keep: Sendable { let colour: RGB, shown: RGB, slack: Double }

    struct Solution: Sendable {
        let vertices: [RGB]
        /// The furthest any kept colour ended up beyond its slack.
        let miss: Double
        let objective: Double
    }

    /// 33³ holds a 17³ table exactly, so the table is solved small and written at the usual size.
    static let side = 17
    static let smoothing = 0.7
    /// For a reference that also changes by place. Close colours then have to move together, so that a dark sky stays one sky.
    static let gentleSmoothing = 100.0
    static let prior = 0.12
    static let huber = 0.038 * 3.0.squareRoot()
    private static let passes = 5

    static func solve(_ pairs: [CalibrationSample], keeping keeps: [Keep] = [], side n: Int = side,
                      smoothing: Double = smoothing) throws -> Solution {
        let count = n * n * n
        let grid: [RGB] = (0..<count).map { RGB(Double($0 % n), Double($0 / n % n), Double($0 / n / n)) / Double(n - 1) }
        let scale = max(0.15, Double(pairs.count) / 100_000), smooth = smoothing * scale, pull = prior * scale
        let cells = pairs.map { Cell($0.source, side: n) }, keepCells = keeps.map { Cell($0.colour, side: n) }
        let system = System(side: n)
        var x = grid, z = grid, u = [RGB](repeating: .zero, count: count)
        var kept = keeps.map(\.shown), keptU = [RGB](repeating: .zero, count: keeps.count)
        var weights = [Double](repeating: 1, count: pairs.count)
        // The step size only changes how fast this converges. It follows how much evidence there is.
        let rho = min(160, 10 * (scale / 0.15) * (scale / 0.15)) / (keeps.isEmpty ? 3 : 1), keepRho = rho * 8

        for pass in 0..<passes {
            try Task.checkCancellation()
            if pass > 0 {
                for i in pairs.indices {
                    weights[i] = min(1, huber / max(simd_length(cells[i].read(z) - pairs[i].target), 1e-12))
                }
            }
            system.reset()
            var rhs = [RGB](repeating: .zero, count: count)
            for i in pairs.indices { system.add(cells[i], weights[i]); cells[i].spread(pairs[i].target * weights[i], into: &rhs) }
            system.addSmoothing(smooth)
            system.addDiagonal(pull + rho)
            // Smoothness and the pull to "no change" act on the difference from the grid's own colours.
            for i in 0..<count { rhs[i] += pull * grid[i] }
            system.smoothingTimes(grid, smooth, into: &rhs)
            for cell in keepCells { system.add(cell, keepRho) }
            try system.factor()

            let isLast = pass == passes - 1, limit = isLast ? 900 : 120, tolerance = isLast ? 2e-5 : 2e-4
            for step in 1...limit {
                if step % 8 == 0 { try Task.checkCancellation() }
                var b = rhs
                for i in 0..<count { b[i] += rho * (z[i] - u[i]) }
                for i in keeps.indices { keepCells[i].spread(keepRho * (kept[i] - keptU[i]), into: &b) }
                system.solve(&b, into: &x)
                // Over-relaxation, then the two projections.
                var primal = 0.0, dual = 0.0
                let previous = z
                for i in 0..<count { z[i] = 1.6 * x[i] - 0.6 * z[i] + u[i] }
                project(&z, side: n)
                for i in 0..<count {
                    u[i] += 1.6 * x[i] - 0.6 * previous[i] - z[i]
                    primal = max(primal, simd_abs(x[i] - z[i]).max())
                    dual = max(dual, simd_abs(z[i] - previous[i]).max())
                }
                for i in keeps.indices {
                    let now = keepCells[i].read(x), mixed = 1.6 * now - 0.6 * kept[i]
                    kept[i] = simd_clamp(mixed + keptU[i], keeps[i].shown - keeps[i].slack, keeps[i].shown + keeps[i].slack)
                    keptU[i] += mixed - kept[i]
                    primal = max(primal, simd_abs(now - kept[i]).max())
                }
                if max(primal, dual) < tolerance { break }
            }
        }
        let miss = keeps.indices.reduce(0) { max($0, simd_abs(keepCells[$1].read(z) - keeps[$1].shown).max() - keeps[$1].slack) }
        return Solution(vertices: z, miss: miss, objective: objective(z, pairs, cells, grid, smooth, pull))
    }

    /// What is being made small: distance from the pairs, forgiving outliers, plus roughness and change.
    private static func objective(_ v: [RGB], _ pairs: [CalibrationSample], _ cells: [Cell], _ grid: [RGB],
                                  _ smooth: Double, _ pull: Double) -> Double {
        var sum = 0.0
        for i in pairs.indices {
            let e = simd_length(cells[i].read(v) - pairs[i].target)
            sum += e <= huber ? e * e / 2 : huber * (e - huber / 2)
        }
        let n = Int(cbrt(Double(v.count)).rounded())
        for i in v.indices {
            let change = v[i] - grid[i]
            sum += pull / 2 * simd_length_squared(change)
            for (step, inside) in [(1, i % n < n - 1), (n, i / n % n < n - 1), (n * n, i + n * n < v.count)] where inside {
                sum += smooth / 2 * simd_length_squared(v[i + step] - grid[i + step] - change)
            }
        }
        return sum
    }

    /// Writes the table at twice the detail. Trilinear reading gives the same answer everywhere.
    static func doubled(_ v: [RGB], side n: Int) -> [RGB] {
        let m = 2 * n - 1
        return (0..<(m * m * m)).map { i in
            Cell(RGB(Double(i % m), Double(i / m % m), Double(i / m / m)) / Double(m - 1), side: n).read(v)
        }
    }

    /// How good any table is for these pairs, on the same scale as `Solution.objective`. Lower is better.
    static func score(_ v: [RGB], _ pairs: [CalibrationSample]) -> Double {
        let n = Int(cbrt(Double(v.count)).rounded()), scale = max(0.15, Double(pairs.count) / 100_000)
        let grid: [RGB] = v.indices.map { RGB(Double($0 % n), Double($0 / n % n), Double($0 / n / n)) / Double(n - 1) }
        return objective(v, pairs, pairs.map { Cell($0.source, side: n) }, grid, smoothing * scale, prior * scale)
    }

    /// The nearest table whose every channel rises along its own axis and stays between 0 and 1.
    static func project(_ v: inout [RGB], side n: Int) {
        var value = [Double](repeating: 0, count: n), mass = [Double](repeating: 0, count: n)
        v.withUnsafeMutableBufferPointer { v in
            for channel in 0..<3 {
                let stride = channel == 0 ? 1 : channel == 1 ? n : n * n
                for a in 0..<n { for b in 0..<n {
                    let start = channel == 0 ? (a * n + b) * n : channel == 1 ? a * n * n + b : a * n + b
                    var blocks = 0
                    for k in 0..<n {
                        value[blocks] = v[start + k * stride][channel]
                        mass[blocks] = 1
                        blocks += 1
                        while blocks > 1, value[blocks - 2] > value[blocks - 1] {
                            let m = mass[blocks - 2] + mass[blocks - 1]
                            value[blocks - 2] = (value[blocks - 2] * mass[blocks - 2] + value[blocks - 1] * mass[blocks - 1]) / m
                            mass[blocks - 2] = m
                            blocks -= 1
                        }
                    }
                    var k = 0
                    for block in 0..<blocks {
                        let held = min(1, max(0, value[block]))
                        for _ in 0..<Int(mass[block]) { v[start + k * stride][channel] = held; k += 1 }
                    }
                } }
            }
        }
    }

    struct Cell {
        let base: Int, side: Int
        let weights: SIMD8<Double>

        init(_ rgb: RGB, side n: Int) {
            side = n
            let position = rgb * Double(n - 1), lower = simd_clamp(position.rounded(.down), RGB.zero, RGB(repeating: Double(n - 2)))
            base = Int(lower.x) + Int(lower.y) * n + Int(lower.z) * n * n
            let high = position - lower, low = 1 - high
            let slice = SIMD4(low.x * low.y, high.x * low.y, low.x * high.y, high.x * high.y)
            weights = SIMD8(lowHalf: slice * low.z, highHalf: slice * high.z)
        }

        func vertex(_ j: Int) -> Int { base + (j & 1) + (j >> 1 & 1) * side + (j >> 2) * side * side }
        func read(_ v: [RGB]) -> RGB { var sum = RGB.zero; for j in 0..<8 { sum += v[vertex(j)] * weights[j] }; return sum }
        func spread(_ value: RGB, into v: inout [RGB]) { for j in 0..<8 { v[vertex(j)] += value * weights[j] } }
    }

    /// A symmetric matrix over the table's vertices, where only neighbours (diagonals included) meet.
    private final class System {
        let side: Int, count: Int
        private var starts: [Int] = [0]
        private var rows: [Int32] = []
        private var values: [Double]
        /// Where the entry for vertex `i` and its neighbour `i + offset` is stored.
        private var slot: [Int32]
        private var factorization: SparseOpaqueFactorization_Double?
        private var symbolic: SparseOpaqueSymbolicFactorization?

        deinit {
            if let factorization { SparseCleanup(factorization) }
            if let symbolic { SparseCleanup(symbolic) }
        }

        init(side n: Int) {
            side = n; count = n * n * n
            slot = [Int32](repeating: -1, count: count * 14)
            for i in 0..<count {
                let x = i % n, y = i / n % n, z = i / n / n
                for k in 0..<14 {
                    let code = k + 13, dx = code % 3 - 1, dy = code / 3 % 3 - 1, dz = code / 9 - 1
                    guard x + dx >= 0, x + dx < n, y + dy >= 0, y + dy < n, z + dz >= 0, z + dz < n else { continue }
                    slot[i * 14 + k] = Int32(rows.count)
                    rows.append(Int32(i + dx + dy * n + dz * n * n))
                }
                starts.append(rows.count)
            }
            values = [Double](repeating: 0, count: rows.count)
        }

        func reset() { for i in values.indices { values[i] = 0 } }
        func addDiagonal(_ value: Double) { for i in 0..<count { values[Int(slot[i * 14])] += value } }

        private static let pairs: [(a: Int, b: Int, k: Int)] = {
            var out: [(Int, Int, Int)] = []
            for a in 0..<8 { for b in a..<8 {
                let dx = (b & 1) - (a & 1), dy = (b >> 1 & 1) - (a >> 1 & 1), dz = (b >> 2) - (a >> 2)
                out.append((a, b, (dx + 1) + (dy + 1) * 3 + (dz + 1) * 9 - 13))
            } }
            return out
        }()

        func add(_ cell: Cell, _ weight: Double) {
            for p in Self.pairs { values[Int(slot[cell.vertex(p.a) * 14 + p.k])] += weight * cell.weights[p.a] * cell.weights[p.b] }
        }

        private func edges(_ body: (Int, Int, Int) -> Void) {
            for i in 0..<count {
                if i % side < side - 1 { body(i, i + 1, 1) }
                if i / side % side < side - 1 { body(i, i + side, 3) }
                if i + side * side < count { body(i, i + side * side, 9) }
            }
        }
        func addSmoothing(_ value: Double) {
            var next = values
            edges { i, j, k in next[Int(slot[i * 14])] += value; next[Int(slot[j * 14])] += value; next[Int(slot[i * 14 + k])] -= value }
            values = next
        }
        func smoothingTimes(_ v: [RGB], _ value: Double, into out: inout [RGB]) {
            var next = out
            edges { i, j, _ in let d = (v[i] - v[j]) * value; next[i] += d; next[j] -= d }
            out = next
        }

        private func withMatrix<T>(_ body: (SparseMatrix_Double) -> T) -> T {
            let n = Int32(count)
            return starts.withUnsafeMutableBufferPointer { s in rows.withUnsafeMutableBufferPointer { r in values.withUnsafeMutableBufferPointer { v in
                var attributes = SparseAttributes_t(); attributes.kind = SparseSymmetric; attributes.triangle = SparseLowerTriangle
                return body(SparseMatrix_Double(structure: SparseMatrixStructure(rowCount: n, columnCount: n, columnStarts: s.baseAddress!,
                    rowIndices: r.baseAddress!, attributes: attributes, blockSize: 1), data: v.baseAddress!))
            } } }
        }

        func factor() throws {
            if symbolic == nil { symbolic = withMatrix { SparseFactor(SparseFactorizationCholesky, $0.structure) } }
            let plan = symbolic!
            if let old = factorization { SparseCleanup(old); factorization = nil }
            let made = withMatrix { SparseFactor(plan, $0) }
            factorization = made
            guard made.status == SparseStatusOK else { throw ContractError.invalid("The colour table couldn't be solved.") }
        }

        func solve(_ b: inout [RGB], into x: inout [RGB]) {
            var flat = [Double](repeating: 0, count: count * 3)
            for i in 0..<count { flat[i] = b[i].x; flat[count + i] = b[i].y; flat[2 * count + i] = b[i].z }
            flat.withUnsafeMutableBufferPointer { p in
                let m = DenseMatrix_Double(rowCount: Int32(count), columnCount: 3, columnStride: Int32(count), attributes: SparseAttributes_t(), data: p.baseAddress!)
                SparseSolve(factorization!, m)
            }
            for i in 0..<count { x[i] = RGB(flat[i], flat[count + i], flat[2 * count + i]) }
        }
    }
}
