import Foundation

/// How the picture looks to people with the three common kinds of colour blindness (N27).
///
/// The matrices are Machado, Oliveira and Fernandes (2009) at full strength, applied to linear sRGB. Each row adds up to
/// one, so greys stay grey. It changes only what the viewer shows: exports, scopes and analyses never see it.
public enum ColourVision: String, CaseIterable, Identifiable, Sendable {
    case typical, protanopia, deuteranopia, tritanopia

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .typical: "Off"
        case .protanopia: "Protanopia (red-blind)"
        case .deuteranopia: "Deuteranopia (green-blind)"
        case .tritanopia: "Tritanopia (blue-blind)"
        }
    }

    /// Row-major, from linear red, green and blue.
    public var matrix: [Double]? {
        switch self {
        case .typical: nil
        case .protanopia: [0.152286, 1.052583, -0.204868, 0.114503, 0.786281, 0.099216, -0.003882, -0.048116, 1.051998]
        case .deuteranopia: [0.367322, 0.860646, -0.227968, 0.280085, 0.672501, 0.047413, -0.011820, 0.042940, 0.968881]
        case .tritanopia: [1.255528, -0.076749, -0.178779, -0.078411, 0.930809, 0.147602, 0.004733, 0.691367, 0.303900]
        }
    }

    private static let linear: [Float] = (0..<256).map { value in
        let c = Float(value) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// Linear light in 4,096 steps back to 8-bit sRGB.
    private static let encoded: [UInt8] = (0...4095).map { step in
        let l = Float(step) / 4095
        let c = l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055
        return UInt8(max(0, min(255, (c * 255).rounded())))
    }

    /// Changes 8-bit sRGB pixels with four bytes each, in place. Alpha and the byte order of the other three stay as
    /// they are only if red, green and blue come first.
    public func simulate(_ pixels: inout [UInt8]) {
        guard let m = matrix?.map(Float.init) else { return }
        let linear = Self.linear, encoded = Self.encoded
        pixels.withUnsafeMutableBufferPointer { buffer in
            var index = 0
            while index + 3 < buffer.count {
                let r = linear[Int(buffer[index])], g = linear[Int(buffer[index + 1])], b = linear[Int(buffer[index + 2])]
                func out(_ row: Int) -> UInt8 {
                    let value = m[row * 3] * r + m[row * 3 + 1] * g + m[row * 3 + 2] * b
                    return encoded[Int((max(0, min(1, value)) * 4095).rounded())]
                }
                buffer[index] = out(0)
                buffer[index + 1] = out(1)
                buffer[index + 2] = out(2)
                index += 4
            }
        }
    }
}
