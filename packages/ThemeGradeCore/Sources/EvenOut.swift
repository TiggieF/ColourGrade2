import Foundation
import simd

/// Evens out exposure, warmth and tint across photos of one scene (N25).
///
/// Exposure, warmth and tint are gains in linear light, so in log space each one slides a photo along its own line:
/// brightness (log₂ luminance), warm–cool (log red over blue) and green–magenta (log green over red and blue), each
/// scaled to the control's units. Pairs of photos that show the same things give how far apart the two are on each line
/// (`Pair.gap`). From those, every photo gets a place on each line, by a robust least-squares fit (Huber), so one pair
/// that was matched wrongly doesn't move anything. That fit is convex: it has one best answer.
///
/// Then each line asks whether the set is level or follows a trend, like light through a day: a straight line through
/// the chosen photos is used when it explains most of the differences. A photo moves only when it is further than
/// `slack` from that level or line, and only back to its edge, so nothing moves further than needed and an even set
/// doesn't move at all. Chosen photos never move.
public enum EvenOut {
    public struct Settings: Sendable {
        /// How far a photo may be from the rest at no change, in control units (EV, warmth, tint).
        public var slack = SIMD3(0.03, 0.03, 0.03)
        /// Gaps further than this from the fit count less and less, so a wrong match can't pull the set.
        public var huber = 0.05
        /// A trend is used when it leaves at most this share of the spread a level would leave…
        public var trendShare = 0.5
        /// …and when it changes by at least this much across the group.
        public var trendRange = SIMD3(0.2, 0.15, 0.15)
        /// The largest change a photo may get.
        public var limit = SIMD3(2.0, 1.0, 1.0)
        public var rounds = 60
        /// A pair whose gap disagrees with the fit of all the others by more than this, on any line, is a wrong match and
        /// is left out.
        public var disagreement = 0.25

        public init() {}
    }

    /// Two photos of one group seen together: where `first` is relative to `second` on each line, in control units.
    public struct Pair: Sendable {
        public var first: Int
        public var second: Int
        public var gap: SIMD3<Double>
        /// How much this pair is trusted, 0 to 1.
        public var weight: Double

        public init(first: Int, second: Int, gap: SIMD3<Double>, weight: Double = 1) {
            self.first = first
            self.second = second
            self.gap = gap
            self.weight = weight
        }
    }

    /// The pairs that agree with each other: after a fit, the pair furthest from it is left out if it misses by more than
    /// `disagreement`, and the rest are fitted again, until every pair left agrees.
    public static func consistent(count: Int, pairs: [Pair], settings: Settings = Settings()) -> [Pair] {
        var kept = pairs
        while !kept.isEmpty {
            let place = positions(count: count, pairs: kept, settings: settings)
            let misses = kept.map { simd_reduce_max(simd_abs(place[$0.first] - place[$0.second] - $0.gap)) }
            guard let worst = misses.indices.max(by: { misses[$0] < misses[$1] }), misses[worst] > settings.disagreement else { break }
            kept.remove(at: worst)
        }
        return kept
    }

    /// Each photo's place on the three lines, from the pairs. Photos no pair reaches stay at zero.
    public static func positions(count: Int, pairs: [Pair], settings: Settings = Settings()) -> [SIMD3<Double>] {
        var place = [SIMD3<Double>](repeating: .zero, count: count)
        guard count > 1, !pairs.isEmpty else { return place }
        // A tiny pull towards zero fixes where the lines start and keeps every step solvable.
        let ridge = 1e-3
        for _ in 0..<settings.rounds {
            // Iteratively reweighted least squares: a gap far from the current fit is trusted less (Huber).
            let weights = pairs.map { pair -> SIMD3<Double> in
                let miss = simd_abs(place[pair.first] - place[pair.second] - pair.gap)
                let far = SIMD3<Double>(repeating: settings.huber) / simd_max(miss, SIMD3(repeating: 1e-12))
                return pair.weight * simd_min(SIMD3(repeating: 1), far)
            }
            var links: [[(other: Int, weight: SIMD3<Double>, gap: SIMD3<Double>)]] = Array(repeating: [], count: count)
            for (pair, weight) in zip(pairs, weights) {
                links[pair.first].append((pair.second, weight, pair.gap))
                links[pair.second].append((pair.first, weight, -pair.gap))
            }
            // Gauss-Seidel sweeps of the weighted least-squares step.
            let start = place
            for _ in 0..<50 {
                var largest = 0.0
                for i in 0..<count {
                    var sum = SIMD3<Double>.zero, total = SIMD3<Double>(repeating: ridge)
                    for (j, weight, gap) in links[i] {
                        sum += weight * (place[j] + gap)
                        total += weight
                    }
                    let next = sum / total
                    largest = max(largest, simd_reduce_max(simd_abs(next - place[i])))
                    place[i] = next
                }
                if largest < 1e-9 { break }
            }
            if zip(start, place).allSatisfy({ simd_reduce_max(simd_abs($0 - $1)) < 1e-7 }) { break }
        }
        return place
    }

    /// Where each photo should be on each line: the chosen photos' level, or a line through them when the set has a
    /// trend. Order matters: a photo's place in the list is its place in time.
    public static func targets(_ place: [SIMD3<Double>], fixed: [Bool], settings: Settings = Settings()) -> [SIMD3<Double>] {
        let count = place.count
        let chosen = (0..<count).filter { fixed[$0] }
        guard !chosen.isEmpty else { return place }
        var result = [SIMD3<Double>](repeating: .zero, count: count)
        let middle = median(chosen.map(Double.init))
        for axis in 0..<3 {
            let values = place.map { $0[axis] }
            let level = median(chosen.map { values[$0] })
            let slopes = (0..<count).filter { !fixed[$0] && Double($0) != middle }.map { (values[$0] - level) / (Double($0) - middle) }
            let slope = slopes.isEmpty ? 0 : median(slopes)
            let line = (0..<count).map { level + slope * (Double($0) - middle) }
            let levelMiss = spread(zip(values, Array(repeating: level, count: count)).map { $0 - $1 })
            let lineMiss = spread(zip(values, line).map { $0 - $1 })
            let trend = lineMiss < settings.trendShare * levelMiss && abs(slope) * Double(count - 1) > settings.trendRange[axis]
            for i in 0..<count { result[i][axis] = trend ? line[i] : level }
        }
        return result
    }

    /// The change to exposure, warmth and tint for each photo. `trust` scales each photo's change (0 to 1), such as
    /// how well it was matched; chosen photos and photos with no pairs get none.
    public static func changes(count: Int, pairs: [Pair], fixed: [Bool], trust: [Double]? = nil,
                               settings: Settings = Settings()) -> [SIMD3<Double>] {
        guard count > 1, fixed.contains(true), fixed.contains(false) else { return Array(repeating: .zero, count: count) }
        let pairs = consistent(count: count, pairs: pairs, settings: settings)
        let place = positions(count: count, pairs: pairs, settings: settings)
        let target = targets(place, fixed: fixed, settings: settings)
        var reached = [Bool](repeating: false, count: count)
        for pair in pairs where pair.weight > 0 { reached[pair.first] = true; reached[pair.second] = true }
        return (0..<count).map { i in
            guard !fixed[i], reached[i] else { return .zero }
            let miss = place[i] - target[i]
            let beyond = simd_max(simd_abs(miss) - settings.slack, .zero)
            let change = -simd_sign(miss) * beyond * (trust?[i] ?? 1)
            return simd_clamp(change, -settings.limit, settings.limit)
        }
    }

    /// Photos far from the rest of their set: further than `threshold` on any line from the median of all photos, or
    /// from a Theil–Sen line through them when the set changes steadily, such as over a day. Only photos that pairs
    /// reach count, and fewer than four of them mark nothing.
    public static func outliers(count: Int, pairs: [Pair], threshold: SIMD3<Double>, settings: Settings = Settings()) -> [Bool] {
        let pairs = consistent(count: count, pairs: pairs, settings: settings)
        var reached = [Bool](repeating: false, count: count)
        for pair in pairs where pair.weight > 0 { reached[pair.first] = true; reached[pair.second] = true }
        let members = (0..<count).filter { reached[$0] }
        guard members.count >= 4 else { return Array(repeating: false, count: count) }
        let place = positions(count: count, pairs: pairs, settings: settings)
        var result = [Bool](repeating: false, count: count)
        for axis in 0..<3 {
            let values = members.map { place[$0][axis] }
            let level = median(values)
            var slopes: [Double] = []
            for a in 0..<members.count {
                for b in (a + 1)..<members.count { slopes.append((values[b] - values[a]) / Double(members[b] - members[a])) }
            }
            let slope = median(slopes)
            let intercept = median(zip(members, values).map { $1 - slope * Double($0) })
            let line = members.map { intercept + slope * Double($0) }
            let levelMiss = spread(values.map { $0 - level }), lineMiss = spread(zip(values, line).map { $0 - $1 })
            let span = Double((members.last ?? 0) - (members.first ?? 0))
            let trend = lineMiss < settings.trendShare * levelMiss && abs(slope) * span > settings.trendRange[axis]
            for (k, i) in members.enumerated() where abs(values[k] - (trend ? line[k] : level)) > threshold[axis] { result[i] = true }
        }
        return result
    }

    /// The upper middle value, as the Overview's groups use.
    public static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    /// The median distance from the median: how spread the values are, ignoring a few far ones.
    public static func spread(_ values: [Double]) -> Double {
        let centre = median(values)
        return median(values.map { abs($0 - centre) }) + 1e-9
    }
}
