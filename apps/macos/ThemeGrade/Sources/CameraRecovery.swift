import Foundation
import ThemeGradeContracts

/// One fixed curve per development. A nil record means the historical
/// pipeline exactly, including the decoder's zero extended range.
struct CameraRecovery: Codable, Equatable, Sendable {
    var highlights: Int = 0
    var shadows: Int = 0
    private(set) var version = 1

    var enabled: Bool { highlights != 0 || shadows != 0 }
    var summary: String { "Highlight roll-off \(highlights)% · Shadow lift \(shadows)%" }
    var extendedRange: Float { Float(highlights) / 50 }

    func validate() throws {
        guard version == 1, (0...100).contains(highlights), (0...100).contains(shadows) else {
            throw ContractError.invalid("Choose highlight roll-off and shadow lift between 0% and 100%.")
        }
    }

    enum Domain {
        case rawLinear, logCodes, sRGB, rec709

        func decode(_ c: Float) -> Float {
            switch self {
            case .rawLinear, .logCodes: return max(0, c)
            case .sRGB: return c <= 0.04045 ? max(0, c) / 12.92 : powf((c + 0.055) / 1.055, 2.4)
            case .rec709: return powf(max(0, c), 2.4)
            }
        }
    }

    /// RAW arrives in extended linear RGB. SDR is decoded to display linear.
    /// Log has no scene-linear transfer function available beyond the user's
    /// cube, so shape its original codes before that cube clips any values.
    /// The video encoder takes linear RGB. PNG encoding takes sRGB.
    func apply(to pixels: inout [Float], domain: Domain) throws {
        if !enabled && domain != .rec709 {
            try validate()
            try Task.checkCancellation()
            return
        }
        try pixels.withUnsafeMutableBufferPointer { try apply(to: $0, domain: domain) }
    }

    func apply(to pixels: UnsafeMutableBufferPointer<Float>, domain: Domain) throws {
        try validate()
        try Task.checkCancellation()
        guard !pixels.isEmpty, pixels.count.isMultiple(of: 4) else {
            throw ContractError.invalid("Expected a complete camera frame.")
        }
        guard enabled || domain == .rec709 else { return }
        let shadowEnd: Float = domain == .logCodes ? 0.42 : 0.18
        let shadowAmount = Float(shadows) / 100
        let width = Float(highlights) / 100 * (domain == .logCodes ? 0.46 : 0.65)
        let knee = 1 - width
        for index in stride(from: 0, to: pixels.count, by: 4) {
            if index.isMultiple(of: 65_536) { try Task.checkCancellation() }
            guard pixels[index].isFinite, pixels[index + 1].isFinite, pixels[index + 2].isFinite,
                  (0...1).contains(pixels[index + 3]) else {
                throw ContractError.invalid("The camera decoder produced invalid pixels.")
            }
            let r = domain.decode(pixels[index])
            let g = domain.decode(pixels[index + 1])
            let b = domain.decode(pixels[index + 2])
            let peak = max(r, g, b)
            guard peak.isFinite else { throw ContractError.invalid("The camera signal is out of range.") }
            // A common scale preserves channel ratios. The curves join the
            // untouched midtones with unit slope and never reverse contrast.
            let gain: Float
            if width > 0 && peak > knee {
                let excess = peak - knee
                gain = (knee + width * (excess / (width + excess))) / peak
            } else if shadowAmount > 0 && peak < shadowEnd {
                let falloff = 1 - peak / shadowEnd
                gain = 1 + shadowAmount * falloff * falloff
            } else {
                gain = 1
            }
            func output(_ value: Float) -> Float {
                let linear = min(1, value * gain)
                guard domain == .sRGB else { return linear }
                return linear <= 0.0031308 ? 12.92 * linear : 1.055 * powf(linear, 1 / 2.4) - 0.055
            }
            pixels[index] = output(r)
            pixels[index + 1] = output(g)
            pixels[index + 2] = output(b)
        }
    }
}
