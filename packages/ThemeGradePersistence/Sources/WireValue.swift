import Foundation
import ThemeGradeContracts

enum WireValue: Sendable, Codable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral {
    case string(String)
    case int(Int64)
    case number(Double)
    case bool(Bool)
    case object([String: WireValue])
    case array([WireValue])
    case null

    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int64) { self = .int(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }

    static func uuid(_ id: UUID?) -> WireValue {
        id.map { .string($0.uuidString.lowercased()) } ?? .null
    }

    static func text(_ value: String?) -> WireValue {
        value.map(WireValue.string) ?? .null
    }

    static func encode<T: Encodable>(_ object: T) throws -> WireValue {
        try JSONDecoder().decode(WireValue.self, from: CanonicalJSON.encode(object))
    }

    var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    var uuidValue: UUID? { stringValue.flatMap(UUID.init(uuidString:)) }

    var intValue: Int64? {
        if case let .int(value) = self { return value }
        return nil
    }

    var doubleValue: Double? {
        switch self {
        case let .number(value): value
        case let .int(value): Double(value)
        default: nil
        }
    }

    var objectValue: [String: WireValue]? {
        if case let .object(value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    var arrayValue: [WireValue]? {
        if case let .array(value) = self { return value }
        return nil
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int64.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: WireValue].self) { self = .object(value) }
        else { self = .array(try container.decode([WireValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}
