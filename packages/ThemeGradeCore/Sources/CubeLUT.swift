import Foundation
import ThemeGradeContracts

public struct CubeLUT: Sendable {
    public let size: Int
    public let digest: String
    public let manifest: Data
    public let canonicalVertices: Data
    let vertices: [Float]
    public let localContrast: LocalContrast?

    public func withLocalContrast(_ detail: LocalContrast?) throws -> Self {
        if localContrast == detail { return self }
        return try Self.make(CubeTable(size: size, vertices: vertices), localContrast: detail)
    }

    public static func parse(_ data: Data, inputProfile: ColorProfile, outputProfile: ColorProfile) throws -> Self {
        guard inputProfile == .sRGB, outputProfile == .sRGB else {
            throw ContractError.unsupported("A grading LUT needs explicit sRGB input and output domain declarations.")
        }
        let table = try CubeTable.parse(data)
        return try make(table, sourceDigest: ContentDigest.sha256(data))
    }

    static func make(_ table: CubeTable, sourceDigest: String? = nil,
                     localContrast: LocalContrast? = nil) throws -> Self {
        try localContrast?.validate()
        let bytes = table.canonicalBytes
        let manifest = try CanonicalJSON.encode(CubeManifest(
            size: table.size, vertexBlobSHA256: ContentDigest.sha256(bytes),
            sourceFileSHA256: sourceDigest, localContrast: localContrast
        ))
        return Self(size: table.size, digest: ContentDigest.sha256(manifest),
                    manifest: manifest, canonicalVertices: bytes, vertices: table.vertices, localContrast: localContrast)
    }

    public static func load(manifest: Data, vertices: Data) throws -> Self {
        let record = try CanonicalJSON.decode(CubeManifest.self, from: manifest)
        try record.localContrast?.validate()
        guard [17, 33, 65].contains(record.size),
              record == CubeManifest(size: record.size, vertexBlobSHA256: record.vertexBlobSHA256,
                                     sourceFileSHA256: record.sourceFileSHA256, localContrast: record.localContrast),
              record.sourceFileSHA256.map(ContentDigest.isValid) ?? true,
              try CanonicalJSON.encode(record) == manifest,
              vertices.count == record.size * record.size * record.size * 3 * MemoryLayout<Float>.stride,
              ContentDigest.sha256(vertices) == record.vertexBlobSHA256 else {
            throw ContractError.invalid("The LUT manifest or vertex bytes failed integrity checks.")
        }
        var values = [Float]()
        values.reserveCapacity(vertices.count / MemoryLayout<Float>.stride)
        try vertices.withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count, by: MemoryLayout<Float>.stride) {
                let bitPattern = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                let value = Float(bitPattern: bitPattern)
                guard (0...1).contains(value) else {
                    throw ContractError.invalid("The LUT contains an invalid vertex.")
                }
                values.append(value)
            }
        }
        return Self(size: record.size, digest: ContentDigest.sha256(manifest),
                    manifest: manifest, canonicalVertices: vertices, vertices: values, localContrast: record.localContrast)
    }

    public func reference(strength: Double = 1) throws -> LUTReference {
        let reference = LUTReference(sha256: digest, size: size, strength: strength)
        try reference.validated()
        return reference
    }
}

private struct CubeManifest: Codable, Equatable {
    let schemaVersion: String
    let artifactType: String
    let size: Int
    let inputDomain: String
    let outputDomain: String
    let vertexOrder: String
    let vertexFormat: String
    let vertexBlobSHA256: String
    let sourceFileSHA256: String?
    let localContrast: LocalContrast?

    init(size: Int, vertexBlobSHA256: String, sourceFileSHA256: String?, localContrast: LocalContrast?) {
        schemaVersion = localContrast == nil ? "1.0.0" : "1.1.0"
        self.localContrast = localContrast
        artifactType = "lut3d"
        self.size = size
        inputDomain = "srgb_encoded_v1"
        outputDomain = "srgb_encoded_v1"
        vertexOrder = "r_fastest"
        vertexFormat = "rgb_float32le"
        self.vertexBlobSHA256 = vertexBlobSHA256
        self.sourceFileSHA256 = sourceFileSHA256
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case artifactType = "artifact_type"
        case size
        case inputDomain = "input_domain"
        case outputDomain = "output_domain"
        case vertexOrder = "vertex_order"
        case vertexFormat = "vertex_format"
        case vertexBlobSHA256 = "vertex_blob_sha256"
        case sourceFileSHA256 = "source_file_sha256"
        case localContrast = "local_contrast"
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(schemaVersion, forKey: .schemaVersion)
        try fields.encode(artifactType, forKey: .artifactType)
        try fields.encode(size, forKey: .size)
        try fields.encode(inputDomain, forKey: .inputDomain)
        try fields.encode(outputDomain, forKey: .outputDomain)
        try fields.encode(vertexOrder, forKey: .vertexOrder)
        try fields.encode(vertexFormat, forKey: .vertexFormat)
        try fields.encode(vertexBlobSHA256, forKey: .vertexBlobSHA256)
        try fields.encode(sourceFileSHA256, forKey: .sourceFileSHA256)
        try fields.encodeIfPresent(localContrast, forKey: .localContrast)
    }
}

struct CubeTable {
    let size: Int
    let vertices: [Float]

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= 16 * 1024 * 1024, let source = String(data: data, encoding: .utf8) else {
            throw ContractError.unsupported("The cube must be a bounded UTF-8 .cube file.")
        }
        var size: Int?
        var hasMinimum = false
        var hasMaximum = false
        var hasTitle = false
        var values = [Float]()
        for rawLine in source.split(whereSeparator: \.isNewline) {
            let line = stripComment(rawLine)
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first else { continue }
            switch first {
            case "TITLE":
                let title = line.drop(while: \.isWhitespace).dropFirst(5).trimmingCharacters(in: .whitespaces)
                guard values.isEmpty, !hasTitle, title.count >= 2,
                      title.first == "\"", title.last == "\"",
                      !title.dropFirst().dropLast().contains("\"") else {
                    throw invalidLine()
                }
                hasTitle = true
            case "LUT_3D_SIZE":
                guard size == nil, values.isEmpty, fields.count == 2,
                      let parsed = Int(fields[1]), [17, 33, 65].contains(parsed) else {
                    throw invalidLine()
                }
                size = parsed
                values.reserveCapacity(parsed * parsed * parsed * 3)
            case "DOMAIN_MIN":
                guard values.isEmpty, !hasMinimum, fields.count == 4,
                      fields.dropFirst().allSatisfy({ Double($0) == 0 }) else { throw invalidLine() }
                hasMinimum = true
            case "DOMAIN_MAX":
                guard values.isEmpty, !hasMaximum, fields.count == 4,
                      fields.dropFirst().allSatisfy({ Double($0) == 1 }) else { throw invalidLine() }
                hasMaximum = true
            default:
                guard let size, fields.count == 3, values.count < size * size * size * 3,
                      hasMinimum, hasMaximum else { throw invalidLine() }
                for field in fields {
                    guard let value = Double(field), (0...1).contains(value) else { throw invalidLine() }
                    values.append(Float(value))
                }
            }
        }
        guard let size, values.count == size * size * size * 3 else {
            throw ContractError.unsupported("The 3D LUT has an incorrect vertex count.")
        }
        return Self(size: size, vertices: values)
    }

    private static func stripComment(_ line: Substring) -> Substring {
        var quoted = false
        for index in line.indices {
            if line[index] == "\"" { quoted.toggle() }
            if line[index] == "#" && !quoted { return line[..<index] }
        }
        return line
    }

    private static func invalidLine() -> ContractError {
        .unsupported("Unsupported .cube directive, domain or vertex.")
    }

    var canonicalBytes: Data {
        var raw = vertices.map { $0.bitPattern.littleEndian }
        return raw.withUnsafeMutableBytes { Data($0) }
    }

    func trilinear(_ sample: ArraySlice<Float>) -> [Double] {
        let position = sample.prefix(3).map { Double($0) * Double(size - 1) }
        let base = position.map { min(Int($0), size - 2) }
        let fraction = zip(position, base).map { $0 - Double($1) }
        var result = [Double](repeating: 0, count: 3)
        for blue in 0...1 {
            for green in 0...1 {
                for red in 0...1 {
                    let index = (base[0] + red + size * (base[1] + green + size * (base[2] + blue))) * 3
                    let weight = (red == 0 ? 1 - fraction[0] : fraction[0])
                        * (green == 0 ? 1 - fraction[1] : fraction[1])
                        * (blue == 0 ? 1 - fraction[2] : fraction[2])
                    for channel in 0..<3 { result[channel] += weight * Double(vertices[index + channel]) }
                }
            }
        }
        return result
    }

    func serialized() -> Data {
        var text = "TITLE \"ThemeGrade\"\nLUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        text.reserveCapacity(vertices.count * 12)
        for index in stride(from: 0, to: vertices.count, by: 3) {
            let values = vertices[index..<(index + 3)].map { String(format: "%.9g", Double($0)) }
            text += values.joined(separator: " ") + "\n"
        }
        return Data(text.utf8)
    }
}
