import Foundation
import Testing
import ThemeGradeContracts
@testable import ThemeGradeCore

/// N27-T07: a person who always picks the version nearest the grade they have in mind gets there in a few picks.
struct FourChoicesTests {
    /// Muted colours with some strong ones, as photos have.
    private let picture: [Float] = (0..<4096).flatMap { i -> [Float] in
        let r = Float(i % 16) / 15, g = Float(i / 16 % 16) / 15, b = Float(i / 256) / 15, grey = (r + g + b) / 3
        return [0.6 * grey + 0.4 * r, 0.6 * grey + 0.4 * g, 0.6 * grey + 0.4 * b, 1]
    }

    private func render(_ ops: OpsV1, _ renderer: ColorRenderer) throws -> [Float] {
        let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB,
                              outputProfileID: .sRGB, globalOps: ops)
        return try renderer.render(picture, width: 64, height: 64, recipe: recipe, viewProfile: .sRGB).rgba
    }

    @Test func aFewPicksReachTheGradeInMind() throws {
        let renderer = try ColorRenderer(backend: .cpu)
        let start = OpsV1()
        let shown = try render(start, renderer)
        let units = try FourChoices.units { step in
            try FourChoices.difference(shown, render(FourChoices.ops(start, step, units: FourChoices.Point(1, 1, 1, 1)), renderer))
        }
        var random = SeededRandom(seed: 7)
        var reached = 0, picksNeeded: [Int] = []
        for trial in 0..<10 {
            // A hidden grade ΔE 10 to 25 away.
            var target: [Float] = [], away = 0.0
            repeat {
                let point = FourChoices.Point(random.normal(), random.normal(), random.normal(), random.normal()) * 1.2
                target = try render(FourChoices.ops(start, point, units: units), renderer)
                away = FourChoices.difference(shown, target)
            } while away < 10 || away > 25
            var search = FourChoices(seed: UInt64(100 + trial))
            var best = away, needed = 0
            for pick in 1...8 {
                let options = search.options()
                let distances = try options.map { try FourChoices.difference(render(FourChoices.ops(start, $0, units: units), renderer), target) }
                let chosen = distances.indices.min { distances[$0] < distances[$1] }!
                search.choose(chosen, of: options)
                if distances[chosen] <= 2.5, needed == 0 { needed = pick }
                best = min(best, distances[chosen])
            }
            print("N27-T07 trial \(trial + 1): ΔE \(away) at the start, \(best) after 8 picks" + (needed > 0 ? ", within 2.5 after \(needed)" : ""))
            if needed > 0 { reached += 1; picksNeeded.append(needed) }
        }
        print("N27-T07 within ΔE 2.5 in \(reached) of 10 trials; picks needed \(picksNeeded.sorted())")
        #expect(reached >= 9)
    }

    @Test func repeatsForTheSameSeedAndStaysInRange() {
        var a = FourChoices(seed: 3), b = FourChoices(seed: 3)
        let first = a.options(), second = b.options()
        #expect(first == second)
        a.choose(2, of: first)
        b.choose(2, of: second)
        #expect(a.options() == b.options())
        let wild = FourChoices.ops(OpsV1(), FourChoices.Point(99, -99, 99, -99), units: FourChoices.Point(1, 1, 1, 1))
        #expect(wild.exposureEV == 4 && wild.warmth == -1 && wild.contrast == 1.5 && wild.saturation == 0)
        #expect((try? wild.validated()) != nil)
    }
}
