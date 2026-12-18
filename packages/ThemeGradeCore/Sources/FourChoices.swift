import Foundation
import ThemeGradeContracts

/// Four versions of a photo; each pick narrows down the grade the person has in mind (N27).
///
/// It is a Bayesian search with the person as the only judge, like Koyama, Sato and Goto's Sequential Gallery (2020).
/// Where the wanted grade might be is held as 2,000 weighted guesses in four controls: exposure, warmth, contrast and
/// saturation. The four versions shown are the centres of four equal parts of those guesses (weighted k-means), so any
/// pick rules out about three quarters of what remained. A pick is read with a soft choice model (multinomial logit):
/// a guess that sits nearer the picked version than the others gains weight, and an accidental pick is not fatal.
/// Steps are measured so that one unit is about ΔE 10 on this photo, which keeps the controls comparable.
public struct FourChoices: Sendable {
    public typealias Point = SIMD4<Double>

    /// How sure a pick is taken to be. Found by simulation: lower learns slowly, higher overreacts to a mistake.
    static let sureness = 10.0

    public private(set) var picks = 0
    private var guesses: [Point]
    private var weights: [Double]
    private var history: [(options: [Point], pick: Int, scale: Double)] = []
    private var random: SeededRandom

    public init(seed: UInt64 = 1, guesses count: Int = 2000) {
        random = SeededRandom(seed: seed)
        var random = random
        guesses = (0..<count).map { _ in Point(random.normal(), random.normal(), random.normal(), random.normal()) }
        weights = Array(repeating: 1 / Double(count), count: count)
        self.random = random
    }

    /// The four versions to show next, in units from the starting grade.
    public mutating func options() -> [Point] {
        var centres = seeds(4)
        var assignment = [Int](repeating: 0, count: guesses.count)
        for _ in 0..<15 {
            for (index, guess) in guesses.enumerated() {
                assignment[index] = (0..<centres.count).min { distance(guess, centres[$0]) < distance(guess, centres[$1]) } ?? 0
            }
            for cluster in centres.indices {
                var sum = Point(), total = 0.0
                for index in guesses.indices where assignment[index] == cluster {
                    sum += weights[index] * guesses[index]
                    total += weights[index]
                }
                if total > 0 { centres[cluster] = sum / total }
            }
        }
        return centres
    }

    /// The person liked `options[index]` best.
    public mutating func choose(_ index: Int, of options: [Point]) {
        guard options.indices.contains(index) else { return }
        var spread = 0.0, pairs = 0.0
        for a in options.indices { for b in options.indices where b > a { spread += distance(options[a], options[b]); pairs += 1 } }
        let entry = (options: options, pick: index, scale: max(1e-6, spread / max(1, pairs)))
        history.append(entry)
        picks += 1
        var total = 0.0
        for i in guesses.indices {
            weights[i] *= exp(Self.logLikelihood(guesses[i], [entry]))
            total += weights[i]
        }
        guard total > 0, total.isFinite else { restart(); return }
        for i in weights.indices { weights[i] /= total }
        let effective = 1 / weights.reduce(0) { $0 + $1 * $1 }
        if effective < Double(guesses.count) / 2 { resample() }
    }

    /// The best guess so far: the weighted mean of what remains.
    public var estimate: Point {
        zip(guesses, weights).reduce(Point()) { $0 + $1.1 * $1.0 }
    }

    // MARK: - Applying a point

    /// The steps taken as one unit, and what one unit is in each control.
    public static let probes = Point(0.25, 0.15, 0.1, 0.2)

    /// What one unit is in each control, so that it moves this photo by about ΔE 10. `difference` gives the mean
    /// colour difference that a move of `probes` in one control makes.
    public static func units(difference: (Point) throws -> Double) rethrows -> Point {
        var units = Point()
        for control in 0..<4 {
            var step = Point()
            step[control] = probes[control]
            let moved = try difference(step)
            // A control that barely changes this photo gets a step it can still show.
            units[control] = probes[control] * 10 / max(moved, 2)
        }
        return units
    }

    /// The starting controls moved by a point, kept inside what the colour engine supports.
    public static func ops(_ base: OpsV1, _ point: Point, units: Point) -> OpsV1 {
        func held(_ value: Double, _ range: ClosedRange<Double>) -> Double { min(range.upperBound, max(range.lowerBound, value)) }
        var ops = base
        ops.exposureEV = held(base.exposureEV + point[0] * units[0], -4...4)
        ops.warmth = held(base.warmth + point[1] * units[1], -1...1)
        ops.contrast = held(base.contrast + point[2] * units[2], 0.5...1.5)
        ops.saturation = held(base.saturation + point[3] * units[3], 0...2)
        return ops
    }

    /// Mean ΔE76 between two pictures of display-encoded sRGB with four values per pixel.
    public static func difference(_ a: [Float], _ b: [Float]) -> Double {
        let count = min(a.count, b.count) / 4
        guard count > 0 else { return 0 }
        var sum = 0.0
        for pixel in 0..<count {
            let i = pixel * 4
            func colour(_ p: [Float]) -> SIMD3<Double> {
                SIMD3(Double(max(0, min(1, p[i]))), Double(max(0, min(1, p[i + 1]))), Double(max(0, min(1, p[i + 2]))))
            }
            let d = CalibratedLUT.lab(colour(a)) - CalibratedLUT.lab(colour(b))
            sum += (d * d).sum().squareRoot()
        }
        return sum / Double(count)
    }

    // MARK: - Inside

    private func distance(_ a: Point, _ b: Point) -> Double { let d = a - b; return (d * d).sum() }

    private static func logLikelihood(_ guess: Point, _ entries: [(options: [Point], pick: Int, scale: Double)]) -> Double {
        var sum = 0.0
        for entry in entries {
            let scores = entry.options.map { option -> Double in let d = guess - option; return -sureness / entry.scale * (d * d).sum() }
            let top = scores.max() ?? 0
            sum += scores[entry.pick] - top - log(scores.reduce(0) { $0 + exp($1 - top) })
        }
        return sum
    }

    private static func logPrior(_ guess: Point) -> Double { -0.5 * (guess * guess).sum() }

    /// Weighted k-means++ starting centres.
    private mutating func seeds(_ count: Int) -> [Point] {
        var centres = [guesses[pickIndex(weights)]]
        while centres.count < count {
            let chances = guesses.indices.map { i in weights[i] * centres.map { distance(guesses[i], $0) }.min()! }
            centres.append(guesses[pickIndex(chances)])
        }
        return centres
    }

    private mutating func pickIndex(_ chances: [Double]) -> Int {
        let total = chances.reduce(0, +)
        guard total > 0 else { return Int(random.unit() * Double(chances.count)) % chances.count }
        var target = random.unit() * total
        for (index, chance) in chances.enumerated() {
            target -= chance
            if target <= 0 { return index }
        }
        return chances.count - 1
    }

    /// Draws a fresh set from the weights, then moves each guess a few Metropolis steps under every pick so far,
    /// so the set keeps its variety without forgetting anything.
    private mutating func resample() {
        let count = guesses.count
        let total = weights.reduce(0, +)
        var drawn: [Point] = []
        drawn.reserveCapacity(count)
        // Systematic resampling.
        var position = random.unit() / Double(count) * total, running = 0.0, index = 0
        for _ in 0..<count {
            while running + weights[index] < position, index < count - 1 { running += weights[index]; index += 1 }
            drawn.append(guesses[index])
            position += total / Double(count)
        }
        let mean = drawn.reduce(Point(), +) / Double(count)
        let spread = (drawn.reduce(Point()) { $0 + ($1 - mean) * ($1 - mean) } / Double(count)).squareRoot()
        let step = spread * 0.85
        var scores = drawn.map { Self.logLikelihood($0, history) + Self.logPrior($0) }
        for _ in 0..<6 {
            for i in drawn.indices {
                let proposal = drawn[i] + step * Point(random.normal(), random.normal(), random.normal(), random.normal())
                let score = Self.logLikelihood(proposal, history) + Self.logPrior(proposal)
                if log(max(1e-300, random.unit())) < score - scores[i] { drawn[i] = proposal; scores[i] = score }
            }
        }
        guesses = drawn
        weights = Array(repeating: 1 / Double(count), count: count)
    }

    private mutating func restart() {
        let count = guesses.count
        guesses = (0..<count).map { _ in Point(random.normal(), random.normal(), random.normal(), random.normal()) }
        weights = Array(repeating: 1 / Double(count), count: count)
        history.removeAll()
    }
}

/// SplitMix64, so a search repeats exactly for the same seed.
struct SeededRandom: Sendable {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// In (0, 1).
    mutating func unit() -> Double { (Double(next() >> 11) + 0.5) / 9_007_199_254_740_992 }

    mutating func normal() -> Double { (-2 * log(unit())).squareRoot() * cos(2 * .pi * unit()) }
}
