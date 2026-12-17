import CryptoKit
import Foundation

public enum ContractError: Error, LocalizedError, Equatable {
    case invalid(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case let .invalid(message), let .unsupported(message): message
        }
    }
}

public enum ColorProfile: String, Codable, CaseIterable, Sendable {
    case sRGB = "srgb_display_v1"
    case rec709 = "rec709_bt1886_zero_black_v1"
}

public enum ContentDigest {
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func isValid(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

public enum UUIDv7 {
    public static func make() -> UUID {
        var bytes = UUID().uuid
        let millis = UInt64(Date().timeIntervalSince1970 * 1000)
        bytes.0 = UInt8(truncatingIfNeeded: millis >> 40)
        bytes.1 = UInt8(truncatingIfNeeded: millis >> 32)
        bytes.2 = UInt8(truncatingIfNeeded: millis >> 24)
        bytes.3 = UInt8(truncatingIfNeeded: millis >> 16)
        bytes.4 = UInt8(truncatingIfNeeded: millis >> 8)
        bytes.5 = UInt8(truncatingIfNeeded: millis)
        bytes.6 = (bytes.6 & 0x0f) | 0x70
        bytes.8 = (bytes.8 & 0x3f) | 0x80
        return UUID(uuid: bytes)
    }

    public static func isValid(_ id: UUID) -> Bool {
        id.uuid.6 & 0xf0 == 0x70 && id.uuid.8 & 0xc0 == 0x80
    }

    public static func parse(_ text: String) throws -> UUID {
        guard let value = UUID(uuidString: text), isValid(value),
              text == value.uuidString.lowercased() else {
            throw ContractError.invalid("Expected a lowercase UUIDv7.")
        }
        return value
    }
}

public struct RationalTime: Codable, Hashable, Sendable, Comparable {
    public let ticks: Int64
    public let timescale: Int32

    public init(ticks: Int64, timescale: Int32) throws {
        guard timescale > 0 else { throw ContractError.invalid("Time scale must be positive.") }
        let divisor = Self.gcd(ticks.magnitude, UInt64(timescale))
        self.ticks = ticks / Int64(divisor)
        self.timescale = timescale / Int32(divisor)
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.strictContainer(["ticks", "timescale"])
        let text = try fields.decode(String.self, forKey: Field("ticks"))
        guard let ticks = Int64(text), String(ticks) == text else {
            throw ContractError.invalid("Invalid signed 64-bit time.")
        }
        try self.init(ticks: ticks, timescale: fields.decode(Int32.self, forKey: Field("timescale")))
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(String(ticks), forKey: Field("ticks"))
        try fields.encode(timescale, forKey: Field("timescale"))
    }

    public static func < (left: Self, right: Self) -> Bool {
        let a = left.ticks.multipliedFullWidth(by: Int64(right.timescale))
        let b = right.ticks.multipliedFullWidth(by: Int64(left.timescale))
        if a.high != b.high { return a.high < b.high }
        return a.low < b.low
    }

    private static func gcd(_ a: UInt64, _ b: UInt64) -> UInt64 {
        var left = a
        var right = b
        while right != 0 { (left, right) = (right, left % right) }
        return left
    }
}

public struct RationalRange: Codable, Equatable, Sendable {
    public let start: RationalTime
    public let end: RationalTime

    public init(start: RationalTime, end: RationalTime) throws {
        guard start < end else { throw ContractError.invalid("Time range must be nonempty.") }
        self.start = start
        self.end = end
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.strictContainer(["start", "end"])
        try self.init(
            start: fields.decode(RationalTime.self, forKey: Field("start")),
            end: fields.decode(RationalTime.self, forKey: Field("end"))
        )
    }
}

public struct LUTReference: Codable, Equatable, Sendable {
    public let sha256: String
    public let size: Int
    public var strength: Double
    public let inputDomain: String

    public init(sha256: String, size: Int, strength: Double, inputDomain: String = "srgb_encoded_v1") {
        self.sha256 = sha256
        self.size = size
        self.strength = strength
        self.inputDomain = inputDomain
    }

    public func validated() throws {
        guard ContentDigest.isValid(sha256), [17, 33, 65].contains(size),
              (0...1).contains(strength), inputDomain == "srgb_encoded_v1" else {
            throw ContractError.invalid("Invalid 3D LUT reference.")
        }
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.strictContainer(["sha256", "size", "strength", "input_domain"])
        self.init(
            sha256: try fields.decode(String.self, forKey: Field("sha256")),
            size: try fields.decode(Int.self, forKey: Field("size")),
            strength: try fields.decode(Double.self, forKey: Field("strength")),
            inputDomain: try fields.decode(String.self, forKey: Field("input_domain"))
        )
        try validated()
    }

    enum CodingKeys: String, CodingKey {
        case sha256, size, strength
        case inputDomain = "input_domain"
    }
}

public struct OpsV1: Codable, Equatable, Sendable {
    public var exposureEV: Double
    public var warmth: Double
    public var tint: Double
    public var contrast: Double
    public var curve: [Double]
    public var shadowRGB: [Double]
    public var highlightRGB: [Double]
    public var saturation: Double

    public static let identity = OpsV1()

    public init(
        exposureEV: Double = 0, warmth: Double = 0, tint: Double = 0,
        contrast: Double = 1, curve: [Double] = [0, 0.25, 0.5, 0.75, 1],
        shadowRGB: [Double] = [0, 0, 0], highlightRGB: [Double] = [0, 0, 0],
        saturation: Double = 1
    ) {
        self.exposureEV = exposureEV
        self.warmth = warmth
        self.tint = tint
        self.contrast = contrast
        self.curve = curve
        self.shadowRGB = shadowRGB
        self.highlightRGB = highlightRGB
        self.saturation = saturation
    }

    public func validated() throws {
        guard (-4...4).contains(exposureEV), (-1...1).contains(warmth), (-1...1).contains(tint),
              (0.5...1.5).contains(contrast), (0...2).contains(saturation),
              curve.count == 5, curve.allSatisfy({ (0...1).contains($0) }),
              zip(curve, curve.dropFirst()).allSatisfy({ $0 <= $1 }),
              shadowRGB.count == 3, highlightRGB.count == 3,
              (shadowRGB + highlightRGB).allSatisfy({ (-0.1...0.1).contains($0) }) else {
            throw ContractError.invalid("Grading controls are outside the range supported by tg-color-1.")
        }
    }

    public init(from decoder: Decoder) throws {
        let operations = try [Operation].init(from: decoder)
        guard operations.map(\.id) == Self.operationIDs else {
            throw ContractError.invalid("A recipe requires six ordered grading operations.")
        }
        func param(_ i: Int, _ key: String) throws -> Double {
            guard case let .number(value) = operations[i].params[key] else {
                throw ContractError.invalid("Missing numeric grading parameter \(key).")
            }
            return value
        }
        func array(_ i: Int, _ key: String) throws -> [Double] {
            guard case let .array(values) = operations[i].params[key] else {
                throw ContractError.invalid("Missing grading array \(key).")
            }
            return try values.map { item in
                guard case let .number(value) = item else {
                    throw ContractError.invalid("Grading arrays require numbers.")
                }
                return value
            }
        }
        let fields: [Set<String>] = [
            ["ev"], ["warmth", "tint"], ["amount"], ["y"], ["shadow_rgb", "highlight_rgb"], ["amount"]
        ]
        guard zip(operations, fields).allSatisfy({ Set($0.params.keys) == $1 }) else {
            throw ContractError.invalid("Unexpected grading parameter.")
        }
        try self.init(
            exposureEV: param(0, "ev"), warmth: param(1, "warmth"), tint: param(1, "tint"),
            contrast: param(2, "amount"), curve: array(3, "y"),
            shadowRGB: array(4, "shadow_rgb"), highlightRGB: array(4, "highlight_rgb"),
            saturation: param(5, "amount")
        )
        try validated()
    }

    public func encode(to encoder: Encoder) throws {
        try validated()
        let values: [[String: JSONValue]] = [
            ["ev": .number(exposureEV)],
            ["warmth": .number(warmth), "tint": .number(tint)],
            ["amount": .number(contrast)],
            ["y": .array(curve.map(JSONValue.number))],
            ["shadow_rgb": .array(shadowRGB.map(JSONValue.number)),
             "highlight_rgb": .array(highlightRGB.map(JSONValue.number))],
            ["amount": .number(saturation)]
        ]
        try zip(Self.operationIDs, values).map(Operation.init).encode(to: encoder)
    }

    private static let operationIDs = ["exposure", "balance", "contrast", "curve", "split_tone", "saturation"]

    private struct Operation: Codable {
        let id: String
        let params: [String: JSONValue]

        init(id: String, params: [String: JSONValue]) {
            self.id = id
            self.params = params
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.strictContainer(["op_id", "params"])
            id = try fields.decode(String.self, forKey: Field("op_id"))
            params = try fields.decode([String: JSONValue].self, forKey: Field("params"))
        }

        enum CodingKeys: String, CodingKey { case id = "op_id"; case params }
    }
}

/// How a photo is made clearer (N21). The blur and grain were measured on the photo, so every size of it and every
/// export use the same values. Photos only, and applied before the colour adjustments.
public struct DetailV1: Codable, Equatable, Sendable {
    /// How much of the measured blur is removed, and how much fine texture is raised, from 0 to 1.
    public var sharpness: Double
    public var texture: Double
    /// The sigma of the measured blur in photo pixels, and the photo's longest edge when it was measured.
    public let blur: Double
    public let edge: Int
    /// Noise on encoded brightness: the typical level, and eight levels from dark to bright.
    public let grain: Double
    public let noise: [Double]

    public init(sharpness: Double, texture: Double, blur: Double, edge: Int, grain: Double, noise: [Double]) {
        self.sharpness = sharpness
        self.texture = texture
        self.blur = blur
        self.edge = edge
        self.grain = grain
        self.noise = noise
    }

    public func validated() throws {
        guard (0...1).contains(sharpness), (0...1).contains(texture), (0...3).contains(blur), (1...100_000).contains(edge),
              (0...1).contains(grain), noise.count == 8, noise.allSatisfy({ (0...1).contains($0) }) else {
            throw ContractError.invalid("The clearer-photo settings are outside the supported range.")
        }
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.strictContainer(["sharpness", "texture", "blur", "edge", "grain", "noise"])
        try self.init(sharpness: fields.decode(Double.self, forKey: Field("sharpness")),
                      texture: fields.decode(Double.self, forKey: Field("texture")),
                      blur: fields.decode(Double.self, forKey: Field("blur")), edge: fields.decode(Int.self, forKey: Field("edge")),
                      grain: fields.decode(Double.self, forKey: Field("grain")),
                      noise: fields.decode([Double].self, forKey: Field("noise")))
        try validated()
    }
}

public struct RecipeV1: Codable, Equatable, Sendable {
    public let sourceAssetID: UUID
    public let clipInstanceID: UUID
    public let inputProfileID: ColorProfile
    public var outputProfileID: ColorProfile
    public var globalOps: OpsV1
    public var globalLUT: LUTReference?
    public var globalKeyframes: [GradeKeyframe] = []
    public var localLayers: [LocalLayerV1] = []
    public var appearanceLocks: [AppearanceLockV1] = []
    public var detail: DetailV1?

    public static let schemaVersion = "1.0.0"
    public static let engineVersion = "tg-color-1"
    public static let workingSpace = "linear_rec709_d65"

    public init(
        sourceAssetID: UUID, clipInstanceID: UUID, inputProfileID: ColorProfile,
        outputProfileID: ColorProfile? = nil, globalOps: OpsV1 = .identity, globalLUT: LUTReference? = nil
    ) {
        self.sourceAssetID = sourceAssetID
        self.clipInstanceID = clipInstanceID
        self.inputProfileID = inputProfileID
        self.outputProfileID = outputProfileID ?? inputProfileID
        self.globalOps = globalOps
        self.globalLUT = globalLUT
    }

    public func validated() throws {
        guard UUIDv7.isValid(sourceAssetID), UUIDv7.isValid(clipInstanceID) else {
            throw ContractError.invalid("Invalid recipe source or clip identity.")
        }
        guard localLayers.count <= 8, appearanceLocks.count <= 4 else {
            throw ContractError.invalid("E_RESOURCE_LIMIT: A recipe allows up to eight local layers and four appearance locks.")
        }
        guard Set(localLayers.map(\.id)).count == localLayers.count,
              Set(appearanceLocks.map(\.id)).count == appearanceLocks.count else {
            throw ContractError.invalid("Local layers and appearance locks must have unique identities.")
        }
        for layer in localLayers { try layer.validated() }
        for lock in appearanceLocks { try lock.validated() }
        try GradeKeyframe.validate(globalKeyframes)
        try globalOps.validated()
        try globalLUT?.validated()
        try detail?.validated()
    }

    public init(from decoder: Decoder) throws {
        // Optional extension. A recipe without it keeps its original document and digest.
        let names = CodingKeys.allCases.map(\.rawValue)
        let extended = try decoder.container(keyedBy: Field.self).contains(Field(CodingKeys.detail.rawValue))
        let fields = try decoder.strictContainer(Set(extended ? names : names.filter { $0 != CodingKeys.detail.rawValue }))
        func decode<T: Decodable>(_ type: T.Type, _ key: CodingKeys) throws -> T {
            try fields.decode(type, forKey: Field(key.rawValue))
        }
        guard try decode(String.self, .schema) == Self.schemaVersion,
              try decode(String.self, .engine) == Self.engineVersion,
              try decode(String.self, .workingSpace) == Self.workingSpace else {
            throw ContractError.unsupported("The recipe engine or schema is unavailable.")
        }
        try self.init(
            sourceAssetID: UUIDv7.parse(decode(String.self, .source)),
            clipInstanceID: UUIDv7.parse(decode(String.self, .clip)),
            inputProfileID: decode(ColorProfile.self, .input),
            outputProfileID: decode(ColorProfile.self, .output),
            globalOps: decode(OpsV1.self, .ops),
            globalLUT: fields.decodeIfPresent(LUTReference.self, forKey: Field(CodingKeys.lut.rawValue))
        )
        globalKeyframes = try decode([GradeKeyframe].self, .keyframes)
        localLayers = try decode([LocalLayerV1].self, .layers)
        appearanceLocks = try decode([AppearanceLockV1].self, .locks)
        if extended { detail = try decode(DetailV1.self, .detail) }
        try validated()
    }

    public func encode(to encoder: Encoder) throws {
        try validated()
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(Self.schemaVersion, forKey: .schema)
        try fields.encode(Self.engineVersion, forKey: .engine)
        try fields.encode(sourceAssetID.uuidString.lowercased(), forKey: .source)
        try fields.encode(clipInstanceID.uuidString.lowercased(), forKey: .clip)
        try fields.encode(inputProfileID, forKey: .input)
        try fields.encode(outputProfileID, forKey: .output)
        try fields.encode(Self.workingSpace, forKey: .workingSpace)
        try fields.encode(globalOps, forKey: .ops)
        try fields.encode(globalLUT, forKey: .lut)
        try fields.encode(globalKeyframes, forKey: .keyframes)
        try fields.encode(localLayers, forKey: .layers)
        try fields.encode(appearanceLocks, forKey: .locks)
        try fields.encodeIfPresent(detail, forKey: .detail)
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schema = "schema_version", engine = "engine_version"
        case source = "source_asset_id", clip = "clip_instance_id"
        case input = "input_profile_id", output = "output_profile_id", workingSpace = "working_space_id"
        case ops = "global_ops", lut = "global_lut", keyframes = "global_keyframes"
        case layers = "local_layers", locks = "appearance_locks", detail
    }
}

public enum ReferenceFacet: String, Codable, CaseIterable, Sendable, Identifiable {
    case palette, exposure, contrast, saturation
    case shadowDepth = "shadow_depth"
    case shadowColour = "shadow_colour"
    case highlightSoftness = "highlight_softness"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .palette: "Colour palette"
        case .exposure: "Exposure"
        case .contrast: "Contrast"
        case .saturation: "Saturation"
        case .shadowDepth: "Shadow depth"
        case .shadowColour: "Shadow colour (experimental)"
        case .highlightSoftness: "Highlight softness"
        }
    }
}

struct Field: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ value: String) { stringValue = value }
    init(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { return nil }
}

extension Decoder {
    func strictContainer(_ fields: Set<String>) throws -> KeyedDecodingContainer<Field> {
        let result = try container(keyedBy: Field.self)
        guard Set(result.allKeys.map(\.stringValue)) == fields else {
            throw ContractError.invalid("Document fields do not match the supported schema.")
        }
        return result
    }
}
