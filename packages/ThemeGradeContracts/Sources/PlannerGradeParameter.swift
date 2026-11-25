public enum PlannerGradeParameter: String, Sendable, CaseIterable {
    case exposure = "/global_ops/0/params/ev"
    case warmth = "/global_ops/1/params/warmth"
    case tint = "/global_ops/1/params/tint"
    case contrast = "/global_ops/2/params/amount"
    case curve = "/global_ops/3/params/y"
    case shadowRGB = "/global_ops/4/params/shadow_rgb"
    case highlightRGB = "/global_ops/4/params/highlight_rgb"
    case saturation = "/global_ops/5/params/amount"

    private var bounds: ClosedRange<Double> {
        switch self {
        case .exposure: -4...4
        case .warmth, .tint: -1...1
        case .contrast: 0.5...1.5
        case .curve: 0...1
        case .shadowRGB, .highlightRGB: -0.1...0.1
        case .saturation: 0...2
        }
    }

    private var count: Int? {
        switch self {
        case .curve: 5
        case .shadowRGB, .highlightRGB: 3
        default: nil
        }
    }

    public var schema: JSONValue {
        let number: JSONValue = .object([
            "type": .string("number"), "minimum": .number(bounds.lowerBound), "maximum": .number(bounds.upperBound)
        ])
        return count.map { .object([
            "type": .string("array"), "items": number, "minItems": .number(Double($0)), "maxItems": .number(Double($0))
        ]) } ?? number
    }

    public func permits(_ value: JSONValue?) -> Bool {
        func permitsNumber(_ value: JSONValue) -> Bool {
            guard case let .number(number) = value else { return false }
            return bounds.contains(number) && (number != 0 || number.sign == .plus)
        }
        if let count {
            guard let numbers = value?.arrayValue, numbers.count == count, numbers.allSatisfy(permitsNumber) else {
                return false
            }
            if self == .curve {
                let values = numbers.compactMap { value -> Double? in
                    if case let .number(number) = value { return number }
                    return nil
                }
                return zip(values, values.dropFirst()).allSatisfy { $0.0 <= $0.1 }
            }
            return true
        }
        return value.map(permitsNumber) ?? false
    }
    public var localPath: String { "/ops" + rawValue.dropFirst("/global_ops".count) }

    public func set(_ value: JSONValue, on operations: inout OpsV1) throws {
        guard permits(value) else { throw ContractError.invalid("Invalid proposed colour parameter.") }
        if case let .number(number) = value {
            switch self {
            case .exposure: operations.exposureEV = number
            case .warmth: operations.warmth = number
            case .tint: operations.tint = number
            case .contrast: operations.contrast = number
            case .saturation: operations.saturation = number
            default: throw ContractError.invalid("This colour parameter requires an array.")
            }
            return
        }
        let numbers = value.arrayValue?.compactMap { item -> Double? in
            if case let .number(number) = item { return number }
            return nil
        } ?? []
        switch self {
        case .curve: operations.curve = numbers
        case .shadowRGB: operations.shadowRGB = numbers
        case .highlightRGB: operations.highlightRGB = numbers
        default: throw ContractError.invalid("This colour parameter requires a number.")
        }
    }
}
