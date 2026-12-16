import AVFoundation
import simd
import Testing
import ThemeGradeContracts
@testable import ThemeGrade

/// Stage N16. The solver's weights were chosen on other shapes and seeds than these.
struct SteadyLightTests {
    /// SplitMix64, so every run sees the same noise.
    private struct Noise: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func normal() -> Double {
            (-2 * log(Double.random(in: 1e-300..<1, using: &self))).squareRoot()
                * cos(2 * .pi * Double.random(in: 0..<1, using: &self))
        }
    }

    private static func reach(_ time: Double, _ start: Double, _ length: Double) -> Double {
        min(1, max(0, (time - start) / length))
    }
    private static let shots: [(name: String, light: @Sendable (Double) -> Double)] = [
        ("steady", { _ in 0 }),
        ("slow ramp", { 0.8 * reach($0, 2, 6) }),
        ("passing cloud", { -0.6 * reach($0, 4, 0.8) + 0.6 * reach($0, 7, 0.8) }),
        ("sun to interior", { -1.1 * reach($0, 4, 1.5) })
    ]
    private static let rate = 24.0

    private func readings(_ light: (Double) -> Double, noise: Double, seed: UInt64, count: Int = 240) -> [LightingMeasurement] {
        var random = Noise(state: seed)
        return (0..<count).map { i in
            let ev = light(Double(i) / Self.rate) + (i == 0 ? 0 : noise * random.normal())
            return LightingMeasurement(index: i, time: CMTime(value: Int64(i), timescale: 24),
                duration: CMTime(value: 1, timescale: 24),
                meter: LightingMeter(luminance: 0.18 * exp2(ev), redGreen: 0, blueGreen: 0))
        }
    }

    /// The correction this stage replaced: a 125 ms triangular average, then the speed limit and the cap.
    static func before(_ readings: [LightingMeasurement]) -> [Double] {
        let wanted = readings.map { log2(readings[0].meter!.luminance / $0.meter!.luminance) }
        var curve = [0.0]
        for i in wanted.indices.dropFirst() {
            var sum = 0.0, weight = 0.0
            for j in max(0, i - 3)...min(wanted.count - 1, i + 3) {
                let share = max(0, 0.125 - Double(abs(i - j)) / rate)
                sum += share * wanted[j]
                weight += share
            }
            let last = curve[i - 1], step = 1 / rate
            curve.append(min(1.25, last + step, max(-1.25, last - step, sum / weight)))
        }
        return curve
    }

    private func error(_ curve: [Double], _ truth: [Double]) -> Double {
        (zip(curve, truth).reduce(0) { $0 + pow($1.0 - $1.1, 2) } / Double(truth.count)).squareRoot()
    }

    /// How much the correction moves when the light does not, in EV a second.
    private func wobble(_ curve: [Double], _ truth: [Double]) -> Double {
        let off = zip(curve, truth).map(-)
        return zip(off.dropFirst(), off).reduce(0) { $0 + abs($1.0 - $1.1) } * Self.rate / Double(off.count - 1)
    }

    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    private func saved(_ corrections: [LightingCorrection], _ readings: [LightingMeasurement],
                       anchors: Set<Int>) throws -> [GradeKeyframe] {
        let frames = try readings.indices.map { i in
            let joins = i > 0 && corrections[i - 1].skipped == nil && corrections[i].skipped == nil && !readings[i].cut
                && CMTimeAdd(readings[i - 1].time, readings[i - 1].duration) == readings[i].time
            return LightingKeys.Frame(time: try RationalTime(readings[i].time), saved: .identity,
                wanted: try corrections[i].applying(to: .identity), joins: joins, exact: anchors.contains(i))
        }
        return try LightingKeys.write(frames, over: [])
    }

    private func playback(_ keys: [GradeKeyframe]) -> (RationalTime) -> OpsV1 {
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        recipe.globalKeyframes = keys
        return { recipe.resolved(at: $0).globalOps }
    }

    /// N16-T01 and N16-T04, on the same 120 made-up shots.
    @Test func steadierAndCloserWithAFewKeys() throws {
        var ratios: [Double] = [], wobbles: [Double] = [], keys: [Double] = [], apart = 0.0
        for shot in Self.shots {
            for noise in [0.01, 0.03, 0.06] {
                var totals = SIMD4<Double>.zero
                for seed in UInt64(0)..<10 {
                    let light = readings(shot.light, noise: noise, seed: 4_000 + seed)
                    let truth = light.indices.map { -shot.light(Double($0) / Self.rate) }
                    let old = Self.before(light)
                    let solved = try AdaptiveLighting.solve(light, settings: LightingSettings(exposure: true, anchors: [0]))
                    let new = solved.map(\.changes.x)
                    let scores = SIMD4(error(old, truth), error(new, truth), wobble(old, truth), wobble(new, truth))
                    #expect(scores.y <= scores.x + 0.001, "\(shot.name) at \(noise) EV, seed \(seed)")
                    totals += scores / 10
                    let recipe = try saved(solved, light, anchors: [0])
                    let play = playback(recipe)
                    keys.append(Double(recipe.count) / 10)
                    for i in light.indices {
                        apart = max(apart, abs(play(try RationalTime(light[i].time)).exposureEV - new[i]))
                    }
                }
                ratios.append(totals.y / totals.x)
                wobbles.append(totals.w / totals.z)
                print(String(format: "N16 %@ noise %.2f: error %.4f to %.4f EV, wobble %.3f to %.3f EV/s", shot.name, noise,
                             totals.x, totals.y, totals.z, totals.w))
            }
        }
        print("N16 median error ratio \(median(ratios)), worst wobble ratio \(wobbles.max()!), median keys a second \(median(keys)), most \(keys.max()!), playback apart \(apart) EV")
        #expect(median(ratios) <= 0.7)
        #expect(wobbles.allSatisfy { $0 <= 0.3 })
        #expect(median(keys) <= 1)
        #expect(apart <= 0.002)
    }

    /// N16-T02. 1.1 EV over 1.5 seconds, from a clean signal up to the noisiest.
    @Test(arguments: [0, 0.01, 0.03, 0.06]) func realChangesComeThroughOnTime(noise: Double) throws {
        for seed in UInt64(0)..<10 {
            let light = readings(Self.shots[3].light, noise: noise, seed: 7_000 + seed)
            let curve = try AdaptiveLighting.solve(light, settings: LightingSettings(exposure: true, anchors: [0])).map(\.changes.x)
            let i = try #require(curve.firstIndex { $0 >= 0.55 })
            let midpoint = (Double(i - 1) + (0.55 - curve[i - 1]) / (curve[i] - curve[i - 1])) / Self.rate
            #expect(abs(midpoint - 4.75) <= 1 / Self.rate, "seed \(seed), midpoint \(midpoint)")
            #expect(curve.max()! < 1.15 && curve.min()! > -0.05, "seed \(seed)")
        }
    }

    /// N16-T03 and N16-T04. Random shots with every boundary the review can make.
    @Test func everyLimitHoldsOnRandomShots() throws {
        var random = Noise(state: 16)
        func chance(_ odds: Double) -> Bool { Double.random(in: 0..<1, using: &random) < odds }
        for trial in 0..<300 {
            var settings = LightingSettings(exposure: chance(0.8), balance: chance(0.6))
            settings.strength = [0.25, 0.5, 1][Int.random(in: 0..<3, using: &random)]
            settings.maxEV = [0.25, 0.75, 1.25, 2][Int.random(in: 0..<4, using: &random)]
            settings.steadiness = Double.random(in: 0...1, using: &random)
            let count = Int.random(in: 2...160, using: &random), noise = Double.random(in: 0...0.08, using: &random)
            var light = [LightingMeasurement](), tick: Int64 = 0, level = SIMD3<Double>.zero
            settings.anchors = [0]
            for i in 0..<count {
                let length = chance(0.2) ? Int64.random(in: 2...12, using: &random) : 1
                if chance(0.03) { tick += 5 }
                if chance(0.04) { level += SIMD3(Double.random(in: -1...1, using: &random),
                    Double.random(in: -0.2...0.2, using: &random), Double.random(in: -0.2...0.2, using: &random)) }
                if chance(0.04) { settings.anchors.insert(i) }
                if chance(0.02) { settings.keep.insert(i) }
                let read = level + noise * SIMD3(random.normal(), random.normal(), random.normal())
                light.append(LightingMeasurement(index: i, time: CMTime(value: tick, timescale: 24),
                    duration: CMTime(value: length, timescale: 24),
                    meter: chance(0.02) ? nil : LightingMeter(luminance: 0.18 * exp2(read.x), redGreen: read.y, blueGreen: read.z),
                    cut: i > 0 && chance(0.02), skip: chance(0.02) ? .hidden : nil))
                tick += length
            }
            let taper = chance(0.5)
            let result = try AdaptiveLighting.solve(light, settings: settings, taperAtEnd: taper)
            for i in light.indices {
                let value = result[i].changes
                try #require(value.x.isFinite && value.y.isFinite && value.z.isFinite)
                #expect(abs(value.x) <= settings.maxEV && abs(value.y) <= 1 && abs(value.z) <= 1, "trial \(trial)")
                if result[i].skipped != nil || settings.anchors.contains(i) { #expect(value == .zero, "trial \(trial) frame \(i)") }
                if !settings.exposure { #expect(value.x == 0) }
                if !settings.balance { #expect(value.y == 0 && value.z == 0) }
                let length = light[i].duration.seconds + 1e-9
                let follows = i + 1 < count && !light[i + 1].cut
                    && CMTimeAdd(light[i].time, light[i].duration) == light[i + 1].time
                if follows, result[i].skipped == nil, result[i + 1].skipped == nil {
                    #expect(simd_reduce_max(simd_abs(result[i + 1].changes - value)) <= length, "trial \(trial) frame \(i)")
                }
                // The saved grade comes back by the end of the range, or one speed-limited step after it.
                if taper, i + 1 == count { #expect(simd_reduce_max(simd_abs(value)) <= length, "trial \(trial)") }
            }
            let play = playback(try saved(result, light, anchors: settings.anchors))
            for i in light.indices {
                let wanted = try result[i].applying(to: .identity), shown = play(try RationalTime(light[i].time))
                if result[i].changes == .zero, result[i].skipped != nil || settings.anchors.contains(i) {
                    #expect(shown == .identity, "trial \(trial) frame \(i)")
                }
                #expect(abs(shown.exposureEV - wanted.exposureEV) <= 0.002 && abs(shown.warmth - wanted.warmth) <= 0.002
                        && abs(shown.tint - wanted.tint) <= 0.002, "trial \(trial) frame \(i)")
                // A subject layer accepts nothing but exposure and white balance.
                try LocalLayerV1.Placement.beforeGrade.validate(shown)
            }
        }
    }

    /// The answer has to beat any other curve inside the limits, or it is not the minimum.
    @Test func noOtherCurveScoresBetter() throws {
        var random = Noise(state: 3)
        let weights = SteadyCurve.Weights(), rate = Self.rate
        for trial in 0..<40 {
            let times = (0..<120).map { Double($0) / rate }
            let wanted = times.map { -Self.shots[1 + trial % 3].light($0 * 2) + ($0 == 0 ? 0 : 0.03 * random.normal()) }
            let limit = trial.isMultiple(of: 2) ? 1.25 : 0.4
            let curve = try SteadyCurve.solve(times: times, seconds: .init(repeating: 1 / rate, count: 120),
                                              readings: wanted, limit: limit, noiseFloor: 0.01)
            let noise = max(0.01, SteadyCurve.noise(times: times, seconds: .init(repeating: 1 / rate, count: 120), readings: wanted))
            func score(_ c: [Double]) -> Double {
                let edge = weights.outlier * noise, scale = noise * rate.squareRoot()
                let slopes = zip(c.dropFirst(), c).map { ($0 - $1) * rate }
                return zip(c, wanted).dropFirst().reduce(0) { total, pair in
                    let miss = abs(pair.0 - pair.1)
                    return total + (miss <= edge ? miss * miss / 2 : edge * (miss - edge / 2))
                } + weights.level * scale * zip(c.dropFirst(), c).reduce(0) { $0 + abs($1.0 - $1.1) }
                  + weights.slope * scale * zip(slopes.dropFirst(), slopes).reduce(0) { $0 + abs($1.0 - $1.1) }
            }
            let best = score(curve)
            for _ in 0..<50 {
                let from = Int.random(in: 1..<120, using: &random), to = Int.random(in: from..<120, using: &random)
                let lift = Double.random(in: -0.02...0.02, using: &random)
                var other = curve
                for i in 1..<120 {
                    let moved = curve[i] + (from...to ~= i ? lift : 0)
                    other[i] = min(limit, other[i - 1] + 1 / rate, max(-limit, other[i - 1] - 1 / rate, moved))
                }
                #expect(score(other) >= best - 1e-6, "trial \(trial)")
            }
        }
    }

    @Test func rampsJoinKeysTheGradeAlreadyHas() throws {
        let times = try (0..<12).map { try RationalTime(ticks: Int64($0), timescale: 24) }
        let look = OpsV1(exposureEV: 0.2, warmth: 0.1, contrast: 1.18)
        func frame(_ i: Int, _ ev: Double, joins: Bool = true, exact: Bool = false) throws -> LightingKeys.Frame {
            try .init(time: times[i], saved: look, wanted: LightingCorrection(changes: SIMD3(ev, 0, 0)).applying(to: look),
                      joins: joins, exact: exact)
        }
        // The grade's own key on frame 4 repeats the look, and a later one changes it after a cut.
        let after = OpsV1(exposureEV: -0.3)
        let existing = [GradeKeyframe(sourceTime: times[0], ops: look, interpolation: .hold),
                        GradeKeyframe(sourceTime: times[4], ops: look, interpolation: .hold),
                        GradeKeyframe(sourceTime: times[10], ops: after, interpolation: .linear)]
        var frames = try (0..<10).map { try frame($0, Double(max(0, $0 - 1)) * 0.02, joins: $0 > 0, exact: (3...5).contains($0)) }
        frames.append(.init(time: times[10], saved: after, wanted: after))
        let play = playback(try LightingKeys.write(frames, over: existing))
        for i in 0..<10 {
            let shown = play(times[i])
            #expect(abs(shown.exposureEV - frames[i].wanted.exposureEV) < 0.002, "frame \(i)")
            #expect(shown.contrast == look.contrast && shown.warmth == look.warmth && shown.curve == look.curve)
        }
        #expect(play(times[0]) == look && play(times[10]) == after && play(times[11]) == after)
        // Nothing to correct leaves the grade's keys as they were.
        let still = try (0..<10).map { try frame($0, 0, joins: $0 > 0) }
        #expect(try LightingKeys.write(still, over: existing) == existing)
    }

    /// N16-T06. Run it with `-c release` for the longest shot the app accepts. Every control is on, up to the saved keys.
    @Test func longShotsSolveInLinearTimeAndCancel() async throws {
        func long(_ count: Int) -> [LightingMeasurement] {
            var random = Noise(state: 1)
            return (0..<count).map { i in
                let t = Double(i) / Self.rate, drift = 0.6 * sin(t / 9) + (Int(t) / 20 % 2 == 0 ? 0 : 0.3)
                return LightingMeasurement(index: i, time: CMTime(value: Int64(i), timescale: 24),
                    duration: CMTime(value: 1, timescale: 24),
                    meter: LightingMeter(luminance: 0.18 * exp2(drift + 0.03 * random.normal()),
                        redGreen: 0.1 * drift + 0.01 * random.normal(), blueGreen: -0.1 * drift + 0.01 * random.normal()))
            }
        }
        let settings = LightingSettings(exposure: true, balance: true, anchors: [0])
        func time(_ shot: [LightingMeasurement]) throws -> Duration {
            try (0..<2).map { _ in
                try ContinuousClock().measure {
                    _ = try saved(AdaptiveLighting.solve(shot, settings: settings), shot, anchors: [0])
                }
            }.min()!
        }
        #if DEBUG
        let count = 2_000 // An unoptimised build is some thirty times slower, and other tests share the machine.
        #else
        let count = 10_000
        #endif
        let whole = long(count), quarter = try time(long(count / 4)), full = try time(whole)
        print("N16 \(count / 4) frames \(quarter), \(count) frames \(full)")
        // Four times the frames. Time that grew with the square would take sixteen times as long.
        #expect(full < quarter * 10)
        #if !DEBUG
        #expect(full < .seconds(1))
        #endif
        let task = Task.detached {
            while !Task.isCancelled { await Task.yield() }
            return try AdaptiveLighting.solve(whole, settings: settings)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
