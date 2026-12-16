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

public struct LocalLayerV1: Codable, Equatable, Identifiable, Sendable {
    public enum Placement: String, Codable, Sendable {
        case beforeGrade = "before_grade"
        case afterGrade = "after_grade"

        public func validate(_ operations: OpsV1) throws {
            guard self == .beforeGrade else { return }
            var remaining = operations
            remaining.exposureEV = 0
            remaining.warmth = 0
            remaining.tint = 0
            guard remaining == .identity else {
                throw ContractError.invalid("Only exposure and white balance can be applied before the creative grade.")
            }
        }
    }

    public let placement: Placement
    public let id: UUID
    public var maskTrackID: UUID
    public var maskRevisionDigest: String
    public var sourceRange: RationalRange
    public var opacity: Double
    public var ops: OpsV1
    public var keyframes: [GradeKeyframe]

    public init(id: UUID, maskTrackID: UUID, maskRevisionDigest: String, sourceRange: RationalRange,
                opacity: Double, ops: OpsV1, keyframes: [GradeKeyframe] = [], placement: Placement = .afterGrade) {
        self.placement = placement
        self.id = id
        self.maskTrackID = maskTrackID
        self.maskRevisionDigest = maskRevisionDigest
        self.sourceRange = sourceRange
        self.opacity = opacity
        self.ops = ops
        self.keyframes = keyframes
    }

    public func operations(at time: RationalTime) -> OpsV1? {
        guard sourceRange.start <= time, time < sourceRange.end else { return nil }
        return GradeKeyframe.operations(at: time, baseline: ops, anchors: keyframes)
    }

    func validated() throws {
        guard UUIDv7.isValid(id), UUIDv7.isValid(maskTrackID), ContentDigest.isValid(maskRevisionDigest),
              opacity.isFinite, (0...1).contains(opacity) else {
            throw ContractError.invalid("Invalid local colour layer identity, mask digest or opacity.")
        }
        try ops.validated()
        try GradeKeyframe.validate(keyframes)
        try placement.validate(ops)
        if placement == .beforeGrade {
            for key in keyframes { try placement.validate(key.ops) }
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id = "layer_id", track = "mask_track_id", revision = "mask_revision_digest"
        case range = "source_range", opacity, ops, keyframes, placement
    }

    public init(from decoder: Decoder) throws {
        // Preserve the exact canonical encoding of every legacy layer.
        let container = try decoder.container(keyedBy: Field.self)
        let hasPlacement = container.contains(Field("placement"))
        var names = Set(CodingKeys.allCases.map(\.rawValue))
        if !hasPlacement { names.remove("placement") }
        let fields = try decoder.strictContainer(names)
        func decode<T: Decodable>(_ type: T.Type, _ key: CodingKeys) throws -> T {
            try fields.decode(type, forKey: Field(key.rawValue))
        }
        let placement = try hasPlacement ? decode(Placement.self, .placement) : .afterGrade
        guard !hasPlacement || placement == .beforeGrade else {
            throw ContractError.invalid("A standard layer must omit placement.")
        }
        try self.init(id: UUIDv7.parse(decode(String.self, .id)),
                      maskTrackID: UUIDv7.parse(decode(String.self, .track)),
                      maskRevisionDigest: decode(String.self, .revision),
                      sourceRange: decode(RationalRange.self, .range),
                      opacity: decode(Double.self, .opacity), ops: decode(OpsV1.self, .ops),
                      keyframes: decode([GradeKeyframe].self, .keyframes), placement: placement)
        try validated()
    }

    public func encode(to encoder: Encoder) throws {
        try validated()
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id.uuidString.lowercased(), forKey: .id)
        try fields.encode(maskTrackID.uuidString.lowercased(), forKey: .track)
        try fields.encode(maskRevisionDigest, forKey: .revision)
        try fields.encode(sourceRange, forKey: .range)
        try fields.encode(opacity, forKey: .opacity)
        try fields.encode(ops, forKey: .ops)
        try fields.encode(keyframes, forKey: .keyframes)
        if placement == .beforeGrade { try fields.encode(placement, forKey: .placement) }
    }
}

extension GradeKeyframe {
    static func validate(_ anchors: [Self]) throws {
        guard anchors.count <= 10_000 else {
            throw ContractError.invalid("E_RESOURCE_LIMIT: A recipe allows up to 10,000 control keyframes.")
        }
        guard zip(anchors, anchors.dropFirst()).allSatisfy({ $0.sourceTime < $1.sourceTime }) else {
            throw ContractError.invalid("Keyframes must be unique and ordered.")
        }
        for anchor in anchors { try anchor.ops.validated() }
    }

    static func operations(at time: RationalTime, baseline: OpsV1, anchors: [Self]) -> OpsV1 {
        var lo = 0
        var hi = anchors.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if anchors[mid].sourceTime <= time { lo = mid + 1 }
            else { hi = mid }
        }
        guard lo != 0 else { return baseline }
        let before = anchors[lo - 1]
        guard before.interpolation == .linear, before.sourceTime != time, lo < anchors.count else { return before.ops }
        let after = anchors[lo]

        func exactDifference(_ left: RationalTime, _ right: RationalTime) -> Double {
            let a = left.ticks.multipliedFullWidth(by: Int64(right.timescale))
            let b = right.ticks.multipliedFullWidth(by: Int64(left.timescale))
            let (low, borrow) = a.low.subtractingReportingOverflow(b.low)
            let high = a.high - b.high - (borrow ? 1 : 0)
            let numerator = Double(high) * 18_446_744_073_709_551_616 + Double(low)
            return numerator / Double(Int64(left.timescale) * Int64(right.timescale))
        }
        let weight = exactDifference(time, before.sourceTime) / exactDifference(after.sourceTime, before.sourceTime)
        return before.ops.interpolating(to: after.ops, weight: weight)
    }
}

public extension RecipeV1 {
    func resolved(at time: RationalTime) -> RecipeV1 {
        var resolved = self
        resolved.globalKeyframes = []
        resolved.globalOps = GradeKeyframe.operations(at: time, baseline: globalOps, anchors: globalKeyframes)
        return resolved
    }

    func activeLocalLayers(at time: RationalTime) -> [LocalLayerV1] {
        localLayers.filter { $0.sourceRange.start <= time && time < $0.sourceRange.end }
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
        // Equal values stay equal to the last digit. A light layer ramps with every other control exactly neutral.
        func blend(_ a: Double, _ b: Double) -> Double { a == b ? a : a * (1 - weight) + b * weight }
        return OpsV1(exposureEV: blend(exposureEV, later.exposureEV), warmth: blend(warmth, later.warmth),
                     tint: blend(tint, later.tint), contrast: blend(contrast, later.contrast),
                     curve: zip(curve, later.curve).map(blend), shadowRGB: zip(shadowRGB, later.shadowRGB).map(blend),
                     highlightRGB: zip(highlightRGB, later.highlightRGB).map(blend),
                     saturation: blend(saturation, later.saturation))
    }
}
