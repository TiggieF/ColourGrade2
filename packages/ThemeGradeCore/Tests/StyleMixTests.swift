import Foundation
import Testing
@testable import ThemeGradeCore

/// N27-T06: a mix is exact at a corner and the weighted average of the tables between them.
struct StyleMixTests {
    private func table(_ change: (Float, Float, Float) -> (Float, Float, Float), size: Int = 17) throws -> CubeLUT {
        let last = Float(size - 1)
        var lines = "LUT_3D_SIZE \(size)\n"
        for b in 0..<size { for g in 0..<size { for r in 0..<size {
            let c = change(Float(r) / last, Float(g) / last, Float(b) / last)
            lines += "\(c.0) \(c.1) \(c.2)\n"
        } } }
        return try CubeLUT.parse(Data(lines.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
    }

    @Test func cornersAreExactAndTheMiddleIsTheAverage() throws {
        let warm = try table { (min(1, $0 * 1.1), $1, $2 * 0.9) }
        let cool = try table { ($0 * 0.9, $1, min(1, $2 * 1.1)) }
        let faded = try table { (0.1 + 0.8 * $0, 0.1 + 0.8 * $1, 0.1 + 0.8 * $2) }
        let tables: [CubeLUT?] = [warm, cool, faded, nil]
        for (corner, x, y) in [(0, 0.0, 0.0), (1, 1.0, 0.0), (2, 0.0, 1.0)] {
            let mix = try StyleMix.mix(tables, weights: StyleMix.weights(x: x, y: y))
            #expect(StyleMix.points(mix) == StyleMix.points(tables[corner]!))
        }
        // The empty corner is no change.
        let none = try StyleMix.mix(tables, weights: StyleMix.weights(x: 1, y: 1))
        #expect(StyleMix.points(none) == StyleMix.points(try StyleMix.identity(size: 33)))
        // Halfway along the top edge is the average of the top two.
        let half = try StyleMix.mix(tables, weights: StyleMix.weights(x: 0.5, y: 0))
        let expected = zip(StyleMix.points(warm), StyleMix.points(cool)).map { 0.5 * $0 + 0.5 * $1 }
        #expect(zip(StyleMix.points(half), expected).allSatisfy { abs($0 - $1) < 1e-6 })
        // The middle weighs all four equally, and weights always add up to one.
        #expect(StyleMix.weights(x: 0.5, y: 0.5) == [0.25, 0.25, 0.25, 0.25])
        #expect(abs(StyleMix.weights(x: 0.3, y: 0.8).reduce(0, +) - 1) < 1e-12)
    }

    @Test func tablesOfDifferentSizesMix() throws {
        let small = try table({ (min(1, $0 * 1.1), $1, $2 * 0.9) }, size: 17)
        let large = try table({ ($0 * 0.9, $1, min(1, $2 * 1.1)) }, size: 33)
        let mix = try StyleMix.mix([small, large, nil, nil], weights: StyleMix.weights(x: 0.5, y: 0))
        #expect(mix.size == 33)
        // A grey stays grey: both tables keep green, and red and blue move in opposite directions by about the same.
        let points = StyleMix.points(mix)
        let middle = 3 * ((16 * 33 + 16) * 33 + 16)
        #expect(abs(points[middle] - points[middle + 2]) < 0.01)
    }
}
