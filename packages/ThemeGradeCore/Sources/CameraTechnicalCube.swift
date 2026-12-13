import Foundation
import ThemeGradeContracts

/// A camera conversion operates on the original normalised code values, before any
/// working-space conversion. This type cannot be stored as a creative recipe LUT.
public struct CameraTechnicalCube: Sendable {
    private let edge: Int
    private let vertices: [SIMD4<Float>]

    public init(_ data: Data) throws {
        let table = try CubeTable.parse(data)
        edge = table.size
        vertices = stride(from: 0, to: table.vertices.count, by: 3).map {
            SIMD4(table.vertices[$0], table.vertices[$0 + 1], table.vertices[$0 + 2], 1)
        }
    }

    /// The technical LUT must target sRGB encoded values for stills or Rec.709
    /// display values for movies. VideoOutputPixels packs linear values using 2.4.
    public func convert(_ encoded: [Float], forVideo: Bool) throws -> [Float] {
        guard !encoded.isEmpty, encoded.count.isMultiple(of: 4) else {
            throw ContractError.invalid("Expected a complete camera frame.")
        }
        let last = edge - 1
        var result = [Float](repeating: 1, count: encoded.count)
        for start in stride(from: 0, to: encoded.count, by: 4) {
            if start.isMultiple(of: 65_536) { try Task.checkCancellation() }
            guard encoded[start + 3] == 1,
                  encoded[start].isFinite, encoded[start + 1].isFinite, encoded[start + 2].isFinite else {
                throw ContractError.unsupported("Use opaque finite RGB code values for a camera conversion.")
            }
            let r = min(1, max(0, encoded[start])) * Float(last)
            let g = min(1, max(0, encoded[start + 1])) * Float(last)
            let b = min(1, max(0, encoded[start + 2])) * Float(last)
            let x = min(last - 1, Int(r)), y = min(last - 1, Int(g)), z = min(last - 1, Int(b))
            let offset = (z * edge + y) * edge + x
            func row(_ i: Int) -> SIMD4<Float> {
                vertices[i] + (vertices[i + 1] - vertices[i]) * (r - Float(x))
            }
            func plane(_ i: Int) -> SIMD4<Float> {
                let low = row(i)
                return low + (row(i + edge) - low) * (g - Float(y))
            }
            let low = plane(offset)
            let rgb = low + (plane(offset + edge * edge) - low) * (b - Float(z))
            for channel in 0..<3 {
                let value = max(0, min(1, rgb[channel]))
                result[start + channel] = forVideo ? powf(value, 2.4) : value
            }
        }
        return result
    }
}
