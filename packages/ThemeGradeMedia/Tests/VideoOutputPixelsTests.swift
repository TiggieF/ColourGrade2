import CoreVideo
import Foundation
import XCTest
import ThemeGradeMedia

final class VideoOutputPixelsTests: XCTestCase {
    func testUnscaledProResPackingMatchesScalarCodesAcrossBatches() throws {
        let width = 136
        let height = 267
        var state: UInt32 = 1
        func component() -> Float {
            state = 1_664_525 &* state &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24) * 1.2 - 0.1
        }
        var pixels = [Float]()
        pixels.reserveCapacity(width * height * 4)
        for _ in 0..<(width * height) {
            pixels.append(contentsOf: [component(), component(), component(), 1])
        }
        // Exercise repeat hits and collisions with different output codes
        // alongside high-entropy pixels in the remaining rows.
        let collidingGray: [Float] = [Float(bitPattern: 0x3f000000), Float(bitPattern: 0x3e8000b5)]
        for row in 0..<35 {
            for column in 0..<width {
                let index = (row * width + column) * 4
                let gray = collidingGray[(column / 6 + row) % 2]
                pixels[index] = gray
                pixels[index + 1] = gray
                pixels[index + 2] = gray
            }
        }
        pixels.replaceSubrange(0..<8, with: [0, 0, 0, 1, 1, 1, 1, 1])
        let geometry = try VideoOutputGeometry(sourceWidth: width, sourceHeight: height, review: false)
        let packed = try VideoOutputPixels.pack(pixels, sourceWidth: width, sourceHeight: height, geometry: geometry,
                                               format: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(packed, .readOnly), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(packed, .readOnly) }
        let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(packed, 0))
        let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(packed, 1))
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(packed, 0)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(packed, 1)

        func scalar(at index: Int) -> (y: Double, cb: Double, cr: Double) {
            let red = pow(Double(max(0, min(1, pixels[index]))), 1.0 / 2.4)
            let green = pow(Double(max(0, min(1, pixels[index + 1]))), 1.0 / 2.4)
            let blue = pow(Double(max(0, min(1, pixels[index + 2]))), 1.0 / 2.4)
            let y = red * 0.2126 + green * 0.7152 + blue * 0.0722
            return (y, (blue - y) / 1.8556, (red - y) / 1.5748)
        }

        func read(_ plane: UnsafeMutableRawPointer, stride: Int, x: Int, y: Int) -> UInt16 {
            plane.load(fromByteOffset: y * stride + x * 2, as: UInt16.self)
        }

        for row in 0..<height {
            for column in stride(from: 0, to: width, by: 2) {
                let left = scalar(at: (row * width + column) * 4)
                let right = scalar(at: (row * width + column + 1) * 4)
                let expected = [
                    UInt16((64 + 876 * left.y).rounded()) << 6,
                    UInt16((64 + 876 * right.y).rounded()) << 6,
                    UInt16((512 + 448 * (left.cb + right.cb)).rounded()) << 6,
                    UInt16((512 + 448 * (left.cr + right.cr)).rounded()) << 6
                ]
                let actual = [
                    read(luma, stride: lumaStride, x: column, y: row),
                    read(luma, stride: lumaStride, x: column + 1, y: row),
                    read(chroma, stride: chromaStride, x: column, y: row),
                    read(chroma, stride: chromaStride, x: column + 1, y: row)
                ]
                if actual != expected {
                    XCTFail("Unexpected ProRes plane codes at row \(row) and column \(column): \(actual) vs \(expected)")
                    return
                }
            }
        }
    }
}
