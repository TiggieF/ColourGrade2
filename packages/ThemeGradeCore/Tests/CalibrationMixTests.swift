import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCore

final class CalibrationMixTests: XCTestCase {
    private typealias RGB = SIMD3<Double>
    private func table() throws -> CubeLUT {
        var values: [Float] = []
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 {
                    values += [Float(r) / 32, Float(g) / 32 + 0.3, Float(b) / 32 + 0.45]
                }
            }
        }
        return try CubeLUT.make(CubeTable(size: 17, vertices: values))
    }

    private func mapped(_ colour: RGB, by cube: CubeLUT) -> RGB {
        let input = [Float(colour.x), Float(colour.y), Float(colour.z)]
        let result = CubeTable(size: cube.size, vertices: cube.vertices).trilinear(input[...])
        return RGB(result[0], result[1], result[2])
    }

    func testSwatchGuideRetainsVariationAndProtectionWins() throws {
        let base = try table()
        let from = RGB(0.34, 0.55, 0.48), to = RGB(0.24, 0.61, 0.78)
        var mix = CalibrationMix()
        XCTAssertEqual(try mix.applying(to: base).digest, base.digest)
        mix.guide = .init(from: from, to: to)
        let guided = try mix.applying(to: base)
        XCTAssertLessThan(abs((mapped(from, by: guided) - to).max()), 0.00001)
        XCTAssertLessThan(abs((mapped(from, by: guided) - to).min()), 0.00001)
        XCTAssertGreaterThan(mapped(from + 0.02, by: guided).x, to.x)
        mix.protectedColour = from
        let safe = try mix.applying(to: base)
        let restored = try CubeLUT.load(manifest: safe.manifest, vertices: safe.canonicalVertices)
        XCTAssertEqual(restored.digest, safe.digest)
        for c in 0..<3 { XCTAssertEqual(mapped(from, by: restored)[c], from[c], accuracy: 0.00001) }
        XCTAssertEqual(mapped(RGB(1, 0, 0), by: restored), mapped(RGB(1, 0, 0), by: base))
        mix.guide?.to.z = .nan
        XCTAssertThrowsError(try mix.applying(to: base))
    }

    func testFourGuidesPreserveTargetsOrderAndProtectedSwatches() throws {
        let base = try table()
        let guides: [CalibrationMix.Guide] = [
            .init(from: RGB(0.70, 0.46, 0.32), to: RGB(0.72, 0.42, 0.30)),
            .init(from: RGB(0.51, 0.68, 0.72), to: RGB(0.39, 0.71, 0.74)),
            .init(from: RGB(0.49, 0.49, 0.48), to: RGB(0.44, 0.44, 0.44)),
            .init(from: RGB(0.27, 0.55, 0.31), to: RGB(0.30, 0.43, 0.24))
        ]
        var mix = CalibrationMix()
        mix.guides = guides
        let cube = try mix.applying(to: base)
        for pair in guides {
            let result = mapped(pair.from, by: cube)
            for c in 0..<3 { XCTAssertEqual(result[c], pair.to[c], accuracy: 0.00001) }
        }
        mix.guides.reverse()
        XCTAssertEqual(try mix.applying(to: base).digest, cube.digest)
        mix.protectedColour = guides[1].from
        let safe = try mix.applying(to: base)
        for c in 0..<3 {
            XCTAssertEqual(mapped(guides[1].from, by: safe)[c], guides[1].from[c], accuracy: 0.00001)
            XCTAssertEqual(mapped(guides[3].from, by: safe)[c], guides[3].to[c], accuracy: 0.00001)
        }
    }

    func testAdjacentCompatibleVertexGuidesRemainIndependent() throws {
        let base = try table()
        var mix = CalibrationMix()
        let a = RGB(0.4375, 0.5, 0.5)
        let b = RGB(0.5, 0.5, 0.5)
        mix.guides = [
            .init(from: a, to: mapped(a, by: base) + RGB(-0.025, 0.04, 0.00)),
            .init(from: b, to: mapped(b, by: base) + RGB(0.025, 0.02, -0.01))
        ]
        let cube = try mix.applying(to: base)
        for pair in mix.guides {
            let result = mapped(pair.from, by: cube)
            for c in 0..<3 { XCTAssertEqual(result[c], pair.to[c], accuracy: 0.00001) }
        }
    }

    func testSharedInfluenceIsBoundedAndDuplicatesDoNotAddTwice() throws {
        let base = try table()
        var mix = CalibrationMix()
        let p = RGB(0.375, 0.5, 0.5), q = RGB(0.625, 0.5, 0.5)
        let offset = RGB(0.10, 0.05, -0.02)
        let a = CalibrationMix.Guide(from: p, to: mapped(p, by: base) + offset)
        let b = CalibrationMix.Guide(from: q, to: mapped(q, by: base) + offset)
        mix.guides = [a, b]
        let guided = try mix.applying(to: base)
        mix.guides = [a, a, b, b]
        XCTAssertEqual(try mix.applying(to: base).digest, guided.digest)
        // At the midpoint both guides have nearly full weight. Their corrections
        // must not stack and overshoot what either guide requested.
        let mid = RGB(repeating: 0.5)
        let amount = mapped(mid, by: guided).x - mapped(mid, by: base).x
        XCTAssertGreaterThan(amount, 0.08)
        XCTAssertLessThanOrEqual(amount, 0.10001)
        XCTAssertEqual(mapped(.zero, by: guided), mapped(.zero, by: base))
    }

    func testRejectsConflictingSimilarSourcesAndInvalidAdditionalGuides() throws {
        let base = try table()
        let pair = CalibrationMix.Guide(from: RGB(repeating: 0.4), to: RGB(0.4, 0.3, 0.2))
        var mix = CalibrationMix()
        for distance in [0.0, 0.02] {
            mix.guides = [pair, .init(from: pair.from + distance, to: RGB(0.3, 0.7, 0.8))]
            XCTAssertThrowsError(try mix.applying(to: base)) {
                XCTAssertTrue($0.localizedDescription.contains("region"))
            }
        }
        mix.guides = [pair, .init(from: RGB(0.2, 0.4, 0.9), to: RGB(0, 0.2, .infinity))]
        XCTAssertThrowsError(try mix.applying(to: base))
        mix.guides = Array(repeating: pair, count: 5)
        XCTAssertThrowsError(try mix.applying(to: base))
    }

    func testToneColourAndSkinControls() throws {
        let base = try table()
        let skin = RGB(0.75, 0.5, 0.3125)
        let blue = RGB(0.25, 0.55, 0.75)
        var mix = CalibrationMix()
        mix.skinRetention = 1
        let shielded = try mix.applying(to: base)
        XCTAssertEqual(mapped(skin, by: shielded), skin)
        XCTAssertEqual(mapped(blue, by: shielded), mapped(blue, by: base))
        mix.skinRetention = 0
        mix.colour = 0
        let neutral = mapped(RGB(repeating: 0.5), by: try mix.applying(to: base))
        XCTAssertEqual(neutral.x, neutral.y, accuracy: 0.00001)
        XCTAssertEqual(neutral.x, neutral.z, accuracy: 0.00001)
        mix.colour = 1
        mix.tone = 0
        let chroma = mapped(RGB(repeating: 0.5), by: try mix.applying(to: base))
        XCTAssertEqual(chroma.x * 0.2126 + chroma.y * 0.7152 + chroma.z * 0.0722, 0.5, accuracy: 0.00001)
        XCTAssertGreaterThan(chroma.z, chroma.x + 0.3)
        mix.skinRetention = 1.01
        XCTAssertThrowsError(try mix.applying(to: base))
    }
}
