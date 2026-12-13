import Foundation

/// Scripted Bayer chart and numeric transform. These exercise plumbing, not a camera calibration.
enum CameraTestFixtures {
    static func make(in directory: URL) throws -> (dng: URL, sequence: URL, cube: URL) {
        let sequence = directory.appending(path: "Chart")
        try FileManager.default.createDirectory(at: sequence, withIntermediateDirectories: true)
        for index in 0...2 {
            try chart(index: index).write(to: sequence.appending(path: "frame00\(index).dng"))
        }
        let cube = directory.appending(path: "Technical.cube")
        var table = "LUT_3D_SIZE 17\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 {
                    table += "\(Double(r) / 32) \(Double(g) / 16) \(Double(b) / 16)\n"
                }
            }
        }
        try Data(table.utf8).write(to: cube)
        return (sequence.appending(path: "frame000.dng"), sequence, cube)
    }

    static func chart(index: Int, orientation: Int = 1, photometric: Int = 32803,
                      reduced: Bool = false, includeNeutral: Bool = true, illuminant: Int = 21,
                      frameRate: (Int, Int)? = nil) -> Data {
        let width = 512, height = 384
        func short(_ number: Int) -> Data {
            withUnsafeBytes(of: UInt16(number).littleEndian, Data.init(_:))
        }
        func long(_ number: Int) -> Data {
            withUnsafeBytes(of: UInt32(truncatingIfNeeded: number).littleEndian, Data.init(_:))
        }
        var entries = [(tag: Int, type: Int, count: Int, value: Data)]()
        func field(_ tag: Int, _ type: Int, _ bytes: Data) {
            entries.append((tag, type, bytes.count / [1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 10: 8][type]!, bytes))
        }
        field(254, 4, long(reduced ? 1 : 0))
        field(256, 4, long(width))
        field(257, 4, long(height))
        field(258, 3, short(16))
        field(259, 3, short(1))
        field(262, 3, short(photometric))
        field(271, 2, Data("ThemeGrade\0".utf8))
        field(272, 2, Data("Synthetic Chart\0".utf8))
        field(273, 4, long(0))
        field(274, 3, short(orientation))
        field(277, 3, short(1))
        field(278, 4, long(height))
        field(279, 4, long(width * height * 2))
        field(284, 3, short(1))
        field(33421, 3, short(2) + short(2))
        field(33422, 1, Data([0, 1, 1, 2]))
        field(50706, 1, Data([1, 4, 0, 0]))
        field(50707, 1, Data([1, 1, 0, 0]))
        field(50708, 2, Data("ThemeGrade Synthetic Chart\0".utf8))
        field(50714, 3, short(0))
        field(50717, 4, long(65535))
        field(50721, 10, [32405, -15371, -4985, -9693, 18760, 415, 556, -2040, 10572]
            .reduce(into: Data()) { $0 += long($1) + long(10000) })
        if includeNeutral {
            field(50728, 5, (1...3).reduce(into: Data()) { data, _ in data += long(1) + long(1) })
        }
        field(50778, 3, short(illuminant))
        if let (numerator, denominator) = frameRate {
            field(51044, 10, long(numerator) + long(denominator))
        }
        var header = Data("II".utf8) + short(42) + long(8) + short(entries.count)
        var metadata = Data()
        let offset = 10 + 12 * entries.count + 4
        var strip = 0
        for entry in entries {
            header += short(entry.tag) + short(entry.type) + long(entry.count)
            if entry.tag == 273 { strip = header.count }
            if entry.value.count <= 4 {
                header += entry.value + Data(repeating: 0, count: 4 - entry.value.count)
            } else {
                header += long(offset + metadata.count)
                metadata += entry.value
                if metadata.count % 2 == 1 { metadata.append(0) }
            }
        }
        header += long(0) + metadata
        header.replaceSubrange(strip..<(strip + 4), with: long(header.count))
        var pixels = [UInt16]()
        for y in 0..<height {
            for x in 0..<width {
                let channel = x % 2 + y % 2
                let sample = 3000 + (x / 64) * 3600 + index * 4000 + ((y / 64) % 3 == channel ? 4000 : 0)
                pixels.append(UInt16(sample).littleEndian)
            }
        }
        header += pixels.withUnsafeBytes { Data($0) }
        return header
    }
}
