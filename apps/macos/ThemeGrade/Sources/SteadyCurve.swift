import Foundation

/// Finds the plainest light correction that still follows the readings.
///
/// One convex problem covers a whole uninterrupted stretch: stay close to each reading, and pay for
/// every change of level (which leaves holds) and every change of slope (which leaves straight ramps).
/// The anchor, the maximum correction, the speed limit and the return to the saved grade are limits,
/// so every answer obeys them. A primal-dual interior-point method solves it. Each step factors one
/// five-diagonal matrix, so the time grows in line with the number of frames.
enum SteadyCurve {
    /// Corrections may move by at most this much per second.
    static let speed = 1.0

    struct Weights {
        /// Cost of a change of level and of a change of slope, per unit of reading noise.
        /// Chosen on made-up shots that the tests do not use. See stage N16 in docs/next-stage-plans.md.
        var level = 0.4
        var slope = 0.1
        /// A reading this many noise units away stops pulling harder.
        var outlier = 1.5
    }

    /// `times` start at the anchor. A zero in `seconds` marks a reading to ignore.
    /// `end` is the moment the correction must be back at zero.
    static func solve(times: [Double], seconds: [Double], readings: [Double], limit: Double, end: Double? = nil,
                      noiseFloor: Double, weights: Weights = Weights()) throws -> [Double] {
        let count = times.count
        guard count > 1, limit > 0, zip(seconds, readings).dropFirst().contains(where: { $0 > 0 && $1 != 0 }) else {
            return [Double](repeating: 0, count: count)
        }
        let nodes = times + (end.map { [$0] } ?? [])
        let gaps = zip(nodes.dropFirst(), nodes).map { $0 - $1 }
        let frame = seconds.reduce(0, +) / Double(max(1, seconds.count { $0 > 0 }))
        let noise = max(noiseFloor, self.noise(times: times, seconds: seconds, readings: readings))
        // Noise averages out over time, so denser frames need less smoothing.
        let scale = noise / frame.squareRoot()
        var problem = Problem(gaps: gaps, pull: seconds.map { $0 / frame }, readings: readings, limit: limit,
                              closed: end != nil, level: weights.level * scale, slope: weights.slope * scale,
                              outlier: weights.outlier * noise)
        return Array(try problem.solve().prefix(count))
    }

    /// Robust noise level: how far readings sit from the line through their neighbours.
    /// A steady change of light does not count.
    static func noise(times: [Double], seconds: [Double], readings: [Double]) -> Double {
        let used = times.indices.dropFirst().filter { seconds[$0] > 0 }
        guard used.count > 2 else { return 0 }
        var misses = zip(used, zip(used.dropFirst(), used.dropFirst(2))).map { a, rest -> Double in
            let (b, c) = rest
            let share = (times[b] - times[a]) / (times[c] - times[a])
            let miss = readings[b] - readings[a] - (readings[c] - readings[a]) * share
            return abs(miss) / (1 + share * share + (1 - share) * (1 - share)).squareRoot()
        }
        misses.sort()
        return 1.4826 * misses[misses.count / 2]
    }

    /// `|value| <= bound`. With a price, the bound is free to grow and each unit of it is charged.
    private struct Band {
        var bound: Double
        let price: Double?
        var above: Double, below: Double      // room left on each side
        var push: Double, pull: Double        // multiplier on each side
        // Linearised effect on the curve, and the pieces needed to recover the step.
        private(set) var stiffness = 0.0, force = 0.0
        private var ratioAbove = 0.0, ratioBelow = 0.0, excess = 0.0, centre = 0.0
        private var stepAbove = 0.0, stepBelow = 0.0, stepPush = 0.0, stepPull = 0.0, stepBound = 0.0

        /// Starts centred at a value of zero.
        init(limit: Double, centre: Double) {
            (bound, price, above, below) = (limit, nil, limit, limit)
            (push, pull) = (centre / limit, centre / limit)
        }

        init(price: Double, centre: Double) {
            let start = 2 * centre / price
            (bound, self.price, above, below) = (start, price, start, start)
            (push, pull) = (price / 2, price / 2)
        }

        var gap: Double { push * above + pull * below }

        mutating func linearise(_ centre: Double) {
            self.centre = centre
            ratioAbove = push / above
            ratioBelow = pull / below
            stiffness = ratioAbove + ratioBelow
            force = centre / above - centre / below
            if let price {
                excess = centre / above + centre / below - price
                let lean = (ratioAbove - ratioBelow) / stiffness
                force -= lean * excess
                stiffness = 4 * ratioAbove * ratioBelow / stiffness
            }
        }

        /// The largest step, up to `most`, that keeps every room and multiplier positive.
        mutating func advance(_ change: Double, most: Double) -> Double {
            stepBound = price == nil ? 0 : (excess + (ratioAbove - ratioBelow) * change) / (ratioAbove + ratioBelow)
            stepAbove = stepBound - change
            stepBelow = stepBound + change
            stepPush = centre / above - push - ratioAbove * stepAbove
            stepPull = centre / below - pull - ratioBelow * stepBelow
            var step = most
            if stepAbove < 0 { step = min(step, -above / stepAbove) }
            if stepBelow < 0 { step = min(step, -below / stepBelow) }
            if stepPush < 0 { step = min(step, -push / stepPush) }
            if stepPull < 0 { step = min(step, -pull / stepPull) }
            return step
        }

        mutating func take(_ step: Double) {
            bound += step * stepBound
            above += step * stepAbove
            below += step * stepBelow
            push += step * stepPush
            pull += step * stepPull
        }
    }

    private struct Problem {
        let gaps: [Double], pull: [Double], readings: [Double], closed: Bool
        var curve: [Double], strays: [Double]
        var stray: [Band?], level: [Band], steps: [Band], speeds: [Band], bends: [Band]

        init(gaps: [Double], pull: [Double], readings: [Double], limit: Double, closed: Bool,
             level levelPrice: Double, slope slopePrice: Double, outlier: Double) {
            let centre = 0.1
            (self.gaps, self.pull, self.readings, self.closed) = (gaps, pull, readings, closed)
            curve = [Double](repeating: 0, count: gaps.count + 1)
            strays = [Double](repeating: 0, count: readings.count)
            stray = pull.enumerated().map { $0 > 0 && $1 > 0 ? Band(price: $1 * outlier, centre: centre) : nil }
            level = curve.map { _ in Band(limit: limit, centre: centre) }
            steps = gaps.map { _ in Band(price: levelPrice, centre: centre) }
            speeds = gaps.map { Band(limit: $0 * SteadyCurve.speed, centre: centre) }
            bends = gaps.dropFirst().map { _ in Band(price: slopePrice, centre: centre) }
        }

        mutating func solve() throws -> [Double] {
            let last = curve.count - 1
            let pairs = Double(2 * (stray.count { $0 != nil } + level.count + steps.count + speeds.count + bends.count))
            var centring = 0.1
            for _ in 0..<120 {
                try Task.checkCancellation()
                let gap = stray.reduce(0) { $0 + ($1?.gap ?? 0) } + [level, steps, speeds, bends].reduce(0) {
                    $0 + $1.reduce(0) { $0 + $1.gap }
                }
                if gap < 1e-8 { break }
                let centre = centring * gap / pairs
                var diagonal = [Double](repeating: 0, count: curve.count), right = diagonal
                var near = diagonal, far = diagonal
                var loose = [Double](repeating: 0, count: strays.count)

                for i in readings.indices {
                    guard var band = stray[i] else { continue }
                    band.linearise(centre)
                    let miss = curve[i] - readings[i] - strays[i]
                    loose[i] = pull[i] + band.stiffness
                    let hold = pull[i] * band.stiffness / loose[i]
                    diagonal[i] += hold
                    right[i] -= hold * miss + pull[i] * band.force / loose[i]
                    stray[i] = band
                }
                for i in level.indices {
                    level[i].linearise(centre)
                    diagonal[i] += level[i].stiffness
                    right[i] -= level[i].force
                }
                for i in gaps.indices {
                    steps[i].linearise(centre)
                    speeds[i].linearise(centre)
                    let stiffness = steps[i].stiffness + speeds[i].stiffness, force = steps[i].force + speeds[i].force
                    diagonal[i] += stiffness
                    diagonal[i + 1] += stiffness
                    near[i] -= stiffness
                    right[i] += force
                    right[i + 1] -= force
                }
                for i in bends.indices {
                    bends[i].linearise(centre)
                    let before = 1 / gaps[i], after = 1 / gaps[i + 1], middle = -(before + after)
                    let stiffness = bends[i].stiffness, force = bends[i].force
                    diagonal[i] += stiffness * before * before
                    diagonal[i + 1] += stiffness * middle * middle
                    diagonal[i + 2] += stiffness * after * after
                    near[i] += stiffness * before * middle
                    near[i + 1] += stiffness * middle * after
                    far[i] += stiffness * before * after
                    right[i] -= force * before
                    right[i + 1] -= force * middle
                    right[i + 2] -= force * after
                }
                // The anchor, and the moment the saved grade returns, stay at zero.
                for fixed in closed ? [0, last] : [0] {
                    (diagonal[fixed], right[fixed], near[fixed], far[fixed]) = (1, 0, 0, 0)
                    if fixed > 0 { near[fixed - 1] = 0 }
                    if fixed > 1 { far[fixed - 2] = 0 }
                }
                // Every curve on the way obeys the limits. Once rounding outweighs the next step, keep this one.
                guard SteadyCurve.solve(diagonal: &diagonal, near: &near, far: &far, right: &right) else { break }

                var step = 1 / 0.995
                var strayStep = loose
                for i in readings.indices where stray[i] != nil {
                    strayStep[i] = (pull[i] * (curve[i] + right[i] - readings[i] - strays[i]) - stray[i]!.force) / loose[i]
                    step = stray[i]!.advance(strayStep[i], most: step)
                }
                for i in level.indices { step = level[i].advance(right[i], most: step) }
                for i in gaps.indices {
                    let change = right[i + 1] - right[i]
                    step = steps[i].advance(change, most: step)
                    step = speeds[i].advance(change, most: step)
                }
                for i in bends.indices {
                    let change = (right[i + 2] - right[i + 1]) / gaps[i + 1] - (right[i + 1] - right[i]) / gaps[i]
                    step = bends[i].advance(change, most: step)
                }
                step *= 0.995
                for i in curve.indices { curve[i] += step * right[i] }
                for i in strays.indices where stray[i] != nil {
                    strays[i] += step * strayStep[i]
                    stray[i]!.take(step)
                }
                for i in level.indices { level[i].take(step) }
                for i in gaps.indices {
                    steps[i].take(step)
                    speeds[i].take(step)
                }
                for i in bends.indices { bends[i].take(step) }
                centring = step > 0.9 ? 0.05 : step > 0.5 ? 0.2 : 0.5
            }
            return curve
        }
    }

    /// Solves a symmetric five-diagonal system in place. The answer replaces `right`.
    /// False when rounding has used up the precision of a pivot.
    private static func solve(diagonal: inout [Double], near: inout [Double], far: inout [Double],
                              right: inout [Double]) -> Bool {
        let count = diagonal.count
        // Long holds act like rigid bars. This ridge is too small to bend the answer but keeps pivots positive.
        for i in 0..<count { diagonal[i] *= 1 + 1e-13 }
        for i in 0..<count {
            guard diagonal[i] > 0 else { return false }
            let a = near[i] / diagonal[i], b = far[i] / diagonal[i]
            if i + 1 < count {
                diagonal[i + 1] -= a * near[i]
                if i + 2 < count {
                    near[i + 1] -= a * far[i]
                    diagonal[i + 2] -= b * far[i]
                    right[i + 2] -= b * right[i]
                }
                right[i + 1] -= a * right[i]
            }
            right[i] /= diagonal[i]
            near[i] = a
            far[i] = b
        }
        for i in stride(from: count - 2, through: 0, by: -1) {
            right[i] -= near[i] * right[i + 1]
            if i + 2 < count { right[i] -= far[i] * right[i + 2] }
        }
        return true
    }
}
