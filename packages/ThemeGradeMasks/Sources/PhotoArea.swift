import Foundation

/// One part of a photo that has its own adjustments: something the app found, a fading line or an oval (N18).
/// The description is saved beside the mask it made, so the area can be moved or changed later.
public struct PhotoArea: Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case sky, subject, person, background, line, oval }
    /// Keeps a drawn shape on the sky or off the subject.
    public enum Limit: String, Codable, CaseIterable, Sendable { case everywhere, sky, subjectExcluded = "not_subject" }

    public var kind: Kind
    /// Line: where the effect is full. Oval: the centre. Fractions of the photo from its top left.
    public var start: MaskPoint
    /// Line: where the effect ends. Oval: the corner of the box around it.
    public var end: MaskPoint
    /// Oval only: the share of the radius over which the edge fades.
    public var softness: Double
    public var inverted: Bool
    public var limit: Limit
    /// Person only: which one, counted from the left. 0 is everyone.
    public var person: Int

    public init(kind: Kind, start: MaskPoint = MaskPoint(x: 0.5, y: 0), end: MaskPoint = MaskPoint(x: 0.5, y: 0.5),
                softness: Double = 0.5, inverted: Bool = false, limit: Limit = .everywhere, person: Int = 0) {
        self.kind = kind
        self.start = start
        self.end = end
        self.softness = softness
        self.inverted = inverted
        self.limit = limit
        self.person = person
    }

    public var isDrawn: Bool { kind == .line || kind == .oval }

    /// What the app must find in the photo before this area can be drawn.
    public var needs: Set<Kind> {
        switch kind {
        case .sky, .subject, .person: [kind]
        case .background: [.subject]
        case .line, .oval: limit == .sky ? [.sky] : limit == .subjectExcluded ? [.subject] : []
        }
    }

    public var isValid: Bool {
        let values = [start.x, start.y, end.x, end.y]
        guard values.allSatisfy({ $0.isFinite && (-1...2).contains($0) }), (0...1).contains(softness),
              (0...15).contains(person) else { return false }
        return !isDrawn || hypot(end.x - start.x, end.y - start.y) >= 0.002 &&
            (kind == .line || end.x != start.x && end.y != start.y)
    }

    /// A line as its middle, how long the fade is and which way it runs. Lengths are shares of the photo's height, and
    /// 0° runs straight down, so the same numbers look the same on a wide and a tall photo.
    public func line(aspect: Double) -> (middle: MaskPoint, length: Double, degrees: Double) {
        let dx = (end.x - start.x) * aspect, dy = end.y - start.y
        return (MaskPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2), hypot(dx, dy), atan2(dx, dy) * 180 / .pi)
    }

    public mutating func setLine(middle: MaskPoint, length: Double, degrees: Double, aspect: Double) {
        let reach = max(0.01, length) / 2, angle = degrees * .pi / 180
        let dx = sin(angle) * reach / aspect, dy = cos(angle) * reach
        start = MaskPoint(x: middle.x - dx, y: middle.y - dy)
        end = MaskPoint(x: middle.x + dx, y: middle.y + dy)
    }

    /// Draws the area at mask size. `found` supplies the coverage of each kind in `needs`, at the same size.
    public func plane(size: MaskRasterSize, found: [Kind: MaskPlane] = [:]) throws -> MaskPlane {
        guard isValid else { throw MaskRasterError.invalidShape }
        func coverage(_ kind: Kind) throws -> [UInt16] {
            guard let plane = found[kind], plane.size == size else { throw MaskRasterError.invalidPlaneLength }
            return plane.samples
        }
        var samples: [UInt16]
        switch kind {
        case .sky, .subject, .person: samples = try coverage(kind)
        case .background: samples = try coverage(.subject).map { .max - $0 }
        case .line, .oval: samples = drawn(size)
        }
        if inverted { samples = samples.map { .max - $0 } }
        guard isDrawn, limit != .everywhere else { return try MaskPlane(size: size, samples: samples) }
        let keeps = try coverage(limit == .sky ? .sky : .subject), flips = limit == .subjectExcluded
        for i in samples.indices {
            let keep = UInt32(flips ? .max - keeps[i] : keeps[i])
            samples[i] = UInt16((UInt32(samples[i]) * keep + 32767) / 65535)
        }
        return try MaskPlane(size: size, samples: samples)
    }

    /// Distances are measured in mask pixels, so a line fades at right angles to the way it was drawn
    /// whatever the photo's shape.
    private func drawn(_ size: MaskRasterSize) -> [UInt16] {
        let w = Double(size.width), h = Double(size.height)
        let dx = (end.x - start.x) * w, dy = (end.y - start.y) * h
        var samples = [UInt16](repeating: 0, count: size.width * size.height)
        let length = dx * dx + dy * dy, fade = max(softness, 0.02)
        for row in 0..<size.height {
            let y = Double(row) + 0.5 - start.y * h
            for column in 0..<size.width {
                let x = Double(column) + 0.5 - start.x * w
                // 0 where the effect is full and 1 where it has ended.
                let t = kind == .line ? (x * dx + y * dy) / length
                    : (((x / dx) * (x / dx) + (y / dy) * (y / dy)).squareRoot() - (1 - fade)) / fade
                let eased = Self.eased(t)
                samples[row * size.width + column] = UInt16(((1 - eased) * 65535).rounded())
            }
        }
        return samples
    }

    /// Eases in and out, so neither end of the fade shows as a band. Half way stays half.
    static func eased(_ t: Double) -> Double {
        let held = min(1, max(0, t))
        return held * held * (3 - 2 * held)
    }
}

extension PhotoArea: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable { case kind, start, end, softness, inverted, limit, person }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        func point(_ key: CodingKeys) throws -> MaskPoint {
            let values = try fields.decode([Double].self, forKey: key)
            guard values.count == 2 else { throw MaskRasterError.invalidShape }
            return MaskPoint(x: values[0], y: values[1])
        }
        try self.init(kind: fields.decode(Kind.self, forKey: .kind), start: point(.start), end: point(.end),
                      softness: fields.decode(Double.self, forKey: .softness), inverted: fields.decode(Bool.self, forKey: .inverted),
                      limit: fields.decode(Limit.self, forKey: .limit), person: fields.decode(Int.self, forKey: .person))
        guard isValid else { throw MaskRasterError.invalidShape }
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(kind, forKey: .kind)
        try fields.encode([start.x, start.y], forKey: .start)
        try fields.encode([end.x, end.y], forKey: .end)
        try fields.encode(softness, forKey: .softness)
        try fields.encode(inverted, forKey: .inverted)
        try fields.encode(limit, forKey: .limit)
        try fields.encode(person, forKey: .person)
    }
}
