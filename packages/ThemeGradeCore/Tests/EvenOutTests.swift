import Foundation
import simd
import Testing
@testable import ThemeGradeCore

/// N25: the fit alone, from gaps between photos. Gaps are in control units, so a photo's change is minus its jump.
struct EvenOutTests {
    /// A repeatable spread of numbers in -1...1.
    private func noise(_ seed: Int) -> SIMD3<Double> {
        func one(_ k: Int) -> Double { let v = sin(Double(seed * 7 + k * 13) * 12.9898) * 43758.5453; return 2 * (v - v.rounded(.down)) - 1 }
        return SIMD3(one(1), one(2), one(3))
    }

    /// Pairs of neighbours up to four apart, from where each photo really is, with a little measuring noise.
    private func pairs(_ places: [SIMD3<Double>], noise size: Double = 0.01, wrong: Set<Int> = []) -> [EvenOut.Pair] {
        var result: [EvenOut.Pair] = []
        for i in places.indices {
            for j in (i + 1)..<min(places.count, i + 5) {
                let index = result.count
                let gap = places[i] - places[j] + size * noise(1000 + index) + (wrong.contains(index) ? SIMD3(0.8, -0.6, 0.5) : .zero)
                result.append(EvenOut.Pair(first: i, second: j, gap: gap))
            }
        }
        return result
    }

    @Test func randomShiftsAreTakenOut() {
        var before = 0.0, after = 0.0
        for set in 0..<20 {
            let shifts = (0..<12).map { $0 == 0 ? SIMD3<Double>.zero : SIMD3(0.6, 0.3, 0.3) * noise(100 * set + $0) }
            let fixed = (0..<12).map { $0 == 0 }
            let change = EvenOut.changes(count: 12, pairs: pairs(shifts), fixed: fixed)
            #expect(change[0] == .zero)
            for i in 1..<12 {
                before += simd_length(shifts[i])
                after += simd_length(shifts[i] + change[i])
            }
        }
        print("N25 fit: random shifts \(before / 220) → \(after / 220)")
        #expect(after < 0.2 * before)
    }

    @Test func aWrongMatchDoesNotPullTheSet() {
        let fixed = (0..<12).map { $0 == 5 }
        // Even photos, but three pairs were matched wrongly by a lot.
        let change = EvenOut.changes(count: 12, pairs: pairs(Array(repeating: .zero, count: 12), wrong: [3, 17, 30]), fixed: fixed)
        #expect(change.allSatisfy { simd_reduce_max(simd_abs($0)) < 0.05 })
    }

    @Test func wrongMatchesAreLeftOut() {
        let places = (0..<12).map { 0.3 * noise(50 + $0) }
        let all = pairs(places, wrong: [3, 17, 30])
        let kept = EvenOut.consistent(count: 12, pairs: all)
        #expect(kept.count == all.count - 3)
        #expect(!kept.contains { simd_reduce_max(simd_abs($0.gap - (places[$0.first] - places[$0.second]))) > 0.1 })
    }

    @Test func anEvenSetStays() {
        let places = (0..<12).map { 0.008 * noise($0) }
        let change = EvenOut.changes(count: 12, pairs: pairs(places), fixed: (0..<12).map { $0 == 4 })
        #expect(change.allSatisfy { $0 == .zero })
    }

    @Test func aDaysLightKeepsItsOrder() {
        // Morning to evening: brighter and warmer each photo. Noon is chosen. Two photos jump.
        let day = (0..<12).map { n -> SIMD3<Double> in let t = Double(n) / 11; return SIMD3(-0.4 + 0.6 * t, -0.35 + 0.7 * t, 0) }
        var seen = day
        seen[3] += SIMD3(0.4, -0.25, 0.2)
        seen[9] += SIMD3(-0.3, 0.3, -0.2)
        let change = EvenOut.changes(count: 12, pairs: pairs(seen), fixed: (0..<12).map { $0 == 6 })
        let after = zip(seen, change).map { $0 + $1 }
        #expect(zip(after, after.dropFirst()).allSatisfy { $0.y < $1.y && $0.x < $1.x })
        #expect(simd_length(after[3] - day[3]) < 0.1 && simd_length(after[9] - day[9]) < 0.1)
        for i in 0..<12 where i != 3 && i != 9 { #expect(simd_length(change[i]) < 0.03) }
    }

    @Test func outliersAreTheJumpsNotTheTrend() {
        let threshold = SIMD3(0.25, 0.15, 0.15)
        var even = (0..<12).map { 0.02 * noise($0) }
        even[4] += SIMD3(0.6, 0, 0)
        even[9] += SIMD3(0, -0.35, 0)
        #expect(EvenOut.outliers(count: 12, pairs: pairs(even), threshold: threshold).enumerated().filter(\.element).map(\.offset) == [4, 9])
        // A day brightening and warming steadily has no outliers until one photo jumps out of it.
        var day = (0..<12).map { n -> SIMD3<Double> in let t = Double(n) / 11; return SIMD3(-0.4 + 0.6 * t, -0.35 + 0.7 * t, 0) }
        #expect(!EvenOut.outliers(count: 12, pairs: pairs(day), threshold: threshold).contains(true))
        day[7] += SIMD3(0, 0, 0.3)
        #expect(EvenOut.outliers(count: 12, pairs: pairs(day), threshold: threshold).enumerated().filter(\.element).map(\.offset) == [7])
        #expect(!EvenOut.outliers(count: 3, pairs: pairs([.zero, .zero, SIMD3(1, 0, 0)]), threshold: threshold).contains(true))
    }

    @Test func photosNoPairReachesStay() {
        let fixed = [true, false, false, false]
        let change = EvenOut.changes(count: 4, pairs: [EvenOut.Pair(first: 0, second: 1, gap: SIMD3(0, 0.4, 0))], fixed: fixed)
        #expect(change[2] == .zero && change[3] == .zero && change[1].y > 0.3)
        #expect(EvenOut.changes(count: 1, pairs: [], fixed: [false]) == [.zero])
        #expect(EvenOut.median([3, 1, 2]) == 2 && EvenOut.spread([1, 1, 1, 9]) < 1e-6)
    }
}
