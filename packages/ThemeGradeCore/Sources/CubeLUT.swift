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
        guard inputProfile == outputProfile else {
            throw ContractError.unsupported("A grading LUT needs the same encoding on both sides.")
        }
        var table = try CubeTable.parse(data)
        if inputProfile != .sRGB {
            // The engine reads every table in sRGB steps. A video's LUT is made for the video's own.
            let read = table
            table = try CubeFit.table(size: 65) { grid, _, _ in
                let light = grid.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                let code = CubeFit.encoded(light, as: inputProfile)
                @Sendable func light709(_ value: Double) -> Float { Float(copysign(pow(abs(value), 2.4), value)) }
                let rows = 64, count = code.count / 4
                let out = [Float](unsafeUninitializedCapacity: code.count) { output, filled in
                    nonisolated(unsafe) let out = output
                    DispatchQueue.concurrentPerform(iterations: rows) { row in
                        code.withUnsafeBufferPointer { code in
                            read.vertices.withUnsafeBufferPointer { vertices in
                                for i in (row * count / rows)..<((row + 1) * count / rows) {
                                    let colour = CubeTable.trilinear(vertices, size: read.size, code[4 * i], code[4 * i + 1], code[4 * i + 2])
                                    out[4 * i] = light709(colour.0)
                                    out[4 * i + 1] = light709(colour.1)
                                    out[4 * i + 2] = light709(colour.2)
                                    out[4 * i + 3] = 1
                                }
                            }
                        }
                    }
                    filled = code.count
                }
                return CubeFit.encoded(out, as: .sRGB)
            }
        }
        return try make(table, sourceDigest: ContentDigest.sha256(data))
    }

    /// The table as an ordinary .cube file, with nothing lost.
    public func file(title: String, notes: [String] = []) -> Data {
        CubeTable(size: size, vertices: vertices).serialized(title: title, notes: notes)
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
                guard CubeFit.range.contains(value) else {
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

    /// Reads a .cube of 2 to 65 points a side. The format lets a file leave the domain out and go past black and white.
    static func parse(_ data: Data) throws -> Self {
        guard data.count <= 16 * 1024 * 1024, let source = String(data: data, encoding: .utf8) else {
            throw ContractError.unsupported("This isn’t a .cube file ThemeGrade can read. It must be plain text of up to 16 MB.")
        }
        var size: Int?
        var values = [Float]()
        for rawLine in source.split(whereSeparator: \.isNewline) {
            let fields = stripComment(rawLine).split(whereSeparator: \.isWhitespace)
            guard let first = fields.first else { continue }
            func numbers() -> [Double] { fields.dropFirst().compactMap { Double($0) } }
            switch first {
            case "TITLE": continue
            case "LUT_1D_SIZE", "LUT_1D_INPUT_RANGE":
                throw ContractError.unsupported("This is a 1D LUT, or has one inside. ThemeGrade reads 3D LUTs.")
            case "LUT_3D_SIZE":
                guard size == nil, values.isEmpty, fields.count == 2, let parsed = Int(fields[1]), (2...65).contains(parsed) else {
                    throw ContractError.unsupported("ThemeGrade reads 3D LUTs of 2 to 65 points a side.")
                }
                size = parsed
                values.reserveCapacity(parsed * parsed * parsed * 3)
            case "DOMAIN_MIN", "DOMAIN_MAX", "LUT_3D_INPUT_RANGE":
                let expected = first == "DOMAIN_MIN" ? [0.0, 0, 0] : first == "DOMAIN_MAX" ? [1, 1, 1] : [0, 1]
                guard values.isEmpty, fields.count == expected.count + 1, numbers() == expected else {
                    throw ContractError.unsupported("This LUT expects colours outside the usual 0 to 1, as some camera LUTs do. ThemeGrade can’t use it.")
                }
            default:
                guard let size, fields.count == 3, values.count < size * size * size * 3 else { throw invalidLine() }
                for field in fields {
                    guard let value = Double(field), value.isFinite else { throw invalidLine() }
                    values.append(Float(min(Double(CubeFit.range.upperBound), max(Double(CubeFit.range.lowerBound), value))))
                }
            }
        }
        guard let size, values.count == size * size * size * 3 else {
            throw ContractError.unsupported("This LUT is incomplete: it doesn’t have as many colours as it says.")
        }
        let table = Self(size: size, vertices: values)
        return [17, 33, 65].contains(size) ? table : table.resized(to: size < 17 ? 33 : 65)
    }

    /// The engine keeps tables of 17, 33 or 65 points a side.
    private func resized(to side: Int) -> Self {
        var read = [Float]()
        read.reserveCapacity(side * side * side * 3)
        for i in 0..<(side * side * side) {
            let place = [Float(i % side), Float(i / side % side), Float(i / side / side)].map { $0 / Float(side - 1) }
            read += trilinear(place[...]).map { Float($0) }
        }
        return Self(size: side, vertices: read)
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
        .unsupported("This .cube file has a line ThemeGrade can’t read.")
    }

    var canonicalBytes: Data {
        var raw = vertices.map { $0.bitPattern.littleEndian }
        return raw.withUnsafeMutableBytes { Data($0) }
    }

    func trilinear(_ sample: ArraySlice<Float>) -> [Double] {
        let i = sample.startIndex
        let colour = vertices.withUnsafeBufferPointer { Self.trilinear($0, size: size, sample[i], sample[i + 1], sample[i + 2]) }
        return [colour.0, colour.1, colour.2]
    }

    /// Plain numbers only: fitting a table asks for millions of colours.
    static func trilinear(_ vertices: UnsafeBufferPointer<Float>, size: Int, _ r: Float, _ g: Float, _ b: Float)
        -> (Double, Double, Double) {
        let last = Double(size - 1)
        let x = Double(r) * last, y = Double(g) * last, z = Double(b) * last
        let i = min(Int(x), size - 2), j = min(Int(y), size - 2), k = min(Int(z), size - 2)
        let fx = x - Double(i), fy = y - Double(j), fz = z - Double(k)
        var red = 0.0, green = 0.0, blue = 0.0
        for corner in 0..<8 {
            let dx = corner & 1, dy = corner >> 1 & 1, dz = corner >> 2
            let weight = (dx == 0 ? 1 - fx : fx) * (dy == 0 ? 1 - fy : fy) * (dz == 0 ? 1 - fz : fz)
            let at = (i + dx + size * (j + dy + size * (k + dz))) * 3
            red += weight * Double(vertices[at])
            green += weight * Double(vertices[at + 1])
            blue += weight * Double(vertices[at + 2])
        }
        return (red, green, blue)
    }

    /// `notes` go in as comments, which every reader skips.
    func serialized(title: String = "ThemeGrade", notes: [String] = []) -> Data {
        // The format has no way to write a quote inside a title.
        let title = title.filter { $0 != "\"" && !$0.isNewline }
        var text = "TITLE \"\(title)\"\n" + notes.map { "# " + $0.filter { !$0.isNewline } + "\n" }.joined()
        text += "LUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        text.reserveCapacity(vertices.count * 12)
        for index in stride(from: 0, to: vertices.count, by: 3) {
            let values = vertices[index..<(index + 3)].map { String(format: "%.9g", Double($0)) }
            text += values.joined(separator: " ") + "\n"
        }
        return Data(text.utf8)
    }
}
