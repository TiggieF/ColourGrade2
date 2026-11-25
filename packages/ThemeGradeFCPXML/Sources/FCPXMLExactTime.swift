import ThemeGradeContracts

struct FCPXMLTimeOverflow: Error {}

extension RationalTime {
    func adding(_ other: Self) throws -> Self { try combining(other, sign: 1) }
    func subtracting(_ other: Self) throws -> Self { try combining(other, sign: -1) }

    func scaled(by factor: Int64) throws -> Self {
        try Self.reduced(ticks.multipliedFullWidth(by: factor), denominator: UInt64(timescale))
    }

    func isAligned(to step: Self) -> Bool {
        // Reduced n/d is an integer multiple of reduced p/q iff d divides q and p divides n.
        step.timescale.isMultiple(of: timescale) && ticks.isMultiple(of: step.ticks)
    }

    private func combining(_ other: Self, sign: Int64) throws -> Self {
        let left = ticks.multipliedFullWidth(by: Int64(other.timescale))
        let right = other.ticks.multipliedFullWidth(by: sign * Int64(timescale))
        let (low, carry) = left.low.addingReportingOverflow(right.low)
        // A sum of two 64-bit × 32-bit products always fits the signed 128-bit pair.
        let high = left.high + right.high + (carry ? 1 : 0)
        return try Self.reduced((high, low), denominator: UInt64(timescale) * UInt64(other.timescale))
    }

    private static func reduced(_ numerator: (high: Int64, low: UInt64), denominator: UInt64) throws -> Self {
        let negative = numerator.high < 0
        let low = negative ? (~numerator.low &+ 1) : numerator.low
        let high = negative ? UInt64(bitPattern: ~numerator.high) + (low == 0 ? 1 : 0) : UInt64(numerator.high)
        var divisor = denominator
        var remainder = denominator.dividingFullWidth((high % denominator, low)).remainder
        while remainder != 0 { (divisor, remainder) = (remainder, divisor % remainder) }
        guard high < divisor, let scale = Int32(exactly: denominator / divisor) else { throw FCPXMLTimeOverflow() }
        let magnitude = divisor.dividingFullWidth((high, low)).quotient
        let signed = negative ? (~magnitude &+ 1) : magnitude
        let ticks = Int64(bitPattern: signed)
        guard negative ? ticks < 0 : ticks >= 0 else { throw FCPXMLTimeOverflow() }
        return try Self(ticks: ticks, timescale: scale)
    }
}
