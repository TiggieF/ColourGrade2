import Foundation
import Testing
import simd
import ThemeGradeContracts
@testable import ThemeGradeCore

/// N15: a colour table that never reverses tones, and can keep chosen colours.
struct ConstrainedLUTTests {
    private typealias RGB = SIMD3<Double>

    private struct Random {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 40) / Double(1 << 24)
        }
    }

    /// A strong look with deep shadows, a warm cast and extra colour. Every twentieth pair is wrong.
    private func look(_ c: RGB) -> RGB {
        let curved = c * c * (3 - 2 * c), mixed = 0.2 * c + 0.8 * curved, grey = simd_dot(mixed, RGB(0.2126, 0.7152, 0.0722))
        return simd_clamp(grey + 1.35 * (mixed - grey) + RGB(0.05, 0, -0.05), .zero, .one)
    }

    private func pairs(_ count: Int, seed: UInt64, row: Int = 0) -> [CalibrationSample] {
        var random = Random(state: seed)
        return (0..<count).map { i in
            let base = random.next(), source = simd_clamp(RGB(repeating: base) + 0.5 * (RGB(random.next(), random.next(), random.next()) - 0.5), .zero, .one)
            let noise = 0.02 * (RGB(random.next(), random.next(), random.next()) - 0.5)
            let target = i % 20 == 0 ? RGB(random.next(), random.next(), random.next()) : simd_clamp(look(source) + noise, .zero, .one)
            return CalibrationSample(source: source, target: target, x: i % 1000, y: row + i / 1000)
        }
    }

    private func reversals(_ data: Data) throws -> Int {
        let cube = try CubeLUT.parse(data, inputProfile: .sRGB, outputProfile: .sRGB), n = cube.size
        var count = 0
        for i in 0..<(n * n * n) {
            for (channel, step, inside) in [(0, 1, i % n < n - 1), (1, n, i / n % n < n - 1), (2, n * n, i + n * n < n * n * n)] where inside {
                if cube.vertices[(i + step) * 3 + channel] < cube.vertices[i * 3 + channel] - 0.0001 { count += 1 }
            }
        }
        return count
    }

    @Test func tonesNeverReverseAndTheMatchIsAsCloseAsBefore() throws {
        let training = pairs(20_000, seed: 1), checking = pairs(4_000, seed: 2, row: 100)
        let today = try #require(try CalibratedLUT.fit(samples: training, validation: checking))
        let ordered = try #require(try CalibratedLUT.fitInOrder(samples: training, validation: checking))
        #expect(try reversals(today.data) > 0)
        #expect(try reversals(ordered.data) == 0)
        #expect(ordered.after < today.after + 0.1 && ordered.after < ordered.before * 0.4, "\(today.after) and \(ordered.after)")
        // The same pairs always give the same table.
        #expect(try CalibratedLUT.fitInOrder(samples: training, validation: checking)?.data == ordered.data)
        #expect(try CalibratedLUT.fitInOrder(samples: training, validation: []) == nil)
        #expect(try CalibratedLUT.fitInOrder(samples: training + training, validation: checking) == nil)
    }

    @Test func keptColoursStayWhereTheyAreShown() throws {
        let training = pairs(20_000, seed: 3), checking = pairs(4_000, seed: 4, row: 100)
        var random = Random(state: 5)
        let area = (0..<3_000).map { _ in RGB(0.55, 0.4, 0.32) + 0.12 * (RGB(random.next(), random.next(), random.next()) - 0.5) }
        func moved(_ result: CalibratedLUT.Result, from shown: (RGB) -> RGB) throws -> [Double] {
            let cube = try CubeLUT.parse(result.data, inputProfile: .sRGB, outputProfile: .sRGB)
            let recipe = try RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB, globalLUT: cube.reference())
            let input: [Float] = area.flatMap { (c: RGB) -> [Float] in [Float(c.x), Float(c.y), Float(c.z), 1] }
            let output = try ColorRenderer(backend: .cpu).render(input, width: area.count, height: 1, recipe: recipe, lut: cube, viewProfile: .sRGB).rgba
            return area.indices.map { i in
                simd_abs(RGB(Double(output[i * 4]), Double(output[i * 4 + 1]), Double(output[i * 4 + 2])) - shown(area[i])).max()
            }.sorted()
        }
        let free = try #require(try CalibratedLUT.fitInOrder(samples: training, validation: checking))
        // An area may already have an earlier look. Its shown colours are what must stay.
        for shown in [{ $0 }, { 0.9 * $0 + 0.03 }] as [(RGB) -> RGB] {
            var costs: [Double] = []
            for closeness in [CalibratedLUT.Kept.Closeness.exact, .close] {
                let kept = CalibratedLUT.Kept.gather(area.map { ($0, shown($0)) }, closeness)
                let result = try #require(try CalibratedLUT.fitInOrder(samples: training, validation: checking, keeping: kept))
                let distances = try moved(result, from: shown)
                #expect(distances[distances.count * 95 / 100] < (closeness == .exact ? 0.0045 : 0.0105), "\(distances[distances.count * 95 / 100])")
                #expect(try reversals(result.data) == 0)
                costs.append(result.after - free.after)
            }
            #expect(costs[0] >= costs[1] - 0.02 && costs[1] > -0.02, "\(costs)")
        }
        #expect(try moved(free, from: { $0 })[area.count / 2] > 0.02)
    }

    /// The answer is the lowest point of a convex problem, so no nearby table that meets the limits may be better.
    @Test func noAllowedTableNearbyIsBetter() throws {
        let training = pairs(3_000, seed: 6), side = 5
        let keeps = [ConstrainedLUT.Keep(colour: RGB(0.5, 0.45, 0.4), shown: RGB(0.5, 0.45, 0.4), slack: 0.002)]
        let best = try ConstrainedLUT.solve(training, keeping: keeps, side: side)
        #expect(best.miss < 0.0005)
        var random = Random(state: 7)
        for _ in 0..<200 {
            // Any mix of two allowed tables is allowed, and "no change" is one of them.
            var other: [RGB] = []
            for i in 0..<125 {
                let grid = RGB(Double(i % 5), Double(i / 5 % 5), Double(i / 25)) / 4
                let push = RGB(random.next(), random.next(), random.next()) - 0.5
                other.append(random.next() < 0.1 ? grid + 0.1 * push : grid)
            }
            ConstrainedLUT.project(&other, side: side)
            let read = ConstrainedLUT.Cell(keeps[0].colour, side: side).read(other)
            guard simd_abs(read - keeps[0].shown).max() <= keeps[0].slack else { continue }
            let step = 0.02 + 0.1 * random.next()
            let mixed = zip(best.vertices, other).map { $0 + step * ($1 - $0) }
            #expect(ConstrainedLUT.score(mixed, training) >= best.objective * 0.9999)
        }
    }

    @Test func cancellingStopsIt() async throws {
        let training = pairs(45_000, seed: 8), checking = pairs(2_000, seed: 9, row: 100)
        let task = Task.detached { try CalibratedLUT.fitInOrder(samples: training, validation: checking) }
        try await Task.sleep(for: .milliseconds(150))
        let asked = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - asked < .milliseconds(1500))
    }
}
