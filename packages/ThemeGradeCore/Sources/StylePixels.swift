import Foundation
import simd

public enum StyleLearningError: LocalizedError, Equatable {
    case unusable(String)
    public var errorDescription: String? { if case .unusable(let reason) = self { reason } else { nil } }
}

/// Encoded-sRGB pixels for finding and learning a style. Pixels that are not opaque are ignored.
struct StylePixels {
    typealias RGB = SIMD3<Double>
    static let luma = RGB(0.2126, 0.7152, 0.0722)

    let width: Int, height: Int
    var colours: [RGB]
    var opaque: [Bool]

    init(_ rgba: [Float], width: Int, height: Int) throws {
        guard width >= 16, height >= 16, width <= 16384, height <= 16384, rgba.count == width * height * 4 else {
            throw StyleLearningError.unusable("The picture is too small to learn from.")
        }
        self.init(width: width, height: height)
        for i in colours.indices {
            if i.isMultiple(of: 65536) { try Task.checkCancellation() }
            let value = RGB(Double(rgba[4 * i]), Double(rgba[4 * i + 1]), Double(rgba[4 * i + 2]))
            guard value.x.isFinite, value.y.isFinite, value.z.isFinite else {
                throw StyleLearningError.unusable("The picture contains unreadable colours.")
            }
            colours[i] = simd_clamp(value, RGB(repeating: 0), RGB(repeating: 1))
            opaque[i] = rgba[4 * i + 3] >= 0.999
        }
    }

    private init(width: Int, height: Int) {
        self.width = width
        self.height = height
        colours = Array(repeating: .zero, count: width * height)
        opaque = Array(repeating: false, count: width * height)
    }

    /// Swaps rows and columns, so a horizontal line can be handled as a vertical one.
    func transposed() -> StylePixels {
        var out = StylePixels(width: height, height: width)
        for y in 0..<height {
            for x in 0..<width {
                out.colours[x * height + y] = colours[y * width + x]
                out.opaque[x * height + y] = opaque[y * width + x]
            }
        }
        return out
    }

    /// Area average in encoded values, never larger than the original.
    func reduced(longEdge: Int) throws -> StylePixels {
        let scale = Double(longEdge) / Double(max(width, height))
        guard scale < 1 else { return self }
        let w = max(1, Int((Double(width) * scale).rounded())), h = max(1, Int((Double(height) * scale).rounded()))
        let columns = Self.spans(width, w), rows = Self.spans(height, h)
        var out = StylePixels(width: w, height: h)
        for y in 0..<h {
            try Task.checkCancellation()
            for x in 0..<w {
                var sum = RGB.zero, mass = 0.0, solid = true
                for (sy, wy) in rows[y] {
                    for (sx, wx) in columns[x] {
                        let i = sy * width + sx
                        solid = solid && opaque[i]
                        sum += colours[i] * (wx * wy)
                        mass += wx * wy
                    }
                }
                out.colours[y * w + x] = sum / mass
                out.opaque[y * w + x] = solid
            }
        }
        return out
    }

    private static func spans(_ size: Int, _ count: Int) -> [[(Int, Double)]] {
        let step = Double(size) / Double(count)
        return (0..<count).map { n in
            let low = Double(n) * step, high = Double(n + 1) * step
            return (Int(low)..<min(size, Int(high.rounded(.up)))).compactMap { i in
                let share = min(high, Double(i + 1)) - max(low, Double(i))
                return share > 1e-9 ? (i, share) : nil
            }
        }
    }

    static func linear(_ rgb: RGB) -> RGB {
        func f(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return RGB(f(rgb.x), f(rgb.y), f(rgb.z))
    }

    static func encoded(_ rgb: RGB) -> RGB {
        func f(_ v: Double) -> Double { v <= 0.0031308 ? max(0, v) * 12.92 : min(1, 1.055 * pow(v, 1 / 2.4) - 0.055) }
        return RGB(f(rgb.x), f(rgb.y), f(rgb.z))
    }
}
