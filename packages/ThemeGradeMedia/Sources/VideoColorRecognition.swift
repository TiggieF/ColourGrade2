import AVFoundation
import Foundation

/// What a file says about its own colours, and what it leaves open (N28).
public struct VideoColorRecognition: Equatable, Sendable {
    public enum Evidence: String, Sendable {
        /// The file's colour label names the format.
        case label
        /// The camera wrote the format into its notes inside the file.
        case cameraNotes = "camera_notes"
        /// The file says nothing, so normal video is assumed.
        case assumed
    }

    public let format: VideoColorFormat
    public let evidence: Evidence
    public let matrix: VideoMatrix
    /// Who made the camera, when the file says so. It puts that maker's formats first in a suggestion.
    public let maker: VideoColorFormat.Maker?

    /// Formats to offer for a clip that looks like flat camera footage, likeliest first.
    public var suggestions: [VideoColorFormat] {
        let common: [VideoColorFormat] = [.sLog3Cine, .vLog, .canonLog3, .dLog, .fLog2, .nLog, .logC3, .blackmagicFilm]
        guard let maker else { return common }
        let own = VideoColorFormat.allCases.filter { $0.maker == maker }
        return own + common.filter { !own.contains($0) }
    }
}

extension VideoMedia {
    /// Reads the colour label. A label that is missing is guessed from the size, as players do.
    static func recognise(_ format: CMFormatDescription, width: Int, height: Int,
                          notes: String?, maker: VideoColorFormat.Maker?) throws -> VideoColorRecognition {
        let values = CMFormatDescriptionGetExtensions(format) as? [String: Any] ?? [:]
        func tag(_ key: CFString) -> String? { values[key as String] as? String }
        let primaries = tag(kCMFormatDescriptionExtension_ColorPrimaries)
        let transfer = tag(kCMFormatDescriptionExtension_TransferFunction)
        // Apple's symbols for these two names need macOS 14.2 and 26, but a file can carry them on any version.
        let log = values["LogTransferFunction"] as? String
        let large = max(width, height) >= 1280 || min(width, height) > 576

        let matrix: VideoMatrix
        switch tag(kCMFormatDescriptionExtension_YCbCrMatrix) {
        case "ITU_R_709_2": matrix = .rec709
        // Code 5 is the PAL name for the same numbers. Many Android phones write it.
        case "ITU_R_601_4", "YCbCrMatrix#5": matrix = .rec601
        case "ITU_R_2020": matrix = .rec2020
        case "SMPTE_240M_1995": matrix = .smpte240
        case nil:
            let wide = primaries == "ITU_R_2020" || log != nil
            matrix = wide ? .rec2020 : large ? .rec709 : .rec601
        case let name?: throw VideoMediaError.unsupported("This video’s colour label (\(name)) isn’t supported.")
        }
        func found(_ format: VideoColorFormat, _ evidence: VideoColorRecognition.Evidence = .label) -> VideoColorRecognition {
            VideoColorRecognition(format: format, evidence: evidence, matrix: matrix, maker: maker)
        }

        if let log {
            if log == "com.apple.rec2020.apple-log" { return found(.appleLog) }
            if log == "com.apple.apple-wide-gamut.apple-log" { return found(.appleLog2) }
            throw VideoMediaError.unsupported("This video uses a camera format that isn’t supported (\(log)).")
        }
        // Cameras label log footage as ordinary video, so their own notes count for more.
        if let notes, let named = cameraFormat(inNotes: notes) { return found(named, .cameraNotes) }

        let p3 = ["P3_D65", "DCI_P3"]
        let isP3 = primaries.map(p3.contains) ?? false
        switch transfer {
        case "ITU_R_2100_HLG":
            if isP3 { throw VideoMediaError.unsupported("HLG video with P3 colours isn’t supported.") }
            return found(.hlg)
        case "SMPTE_ST_2084_PQ":
            return found(isP3 ? .pqP3 : .pq)
        case "IEC_sRGB":
            return found(isP3 ? .displayP3 : .sRGB)
        case "Linear", "SMPTE_ST_428_1":
            throw VideoMediaError.unsupported("This video stores light in a way that isn’t supported. Export it as ordinary video first.")
        default: break
        }
        switch primaries {
        case "ITU_R_709_2": return found(.rec709)
        case "ITU_R_2020": return found(.rec2020)
        case "SMPTE_C": return found(.ntsc)
        case "EBU_3213": return found(.pal)
        case let name? where p3.contains(name): return found(.videoP3)
        default: return found(.rec709, .assumed)
        }
    }

    /// Sony cameras write what they recorded as XML inside the file.
    static func cameraFormat(inNotes notes: String) -> VideoColorFormat? {
        func value(of item: String) -> String? {
            guard let start = notes.range(of: item) else { return nil }
            let tail = notes[start.upperBound...].prefix(200)
            guard let open = tail.range(of: "value=\"")?.upperBound, let close = tail[open...].firstIndex(of: "\"") else { return nil }
            return tail[open..<close].lowercased()
        }
        guard let gamma = value(of: "CaptureGammaEquation") else { return nil }
        let colours = value(of: "CaptureColorPrimaries") ?? ""
        if gamma.contains("s-log3") || gamma.contains("slog3") {
            let plain = colours.contains("gamut3") && !colours.contains("cine") && !gamma.contains("cine")
            return plain ? .sLog3 : .sLog3Cine
        }
        if gamma.contains("s-log2") || gamma.contains("slog2") { return .sLog2 }
        return nil
    }

    /// The camera's own notes, read from the small parts of the file only. The picture data is skipped.
    static func cameraNotes(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd() else { return nil }
        var offset: UInt64 = 0
        // A normal file has a handful of parts. The limits only stop a damaged one from taking long.
        for _ in 0..<64 where offset + 8 <= end {
            guard (try? file.seek(toOffset: offset)) != nil, let head = try? file.read(upToCount: 16), head.count >= 8 else { return nil }
            func number(_ range: Range<Int>) -> UInt64 { head[range].reduce(0) { $0 << 8 | UInt64($1) } }
            var length = number(0..<4)
            let kind = String(decoding: head[4..<8], as: UTF8.self)
            if length == 1 {
                guard head.count == 16 else { return nil }
                length = number(8..<16)
            } else if length == 0 {
                length = end - offset
            }
            guard length >= 8, length <= end - offset else { return nil }
            if ["meta", "uuid", "udta", "moov"].contains(kind) {
                guard (try? file.seek(toOffset: offset)) != nil,
                      let part = try? file.read(upToCount: Int(min(length, 16 * 1024 * 1024))) else { return nil }
                if let found = part.range(of: Data("CaptureGammaEquation".utf8)) {
                    let low = max(part.startIndex, found.lowerBound - 4096), high = min(part.endIndex, found.upperBound + 4096)
                    return String(decoding: part[low..<high], as: UTF8.self)
                }
            }
            offset += length
        }
        return nil
    }

    static func cameraMaker(_ asset: AVURLAsset, notes: String?) async -> VideoColorFormat.Maker? {
        var names: [String] = []
        for item in (try? await asset.load(.metadata)) ?? [] {
            let identifier = item.identifier
            let isMake = item.commonKey == .commonKeyMake || identifier == .quickTimeMetadataMake
                || identifier == .quickTimeUserDataMake || identifier == .commonIdentifierMake
            if isMake, let text = try? await item.load(.stringValue) { names.append(text) }
        }
        if notes != nil { names.append("Sony") }
        // The start of an MP4 file names its kind, and some makers use their own.
        if let file = try? FileHandle(forReadingFrom: asset.url), let head = try? file.read(upToCount: 40) {
            try? file.close()
            let brands = String(decoding: head, as: UTF8.self)
            for (mark, name) in [("XAVC", "Sony"), ("CAEP", "Canon"), ("pana", "Panasonic"), ("PANA", "Panasonic"), ("niko", "Nikon")]
            where brands.contains(mark) { names.append(name) }
        }
        let known: [(String, VideoColorFormat.Maker)] = [
            ("sony", .sony), ("canon", .canon), ("panasonic", .panasonic), ("lumix", .panasonic), ("fuji", .fujifilm),
            ("nikon", .nikon), ("dji", .dji), ("arri", .arri), ("blackmagic", .blackmagic), ("red digital", .red),
            ("leica", .leica), ("gopro", .goPro), ("apple", .apple)
        ]
        for name in names.map({ $0.lowercased() }) {
            if let match = known.first(where: { name.contains($0.0) }) { return match.1 }
        }
        return nil
    }

    /// Whether a frame looks like ungraded camera footage: no real black, no real white and pale colours.
    /// Fog can look the same, so this only ever leads to a suggestion.
    public static func looksFlat(_ rgba: [Float]) -> Bool {
        let count = rgba.count / 4
        guard count >= 64 else { return false }
        let stride = max(1, count / 40_000)
        var histogram = [Int](repeating: 0, count: 256)
        var colourful = 0.0
        var used = 0
        for pixel in Swift.stride(from: 0, to: count, by: stride) {
            let r = Double(rgba[pixel * 4]), g = Double(rgba[pixel * 4 + 1]), b = Double(rgba[pixel * 4 + 2])
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            histogram[Int(max(0, min(1, luma)) * 255)] += 1
            colourful += max(r, g, b) - min(r, g, b)
            used += 1
        }
        func level(_ share: Double) -> Double {
            var seen = 0
            for (index, value) in histogram.enumerated() {
                seen += value
                if Double(seen) >= share * Double(used) { return Double(index) / 255 }
            }
            return 1
        }
        let dark = level(0.005), bright = level(0.995)
        // An even frame, such as a wall or a title card, says nothing either way. Measured on 48 pictures: these limits
        // noticed 92 to 100% of them as S-Log3 or Canon Log 3, and 2% of them as ordinary pictures.
        return dark >= 0.03 && bright <= 0.85 && bright - dark >= 0.08 && bright >= 0.25
            && colourful / Double(used) <= 0.15
    }
}
