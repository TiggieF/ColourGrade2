import Foundation

public indirect enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let decoded = try? value.decode(Bool.self) { self = .bool(decoded) }
        else if let decoded = try? value.decode(Double.self), decoded.isFinite { self = .number(decoded) }
        else if let decoded = try? value.decode(String.self) { self = .string(decoded) }
        else if let decoded = try? value.decode([Self].self) { self = .array(decoded) }
        else { self = .object(try value.decode([String: Self].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    public subscript(key: String) -> Self? {
        guard case let .object(values) = self else { return nil }
        return values[key]
    }

    public var stringValue: String? {
        guard case let .string(value) = self else { return nil }
        return value
    }

    public var arrayValue: [Self]? {
        guard case let .array(value) = self else { return nil }
        return value
    }
}

public enum CanonicalJSON {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoded = try JSONEncoder().encode(value)
        return try canonicalize(encoded)
    }

    public static func canonicalize(_ data: Data) throws -> Data {
        let object = try decode(JSONValue.self, from: data)
        var output = ""
        try append(object, to: &output)
        return Data(output.utf8)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from bytes: Data) throws -> T {
        var scan = JSONFieldScan(bytes: Array(bytes))
        try scan.check()
        return try JSONDecoder().decode(type, from: bytes)
    }

    public static func value<T: Encodable>(_ value: T) throws -> JSONValue {
        try decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    private static func append(_ value: JSONValue, to output: inout String) throws {
        switch value {
        case .null: output += "null"
        case let .bool(flag): output += flag ? "true" : "false"
        case let .string(string): appendString(string, to: &output)
        case let .number(number): output += try numberString(number)
        case let .array(values):
            output += "["
            for (index, child) in values.enumerated() {
                if index > 0 { output += "," }
                try append(child, to: &output)
            }
            output += "]"
        case let .object(values):
            output += "{"
            let keys = values.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            for (index, key) in keys.enumerated() {
                if index > 0 { output += "," }
                appendString(key, to: &output)
                output += ":"
                try append(values[key]!, to: &output)
            }
            output += "}"
        }
    }

    private static func appendString(_ value: String, to output: inout String) {
        output += "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 8: output += "\\b"
            case 9: output += "\\t"
            case 10: output += "\\n"
            case 12: output += "\\f"
            case 13: output += "\\r"
            case 34: output += "\\\""
            case 92: output += "\\\\"
            case 0..<32: output += String(format: "\\u%04x", scalar.value)
            default: output.unicodeScalars.append(scalar)
            }
        }
        output += "\""
    }

    private static func numberString(_ value: Double) throws -> String {
        guard value.isFinite else { throw ContractError.invalid("Nonfinite JSON number.") }
        if value == 0 { return "0" }
        let sign = value < 0 ? "-" : ""
        let raw = String(abs(value)).lowercased().split(separator: "e")
        let parts = raw[0].split(separator: ".", omittingEmptySubsequences: false)
        let exponent = raw.count == 2 ? Int(raw[1])! : 0
        var digits = Array(parts.joined())
        var decimalAt = parts[0].count + exponent
        while digits.first == "0" {
            digits.removeFirst()
            decimalAt -= 1
        }
        while digits.last == "0" { digits.removeLast() }
        let scientific = decimalAt - 1
        if scientific < -6 || scientific >= 21 {
            let mantissa = digits.count == 1 ? String(digits[0]) : String(digits[0]) + "." + String(digits.dropFirst())
            return sign + mantissa + "e" + (scientific >= 0 ? "+" : "") + String(scientific)
        }
        if decimalAt <= 0 {
            return sign + "0." + String(repeating: "0", count: -decimalAt) + String(digits)
        }
        if decimalAt >= digits.count {
            return sign + String(digits) + String(repeating: "0", count: decimalAt - digits.count)
        }
        return sign + String(digits.prefix(decimalAt)) + "." + String(digits.dropFirst(decimalAt))
    }
}

private struct JSONFieldScan {
    let bytes: [UInt8]
    var offset = 0

    mutating func check() throws {
        guard String(bytes: bytes, encoding: .utf8) != nil else {
            throw ContractError.invalid("JSON must use UTF-8.")
        }
        try value(depth: 0)
        whitespace()
        guard offset == bytes.count else { throw malformed }
    }

    private var malformed: ContractError { .invalid("Malformed JSON document.") }
    private var byte: UInt8? { offset < bytes.count ? bytes[offset] : nil }

    private mutating func whitespace() {
        while let byte, [9, 10, 13, 32].contains(byte) { offset += 1 }
    }

    private mutating func consume(_ expected: UInt8) -> Bool {
        whitespace()
        guard byte == expected else { return false }
        offset += 1
        return true
    }

    private mutating func value(depth: Int) throws {
        guard depth <= 128 else { throw ContractError.invalid("JSON nesting exceeds the supported limit.") }
        whitespace()
        switch byte {
        case 123:
            offset += 1
            if consume(125) { return }
            var keys = Set<String>()
            repeat {
                whitespace()
                let key = try string()
                guard keys.insert(key).inserted else { throw ContractError.invalid("Duplicate JSON key.") }
                guard consume(58) else { throw malformed }
                try value(depth: depth + 1)
            } while consume(44)
            guard consume(125) else { throw malformed }
        case 91:
            offset += 1
            if consume(93) { return }
            repeat { try value(depth: depth + 1) } while consume(44)
            guard consume(93) else { throw malformed }
        case 34: _ = try string()
        default:
            let start = offset
            while let byte, ![9, 10, 13, 32, 44, 93, 125].contains(byte) { offset += 1 }
            guard offset > start else { throw malformed }
        }
    }

    private mutating func string() throws -> String {
        guard byte == 34 else { throw malformed }
        let start = offset
        offset += 1
        while let current = byte {
            offset += 1
            if current == 34 {
                return try JSONDecoder().decode(String.self, from: Data(bytes[start..<offset]))
            }
            if current == 92, byte != nil { offset += 1 }
        }
        throw malformed
    }
}
