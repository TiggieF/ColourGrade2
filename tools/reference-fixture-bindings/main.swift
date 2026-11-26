import CoreMedia
import CSQLite
import Foundation
import TGNativeCore
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

struct FixtureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Request: Decodable {
    let schema_version: String
    let operation: String
    let input: JSONValue
}

func field(_ input: JSONValue, _ key: String) throws -> JSONValue {
    guard let value = input[key] else { throw FixtureError("Missing fixture field: \(key)") }
    return value
}

func string(_ input: JSONValue, _ key: String) throws -> String {
    guard let value = try field(input, key).stringValue else { throw FixtureError("Expected string: \(key)") }
    return value
}

func decode<T: Decodable>(_ type: T.Type, _ input: JSONValue) throws -> T {
    try CanonicalJSON.decode(type, from: CanonicalJSON.encode(input))
}

func schemaOutcome(_ check: () throws -> Void) throws -> [String: Any] {
    do {
        try check()
        return ["status": "ok"]
    } catch ContractError.invalid {
        // ContractError.invalid is the typed schema rejection at this pre-dispatch seam.
        return ["status": "E_SCHEMA"]
    }
}

func bind(_ request: Request) throws -> [String: Any] {
    guard request.schema_version == "1.0.0" else { throw FixtureError("Unsupported fixture request") }
    let input = request.input
    switch request.operation {
    case "versions":
        return ["engine_abi": tg_abi_version(), "sqlite_version": ProjectCoordinator.sqliteVersion]
    case "validate_uuid":
        let value = try string(input, "value")
        return try schemaOutcome { _ = try UUIDv7.parse(value) }
    case "validate_digest":
        let value = try field(input, "value")
        let lut: JSONValue = .object(["sha256": value, "size": .number(17), "strength": .number(1),
                                      "input_domain": .string("srgb_encoded_v1")])
        return try schemaOutcome { _ = try decode(LUTReference.self, lut) }
    case "parse_time":
        return try schemaOutcome { _ = try decode(RationalTime.self, input) }
    case "select_sample":
        return try selectSample(input)
    case "render":
        return try render(input)
    case "immutability":
        return try immutability(input)
    default:
        throw FixtureError("Unbound fixture operation: \(request.operation)")
    }
}

func selectSample(_ input: JSONValue) throws -> [String: Any] {
    let half = try decode(RationalTime.self, field(input, "half"))
    let equivalent = try decode(RationalTime.self, field(input, "equivalent"))
    let end = try decode(RationalTime.self, field(input, "end"))
    let frameIndex = try decode(VideoFrameIndex.self, field(input, "index"))
    let normalized = try JSONSerialization.jsonObject(with: CanonicalJSON.encode(equivalent))
    return ["equal": half == equivalent,
            "normalized": normalized,
            "sample_index": frameIndex.containing(CMTime(value: half.ticks, timescale: half.timescale))?.sampleIndex as Any? ?? NSNull(),
            "end_sample_index": frameIndex.containing(CMTime(value: end.ticks, timescale: end.timescale))?.sampleIndex as Any? ?? NSNull()]
}

do {
    let request = try CanonicalJSON.decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let response = try JSONSerialization.data(withJSONObject: bind(request), options: [.sortedKeys])
    FileHandle.standardOutput.write(response)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
