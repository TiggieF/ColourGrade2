import Foundation
import Testing
@testable import ThemeGradeCore

/// N27-T03: the colour-blind view keeps greys and hides a red and green that differ a lot.
struct ColourVisionTests {
    private func lab(_ rgb: [UInt8]) -> SIMD3<Double> {
        let l = rgb.map { value -> Double in
            let c = Double(value) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let x = (0.4124 * l[0] + 0.3576 * l[1] + 0.1805 * l[2]) / 0.95047
        let y = 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        let z = (0.0193 * l[0] + 0.1192 * l[1] + 0.9505 * l[2]) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16 / 116 }
        return [116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z))]
    }

    private func distance(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let d = lab(a) - lab(b)
        return (d * d).sum().squareRoot()
    }

    private func seen(_ rgb: [UInt8], _ vision: ColourVision) -> [UInt8] {
        var pixels = rgb + [255]
        vision.simulate(&pixels)
        return Array(pixels.prefix(3))
    }

    @Test func greysStayGrey() {
        for vision in ColourVision.allCases {
            for value in stride(from: 0, through: 255, by: 5) {
                let grey = UInt8(value)
                let out = seen([grey, grey, grey], vision)
                #expect(out.allSatisfy { abs(Int($0) - value) <= 1 }, "\(vision) \(value) → \(out)")
            }
        }
    }

    @Test func redAndGreenLookAlikeWithoutGreen() {
        let red: [UInt8] = [204, 51, 51], green: [UInt8] = [102, 153, 51]
        let normal = distance(red, green)
        let deutan = distance(seen(red, .deuteranopia), seen(green, .deuteranopia))
        let protan = distance(seen(red, .protanopia), seen(green, .protanopia))
        print("N27-T03 red and green: ΔE76 \(normal) normally, \(deutan) for deuteranopia, \(protan) for protanopia")
        #expect(normal >= 30)
        #expect(deutan <= 10)
        // Blue-blind people still tell these apart.
        #expect(distance(seen(red, .tritanopia), seen(green, .tritanopia)) > 30)
        var alpha: [UInt8] = [10, 20, 30, 77]
        ColourVision.deuteranopia.simulate(&alpha)
        #expect(alpha[3] == 77)
        var same: [UInt8] = [10, 20, 30, 77]
        ColourVision.typical.simulate(&same)
        #expect(same == [10, 20, 30, 77])
    }
}
