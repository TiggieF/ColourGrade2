import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradeMedia

/// Exposure is in stops. The other components use tg-color-1 warmth and green-positive tint.
struct LightingSettings: Equatable, Sendable {
    var exposure = false
    var balance = false
    var strength = 1.0
    var maxEV = 1.25
    var subjectOnly = false
    /// Meter the background independently of the tracked foreground.
    var separateBackground = false
    /// 0 follows quick changes in the readings. 1 holds through all but lasting ones.
    var steadiness = 0.5
    /// Leave small subject luminance and channel-ratio differences alone, in stops.
    var subjectTolerance = 0.0
    var anchors: Set<Int> = []
    var keep: Set<Int> = []
}

struct LightingMeter: Sendable {
    let luminance: Double
    let redGreen: Double
    let blueGreen: Double

    static func measure(_ rgba: [Float], width: Int, height: Int, patch: StillReferenceRectangle?,
                        track: (coverage: MaskPlane, confidence: MaskPlane)? = nil, balance: Bool,
                        excluding subject: MaskPlane? = nil) throws -> Self? {
        guard width > 0, height > 0, rgba.count == width * height * 4,
              patch?.isValid == true || track != nil else { return nil }
        let scale = StillReferenceRectangle.maximum
        let left = ((patch?.minX ?? 0) * width + scale - 1) / scale
        let top = ((patch?.minY ?? 0) * height + scale - 1) / scale
        let right = (patch?.maxX ?? scale) * width / scale
        let bottom = (patch?.maxY ?? scale) * height / scale
        guard right > left, bottom > top else { return nil }
        // Keep bounded statistics even for a full-frame selection. Measure source pixels,
        // never downsample over a feather edge, black bar or adjacent subject.
        let step = max(1, Int(sqrt(Double((right - left) * (bottom - top)) / 16_384)))
        var lumas = [Double](), reds = [Double](), blues = [Double]()
        var interior = 0
        for y in stride(from: top, to: bottom, by: step) {
            try Task.checkCancellation()
            for x in stride(from: left, to: right, by: step) {
                if let subject {
                    let point = MaskPoint(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height))
                    // Do not change the material being sampled as the subject moves.
                    // A crossing invalidates this patch until another anchor is selected.
                    guard subject.coverage(at: point) <= 0.01 else { return nil }
                }
                if let track {
                    let point = MaskPoint(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height))
                    guard track.coverage.coverage(at: point) >= 0.99 else { continue }
                    interior += 1
                    guard track.confidence.coverage(at: point) >= 0.8 else { continue }
                }
                let offset = (y * width + x) * 4
                guard rgba[offset + 3] >= 0.99, rgba[offset..<(offset + 3)].allSatisfy({ (0..<1).contains($0) }) else {
                    return nil
                }
                let r = pow(Double(rgba[offset]), 2.4), g = pow(Double(rgba[offset + 1]), 2.4)
                let b = pow(Double(rgba[offset + 2]), 2.4)
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                guard luma >= 0.01, max(r, g, b) < 0.995 else { return nil }
                lumas.append(luma)
                if balance {
                    guard min(r, g, b) >= 0.005 else { return nil }
                    reds.append(log2(r / g))
                    blues.append(log2(b / g))
                }
            }
        }
        // A few surviving pixels cannot stand in for a mostly uncertain subject.
        guard lumas.count >= 16, lumas.count * 5 >= interior * 4 else { return nil }
        func stableMedian(_ values: [Double], logSpace: Bool) -> Double? {
            let sorted = values.sorted()
            func quantile(_ fraction: Double) -> Double {
                let index = fraction * Double(sorted.count - 1)
                let lo = Int(index), hi = Int(ceil(index))
                return sorted[lo] + (sorted[hi] - sorted[lo]) * (index - Double(lo))
            }
            func spread(_ low: Double, _ high: Double) -> Double {
                logSpace ? quantile(high) - quantile(low) : log2(quantile(high) / quantile(low))
            }
            // An edge under a second light can leave both quartiles unchanged.
            guard spread(0.25, 0.75) <= 0.25, spread(0.10, 0.90) <= 0.5 else { return nil }
            return quantile(0.5)
        }
        guard let luma = stableMedian(lumas, logSpace: false),
              let red = balance ? stableMedian(reds, logSpace: true) : 0,
              let blue = balance ? stableMedian(blues, logSpace: true) : 0 else { return nil }
        return Self(luminance: luma, redGreen: red, blueGreen: blue)
    }
}

struct LightingMeasurement: Sendable {
    enum Skip: String, Sendable {
        case mixed = "Weak, clipped or mixed light"
        case hidden = "Subject hidden or uncertain"
        case background = "Background mixed or obstructed"
        case animated = "Existing animation"
        case kept = "Keep lighting"
        case missing = "Needs a new anchor"
    }
    let index: Int
    let time: CMTime
    let duration: CMTime
    let meter: LightingMeter?
    var cut = false
    var skip: Skip?
    var backgroundMeter: LightingMeter?
}

struct LightingCorrection: Sendable {
    var changes = SIMD3<Double>.zero
    var skipped: LightingMeasurement.Skip?
    var limited = false
    var possibleFlicker = false
    var needsReview: Bool { skipped != nil || limited || possibleFlicker }

    private static func normalization(_ warmth: Double, _ tint: Double) -> Double {
        let red = exp2(0.25 * warmth - 0.125 * tint)
        let green = exp2(0.25 * tint)
        let blue = exp2(-0.25 * warmth - 0.125 * tint)
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// The two normalized diagonal gains compose exactly if their normalizers
    /// are accounted for in exposure. All later controls, LUT and pins stay fixed.
    func applying(to base: OpsV1) throws -> OpsV1 {
        guard changes != .zero else { return base }
        let normalization = Self.normalization
        var result = base
        result.exposureEV += changes.x
        result.warmth += changes.y
        result.tint += changes.z
        if changes.y != 0 || changes.z != 0 {
            result.exposureEV += log2(normalization(result.warmth, result.tint) /
                (normalization(base.warmth, base.tint) * normalization(changes.y, changes.z)))
        }
        try result.validated()
        return result
    }

    /// A full mask receives the product of the global and relative gains.
    /// Dividing the desired linear RGB gains avoids applying either meter twice.
    func relative(to background: Self) throws -> Self {
        if changes == background.changes { return Self() }
        let other = background.changes
        var delta = changes - other
        let normalization = Self.normalization
        delta.x += log2(normalization(other.y, other.z) * normalization(delta.y, delta.z)
                        / normalization(changes.y, changes.z))
        guard abs(delta.x) <= 4, abs(delta.y) <= 1, abs(delta.z) <= 1 else {
            throw ContractError.invalid("The two lights need opposite corrections beyond the available range. Reduce strength or adjust one region.")
        }
        return Self(changes: delta)
    }
}

enum AdaptiveLighting {
    static func solve(_ readings: [LightingMeasurement], settings: LightingSettings,
                      taperAtEnd: Bool = false) throws -> [LightingCorrection] {
        guard (0...1).contains(settings.strength), (0...4).contains(settings.maxEV),
              (0...1).contains(settings.steadiness),
              (0...0.25).contains(settings.subjectTolerance) else {
            throw ContractError.invalid("Lighting strength, steadiness, maximum correction or subject tolerance is out of range.")
        }
        var result = [LightingCorrection](repeating: LightingCorrection(), count: readings.count)
        var start: Int?
        var end: CMTime?
        var segments: [(range: Range<Int>, zero: CMTime?)] = []
        for (i, sample) in readings.enumerated() {
            try Task.checkCancellation()
            guard sample.time.isNumeric, sample.duration.isNumeric, sample.duration > .zero,
                  end.map({ $0 <= sample.time }) ?? true else {
                throw ContractError.invalid("The lighting samples overlap or have invalid timing.")
            }
            let boundary = sample.cut || end != sample.time
            let anchor = settings.anchors.contains(sample.index)
            var skip = sample.skip
            if sample.meter == nil, skip == nil { skip = .mixed }
            if settings.keep.contains(sample.index) { skip = .kept }
            if let first = start, boundary || skip != nil || anchor {
                segments.append((first..<i, boundary ? nil : sample.time))
                start = nil
            }
            if let skip { result[i].skipped = skip }
            else if anchor { start = i }
            else if start == nil { result[i].skipped = .missing }
            end = CMTimeAdd(sample.time, sample.duration)
        }
        if let start {
            segments.append((start..<readings.count, taperAtEnd ? end : nil))
        }
        // Warn on a fast reversal in the metered area. The creator decides if it
        // was intentional. Gaps, cuts and excluded frames cannot form a trio.
        for i in readings.indices.dropFirst().dropLast() {
            let a = readings[i - 1], b = readings[i], c = readings[i + 1]
            guard !b.cut, !c.cut, result[i - 1].skipped == nil, result[i].skipped == nil,
                  result[i + 1].skipped == nil, CMTimeAdd(a.time, a.duration) == b.time,
                  CMTimeAdd(b.time, b.duration) == c.time, CMTimeSubtract(c.time, a.time).seconds <= 0.125,
                  let x = a.meter, let y = b.meter, let z = c.meter else { continue }
            func pulse(_ before: Double, _ now: Double, _ after: Double) -> Bool {
                let rise = now - before, fall = now - after
                return rise * fall > 0 && min(abs(rise), abs(fall)) >= 0.10
            }
            let brightness = settings.exposure && pulse(log2(x.luminance), log2(y.luminance), log2(z.luminance))
            let cast = settings.balance && (pulse(x.redGreen, y.redGreen, z.redGreen)
                || pulse(x.blueGreen, y.blueGreen, z.blueGreen))
            result[i].possibleFlicker = brightness || cast
        }
        for segment in segments {
            try Task.checkCancellation()
            try steady(readings, segment.range, settings, zero: segment.zero, result: &result)
        }
        return result
    }

    /// One steady curve per control, from an anchor to the next anchor, cut, gap or skipped frame.
    private static func steady(_ frames: [LightingMeasurement], _ range: Range<Int>, _ settings: LightingSettings,
                               zero: CMTime?, result: inout [LightingCorrection]) throws {
        let first = frames[range.lowerBound]
        guard let target = first.meter else { return }
        let tolerance = settings.subjectOnly ? settings.subjectTolerance : 0
        func excess(_ delta: Double) -> Double {
            delta - min(tolerance, max(-tolerance, delta))
        }
        let times = frames[range].map { CMTimeSubtract($0.time, first.time).seconds }
        let desired = frames[range].map { sample -> SIMD3<Double> in
            guard let value = sample.meter else { return .zero }
            // Invert the two relative log-gain equations of tg-color-1.
            let red = excess(target.redGreen - value.redGreen), blue = excess(target.blueGreen - value.blueGreen)
            let ev = settings.exposure ? excess(log2(target.luminance / value.luminance)) : 0
            let warmth = settings.balance ? 2 * (red - blue) : 0
            let tint = settings.balance ? -(red + blue) / 0.75 : 0
            return SIMD3(ev, warmth, tint) * settings.strength
        }
        // A transient must not make the surrounding frames pump. An explicitly
        // chosen anchor still defines its own target, even if it was a flash.
        let seconds = range.map { i in
            i != range.lowerBound && result[i].possibleFlicker ? 0 : frames[i].duration.seconds
        }
        var weights = SteadyCurve.Weights()
        let scale = exp2(6 * (settings.steadiness - 0.5))
        weights.level *= scale
        weights.slope *= scale
        // A hundredth of a stop in each reading, about one step of 10-bit video, carried through the equations above.
        let floors = SIMD3(0.01, 0.02 * 2.squareRoot(), 0.01 * 2.squareRoot() / 0.75) * settings.strength
        for channel in 0..<3 {
            let limit = channel == 0 ? settings.maxEV : 1
            let readings = desired.map { $0[channel] }
            let curve = try SteadyCurve.solve(times: times, seconds: seconds, readings: readings, limit: limit,
                end: zero.map { CMTimeSubtract($0, first.time).seconds }, noiseFloor: floors[channel], weights: weights)
            for i in curve.indices.dropFirst() {
                let value = abs(curve[i]) < 1e-4 ? 0 : curve[i]
                result[range.lowerBound + i].changes[channel] = value
                let capped = abs(readings[i]) > limit && abs(curve[i]) > limit - 1e-4
                let rushed = abs(curve[i] - curve[i - 1]) > (times[i] - times[i - 1]) * SteadyCurve.speed * 0.999
                if capped || rushed { result[range.lowerBound + i].limited = true }
            }
        }
    }
}
