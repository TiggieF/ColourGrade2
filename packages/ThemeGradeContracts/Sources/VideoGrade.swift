import Foundation

public struct GradeKeyframe: Codable, Equatable, Sendable {
    public enum Interpolation: String, Codable, Sendable { case hold, linear }
    public let sourceTime: RationalTime
    public let ops: OpsV1
    public let interpolation: Interpolation

    public init(sourceTime: RationalTime, ops: OpsV1, interpolation: Interpolation) {
        self.sourceTime = sourceTime
        self.ops = ops
        self.interpolation = interpolation
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.strictContainer(["source_time", "ops", "interpolation"])
        self.init(sourceTime: try fields.decode(RationalTime.self, forKey: Field("source_time")),
                  ops: try fields.decode(OpsV1.self, forKey: Field("ops")),
                  interpolation: try fields.decode(Interpolation.self, forKey: Field("interpolation")))
    }

    private enum CodingKeys: String, CodingKey { case sourceTime = "source_time"; case ops, interpolation }
}

public extension RecipeV1 {
    func resolved(at time: RationalTime) -> RecipeV1 {
        var resolved = self
        resolved.globalKeyframes = []
        var lo = 0
        var hi = globalKeyframes.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if globalKeyframes[mid].sourceTime <= time { lo = mid + 1 }
            else { hi = mid }
        }
        guard lo != 0 else { return resolved }
        let before = globalKeyframes[lo - 1]
        resolved.globalOps = before.ops
        guard before.interpolation == .linear, before.sourceTime != time, lo < globalKeyframes.count else { return resolved }
        let after = globalKeyframes[lo]

        func exactDifference(_ left: RationalTime, _ right: RationalTime) -> Double {
            let a = left.ticks.multipliedFullWidth(by: Int64(right.timescale))
            let b = right.ticks.multipliedFullWidth(by: Int64(left.timescale))
            let (low, borrow) = a.low.subtractingReportingOverflow(b.low)
            let high = a.high - b.high - (borrow ? 1 : 0)
            let numerator = Double(high) * 18_446_744_073_709_551_616 + Double(low)
            return numerator / Double(Int64(left.timescale) * Int64(right.timescale))
        }
        let weight = exactDifference(time, before.sourceTime) / exactDifference(after.sourceTime, before.sourceTime)
        resolved.globalOps = before.ops.interpolating(to: after.ops, weight: weight)
        return resolved
    }

    /// Replace one half-open interval on the source sample grid, preserving every unaffected sample.
    func replacing(_ range: RationalRange, with operations: OpsV1, sampleTimes: [RationalTime]) throws -> RecipeV1 {
        guard !sampleTimes.isEmpty, zip(sampleTimes, sampleTimes.dropFirst()).allSatisfy({ $0 < $1 }),
              let first = sampleTimes.firstIndex(where: { $0 >= range.start }), sampleTimes[first] < range.end else {
            throw ContractError.invalid("The selected interval contains no presentation samples.")
        }
        let end = sampleTimes[first...].firstIndex(where: { $0 >= range.end })
        let startTime = sampleTimes[first]
        let endTime = end.map { sampleTimes[$0] }
        var next = self
        var kept = globalKeyframes.filter { candidate in
            candidate.sourceTime < startTime || (endTime.map { candidate.sourceTime >= $0 } ?? false)
        }
        if first > 0 {
            let previous = sampleTimes[first - 1]
            let old = resolved(at: previous).globalOps
            kept.removeAll { $0.sourceTime == previous }
            kept.append(GradeKeyframe(sourceTime: previous, ops: old, interpolation: .hold))
        }
        kept.append(GradeKeyframe(sourceTime: startTime, ops: operations, interpolation: .hold))
        if let endTime, !kept.contains(where: { $0.sourceTime == endTime }) {
            let interpolation = globalKeyframes.last(where: { $0.sourceTime < endTime })?.interpolation ?? .hold
            kept.append(GradeKeyframe(sourceTime: endTime, ops: resolved(at: endTime).globalOps,
                                     interpolation: interpolation))
        }
        next.globalKeyframes = kept.sorted { $0.sourceTime < $1.sourceTime }
        try next.validated()
        // If re-anchoring a linear segment changes floating-point evaluation, the edit cannot
        // silently move an unaffected sample. Use exact held values at the affected outer samples.
        let unaffected = sampleTimes.filter { time in time < startTime || (endTime.map { time >= $0 } ?? false) }
        let changed = unaffected.filter { resolved(at: $0).globalOps != next.resolved(at: $0).globalOps }
        if !changed.isEmpty {
            var known = Dictionary(uniqueKeysWithValues: next.globalKeyframes.map { ($0.sourceTime, $0) })
            for time in unaffected {
                known[time] = GradeKeyframe(sourceTime: time, ops: resolved(at: time).globalOps, interpolation: .hold)
            }
            next.globalKeyframes = known.values.sorted { $0.sourceTime < $1.sourceTime }
            try next.validated()
        }
        return next
    }
}


private extension OpsV1 {
    func interpolating(to later: OpsV1, weight: Double) -> OpsV1 {
        func blend(_ a: Double, _ b: Double) -> Double { a * (1 - weight) + b * weight }
        return OpsV1(exposureEV: blend(exposureEV, later.exposureEV), warmth: blend(warmth, later.warmth),
                     tint: blend(tint, later.tint), contrast: blend(contrast, later.contrast),
                     curve: zip(curve, later.curve).map(blend), shadowRGB: zip(shadowRGB, later.shadowRGB).map(blend),
                     highlightRGB: zip(highlightRGB, later.highlightRGB).map(blend),
                     saturation: blend(saturation, later.saturation))
    }
}
