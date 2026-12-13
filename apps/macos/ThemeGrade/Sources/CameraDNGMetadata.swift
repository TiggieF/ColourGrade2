import Foundation
import ThemeGradeContracts

/// Check the original TIFF directories before asking Core Image for an image.
/// The root can be a preview with completely different dimensions and depth.
/// A CFA tag on a thumbnail alone must never qualify a linear or rendered DNG.
struct CameraDNGMetadata: Codable, Equatable, Sendable {
    let sensorWidth: Int
    let sensorHeight: Int
    let bitDepth: Int
    let cfaPattern: [UInt8]
    let frameRate: Int?
    let calibrationSHA256: String

    init(reading bytes: Data) throws {
        let malformed = ContractError.unsupported("Choose a mosaiced DNG with one full-resolution sensor image and complete camera calibration.")
        guard bytes.count >= 10, bytes[0] == bytes[1], [0x49, 0x4d].contains(bytes[0]) else { throw malformed }
        let little = bytes[0] == 0x49
        // All offsets below are bounded by the directory or the field's byte span.
        func number(_ position: Int, _ count: Int) -> Int {
            var value = 0
            for i in 0..<count { value = value * 256 + Int(bytes[position + (little ? count - 1 - i : i)]) }
            return value
        }

        // Read only the fields used for admission and comparison. Do not follow
        // pointer chains or allocate according to a file-supplied element count.
        typealias Field = (offset: Int, size: Int, count: Int)
        typealias Directory = [Int: Field]
        let calibration: Set<Int> = [
            50706, 50708, 50710, 50711, 50713, 50714, 50717, 50718, 50719, 50720,
            50721, 50722, 50723, 50724, 50727, 50728, 50730, 50778, 50779, 50829, 50964, 50965
        ]
        let required: Set<Int> = [254, 256, 257, 258, 262, 277, 330, 33421, 33422, 51044]
        func directory(_ offset: Int) throws -> Directory {
            guard (8...(bytes.count - 2)).contains(offset) else { throw malformed }
            let count = number(offset, 2)
            guard count <= 4096, offset + 2 + count * 12 + 4 <= bytes.count else { throw malformed }
            var fields: Directory = [:]
            for i in 0..<count {
                let p = offset + 2 + i * 12
                let tag = number(p, 2)
                guard required.contains(tag) || calibration.contains(tag) else { continue }
                let type = number(p + 2, 2), length = number(p + 4, 4)
                guard fields[tag] == nil, (1...4096).contains(length),
                      let size = [1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 10: 8, 13: 4][type] else { throw malformed }
                let start = size * length <= 4 ? p + 8 : number(p + 8, 4)
                guard start >= 8, start + size * length <= bytes.count else { throw malformed }
                fields[tag] = (start, size, length)
            }
            return fields
        }
        func scalar(_ field: Field?) -> Int? {
            guard let field, field.count == 1, [2, 4].contains(field.size) else { return nil }
            return number(field.offset, field.size)
        }
        guard number(2, 2) == 42 else { throw malformed }
        let root = try directory(number(4, 4))
        guard let version = root[50706], version.count == 4, version.size == 1,
              bytes[version.offset] == 1 else { throw malformed }
        var images = [root]
        if let children = root[330] {
            guard children.size == 4, children.count <= 32 else { throw malformed }
            for index in 0..<children.count {
                images.append(try directory(number(children.offset + 4 * index, 4)))
            }
        }
        let mosaics = images.filter { scalar($0[262]) == 32803 && ($0[254] == nil || scalar($0[254]) == 0) }
        guard mosaics.count == 1, let raw = mosaics.first,
              raw[277] == nil || scalar(raw[277]) == 1,
              let width = scalar(raw[256]), let height = scalar(raw[257]),
              (1...32768).contains(width), (1...32768).contains(height),
              let depth = scalar(raw[258]), (8...16).contains(depth),
              let repeatSize = raw[33421], repeatSize.count == 2, repeatSize.size == 2,
              let pattern = raw[33422], pattern.size == 1, pattern.count <= 256,
              pattern.count == number(repeatSize.offset, 2) * number(repeatSize.offset + 2, 2),
              raw[50714] != nil, raw[50717] != nil,
              root[50708] != nil, root[50721] != nil, root[50728] != nil else { throw malformed }
        sensorWidth = width
        sensorHeight = height
        bitDepth = depth
        cfaPattern = Array(bytes[pattern.offset..<(pattern.offset + pattern.count)])
        guard Set(cfaPattern) == [0, 1, 2] else { throw malformed }

        // CinemaDNG FrameRate is a signed rational. A negative (varying) or
        // fractional rate cannot be represented by the fixed integer-rate writer.
        var rate: Int?
        for field in [root[51044], raw[51044]].compactMap({ $0 }) {
            guard field.size == 8, field.count == 1 else { throw malformed }
            let numerator = number(field.offset, 4), denominator = number(field.offset + 4, 4)
            guard numerator > 0, denominator > 0, numerator <= Int32.max, denominator <= Int32.max,
                  numerator.isMultiple(of: denominator), rate == nil || rate == numerator / denominator else {
                throw ContractError.unsupported("Use a CinemaDNG sequence with a consistent whole-number frame rate.")
            }
            rate = numerator / denominator
        }
        frameRate = rate

        // Include sensor crop, reference illuminants and calibration matrices
        // even when the decoder omits them from its public properties.
        var settings = Data()
        for fields in [root, raw] {
            for tag in calibration.union([33421]).sorted() {
                guard let value = fields[tag] else { continue }
                settings.append(contentsOf: "\(tag)/\(value.size)/\(value.count)/".utf8)
                settings.append(bytes[value.offset..<(value.offset + value.size * value.count)])
            }
            settings.append(0)
        }
        calibrationSHA256 = ContentDigest.sha256(settings)
    }
}
