import Foundation
import simd
import Testing
import ThemeGradeContracts
@testable import ThemeGradeCore

/// N29: the reference's light and colours on a photo of something else.
struct MoodLUTTests {
    private let width = 96, height = 64

    /// A smooth picture: grey light and dark with a typical colour that can differ between the two.
    private func picture(dark: SIMD3<Double>, light: SIMD3<Double>) -> [Float] {
        (0..<(width * height)).flatMap { i -> [Float] in
            let x = Double(i % width) / Double(width - 1), y = Double(i / width) / Double(height - 1)
            let c = simd_clamp(dark + (light - dark) * (0.1 + 0.8 * x) + 0.06 * sin(9 * y + 4 * x) * SIMD3(1, 0.4, -0.8), .zero, .one)
            return [Float(c.x), Float(c.y), Float(c.z), 1]
        }
    }

    private var plain: [Float] { picture(dark: SIMD3(0.05, 0.05, 0.05), light: SIMD3(0.9, 0.9, 0.9)) }
    private var golden: [Float] { picture(dark: SIMD3(0.10, 0.06, 0.08), light: SIMD3(0.98, 0.80, 0.50)) }

    private func cube(_ source: [Float], _ reference: [Float]) throws -> CubeLUT {
        let data = try #require(try MoodLUT.fit(source: source, width: width, height: height,
                                                reference: reference, referenceWidth: width, referenceHeight: height))
        return try CubeLUT.parse(data, inputProfile: .sRGB, outputProfile: .sRGB)
    }

    private func apply(_ cube: CubeLUT, _ colours: [SIMD3<Double>]) throws -> [SIMD3<Double>] {
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        recipe.globalLUT = try cube.reference()
        let out = try ColorRenderer(backend: .cpu).render(colours.flatMap { [Float($0.x), Float($0.y), Float($0.z), 1] },
                                                          width: colours.count, height: 1, recipe: recipe, lut: cube, viewProfile: .sRGB).rgba
        return colours.indices.map { SIMD3(Double(out[4 * $0]), Double(out[4 * $0 + 1]), Double(out[4 * $0 + 2])) }
    }

    @Test func aPictureGivesItselfNothing() throws {
        let greys = (0...20).map { SIMD3(repeating: Double($0) / 20) } + [SIMD3(0.8, 0.3, 0.2), SIMD3(0.2, 0.4, 0.8)]
        for (now, was) in zip(try apply(cube(golden, golden), greys), greys) { #expect(simd_distance(now, was) < 0.004) }
    }

    @Test func theWarmthComesAcross() throws {
        let shown = try apply(cube(plain, golden), [SIMD3(repeating: 0.7), SIMD3(repeating: 0.5)])
        for colour in shown { #expect(colour.x > colour.z + 0.06) }
        let back = try apply(cube(golden, plain), [SIMD3(0.8, 0.62, 0.4)])
        #expect(back[0].x - back[0].z < 0.4)
    }

    @Test func greysKeepTheirOrderAndTheEndsStayNeutral() throws {
        let black = picture(dark: SIMD3(0, 0, 0.02), light: SIMD3(0.15, 0.2, 0.4))
        for (source, reference) in [(plain, golden), (golden, plain), (plain, black), (black, golden)] {
            let shown = try apply(cube(source, reference), (0...64).map { SIMD3(repeating: Double($0) / 64) })
            let light = shown.map { MoodLUT.lab($0).x }
            for (low, high) in zip(light, light.dropFirst()) { #expect(high >= low - 0.002) }
            #expect(shown[0].max() < 0.004 && shown[64].min() > 0.99)
        }
    }

    @Test func skinChangesLeast() throws {
        // Light, medium and deep skin, and a grey as light as each.
        let skins = [SIMD3(0.91, 0.73, 0.63), SIMD3(0.72, 0.50, 0.38), SIMD3(0.42, 0.27, 0.20)]
        let night = picture(dark: SIMD3(0.02, 0.04, 0.12), light: SIMD3(0.3, 0.5, 0.95)), table = try cube(plain, night)
        for skin in skins {
            let grey = MoodLUT.rgb(SIMD3(MoodLUT.lab(skin).x, 0, 0)), shown = try apply(table, [skin, grey])
            func move(_ now: SIMD3<Double>, _ was: SIMD3<Double>) -> Double {
                let change = MoodLUT.lab(now) - MoodLUT.lab(was)
                return simd_length(SIMD2(change.y, change.z))
            }
            #expect(MoodLUT.skin(SIMD2(MoodLUT.lab(skin).y, MoodLUT.lab(skin).z)) > 0.7)
            #expect(move(shown[0], skin) < 0.6 * move(shown[1], grey))
            // It is still the colour of skin, not grey or blue.
            #expect(shown[0].x > shown[0].y && shown[0].y > shown[0].z)
        }
    }

    @Test func theAnswerIsExactAndTooLittlePictureIsRefused() throws {
        let first = try MoodLUT.fit(source: plain, width: width, height: height, reference: golden, referenceWidth: width, referenceHeight: height)
        let second = try MoodLUT.fit(source: plain, width: width, height: height, reference: golden, referenceWidth: width, referenceHeight: height)
        #expect(first == second)
        var hidden = plain
        for i in stride(from: 3, to: hidden.count, by: 4) { hidden[i] = 0 }
        #expect(try MoodLUT.fit(source: hidden, width: width, height: height, reference: golden, referenceWidth: width, referenceHeight: height) == nil)
        #expect(throws: (any Error).self) {
            try MoodLUT.fit(source: [1, 1], width: 96, height: 64, reference: golden, referenceWidth: 96, referenceHeight: 64)
        }
    }

    /// N31: light and colour can each be given any strength, and both at 0 change nothing.
    @Test func lightAndColourHaveTheirOwnStrength() throws {
        let mood = try #require(try MoodLUT.mood(source: plain, width: width, height: height,
                                                 reference: golden, referenceWidth: width, referenceHeight: height))
        let whole = try MoodLUT.fit(source: plain, width: width, height: height, reference: golden, referenceWidth: width, referenceHeight: height)
        #expect(try mood.table() == whole)
        func shown(_ light: Double, _ colour: Double) throws -> [SIMD3<Double>] {
            try apply(CubeLUT.parse(mood.table(light: light, colour: colour), inputProfile: .sRGB, outputProfile: .sRGB),
                      [SIMD3(repeating: 0.25), SIMD3(repeating: 0.7)])
        }
        let greys = [SIMD3(repeating: 0.25), SIMD3(repeating: 0.7)]
        for (now, was) in zip(try shown(0, 0), greys) { #expect(simd_distance(now, was) < 0.004) }
        // Colour alone warms the greys but leaves their lightness; light alone keeps them grey.
        for (now, was) in zip(try shown(0, 1), greys) {
            #expect(now.x > now.z + 0.04)
            #expect(abs(MoodLUT.lab(now).x - MoodLUT.lab(was).x) < 0.02)
        }
        for colour in try shown(1, 0) { #expect(abs(colour.x - colour.z) < 0.01) }
        let half = try shown(1, 0.5), full = try shown(1, 1)
        #expect(half[1].x - half[1].z < full[1].x - full[1].z)
    }
}
