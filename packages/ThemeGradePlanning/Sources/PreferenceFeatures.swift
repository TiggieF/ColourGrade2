import Foundation
import ThemeGradeContracts

/// Native extraction for one oriented still proxy and its pre-final-clamp render.
public enum PreferenceFeatures {
    public static let schemaVersion = "tg-pref-features-1"

    public struct SourceContext: Sendable {
        public let meanLuminance: Double
        fileprivate let luminanceSpread: Double
        fileprivate let redMinusBlue: Double
        fileprivate let pixelCount: Int
    }

    public static func sourceContext(encodedRGBA: [Float], profile: ColorProfile) throws -> SourceContext {
        let source = try statistics(encodedRGBA, inputProfile: profile, outputProfile: .sRGB)
        return SourceContext(meanLuminance: source[0], luminanceSpread: source[3] - source[1],
                             redMinusBlue: source[5], pixelCount: encodedRGBA.count / 4)
    }

    public static func extract(renderedRGBA: [Float], source: SourceContext,
                               outputProfile: ColorProfile) throws -> [Double] {
        guard renderedRGBA.count == source.pixelCount * 4 else {
            throw ContractError.invalid("The rendered comparison sample must match the frozen proxy geometry.")
        }
        let outcome = try statistics(renderedRGBA, inputProfile: nil, outputProfile: outputProfile)
        let context = [1, source.meanLuminance, source.luminanceSpread, source.redMinusBlue]
        return context.flatMap { scale in outcome.map { scale * $0 } }
    }

    private static func statistics(_ rgba: [Float], inputProfile: ColorProfile?,
                                   outputProfile: ColorProfile) throws -> [Double] {
        guard !rgba.isEmpty, rgba.count.isMultiple(of: 4) else {
            throw ContractError.invalid("A comparison sample requires complete RGBA pixels.")
        }
        func linear(_ sample: Double) -> Double {
            let bounded = min(1, max(0, sample))
            switch inputProfile {
            case .sRGB: return bounded <= 0.04045 ? bounded / 12.92 : pow((bounded + 0.055) / 1.055, 2.4)
            case .rec709: return pow(bounded, 2.4)
            case nil: return bounded
            }
        }
        func encode(_ sample: Double) -> Double {
            switch outputProfile {
            case .sRGB: return sample <= 0.0031308 ? 12.92 * sample : 1.055 * pow(sample, 1 / 2.4) - 0.055
            case .rec709: return pow(sample, 1 / 2.4)
            }
        }
        var luminance: [Double] = []
        luminance.reserveCapacity(rgba.count / 4)
        var sumY = 0.0, sumSaturation = 0.0, sumRedBlue = 0.0, sumGreen = 0.0
        var clipped = 0
        for pixel in stride(from: 0, to: rgba.count, by: 4) {
            let red = Double(rgba[pixel]), green = Double(rgba[pixel + 1]), blue = Double(rgba[pixel + 2])
            let alpha = rgba[pixel + 3]
            guard red.isFinite, green.isFinite, blue.isFinite, (0...1).contains(alpha) else {
                throw ContractError.invalid("Comparison samples must contain finite RGB and valid alpha.")
            }
            if min(red, green, blue) < 0 || max(red, green, blue) > 1 { clipped += 1 }
            let transparentSource = inputProfile != nil && alpha == 0
            let r = linear(transparentSource ? 0 : red)
            let g = linear(transparentSource ? 0 : green)
            let b = linear(transparentSource ? 0 : blue)
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            luminance.append(y)
            sumY += y
            let encodedR = encode(r), encodedG = encode(g), encodedB = encode(b)
            let high = max(encodedR, encodedG, encodedB)
            if high > 0 { sumSaturation += (high - min(encodedR, encodedG, encodedB)) / high }
            sumRedBlue += encodedR - encodedB
            sumGreen += encodedG - (encodedR + encodedB) / 2
        }
        luminance.sort()
        let count = Double(luminance.count)
        func quantile(_ rank: Double) -> Double { luminance[Int(ceil(rank * count)) - 1] }
        return [sumY / count, quantile(0.05), quantile(0.5), quantile(0.95),
                sumSaturation / count, sumRedBlue / count, sumGreen / count, Double(clipped) / count]
    }
}
