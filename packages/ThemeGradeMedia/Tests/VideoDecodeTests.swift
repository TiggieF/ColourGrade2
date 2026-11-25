import CoreVideo
import XCTest
@testable import ThemeGradeMedia

final class VideoDecodeTests: XCTestCase {
    func testAsymmetricFrameRespectsAllOrientationsIncludingMirrors() throws {
        let buffer = try makeBuffer(width: 4, height: 2, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
            pixels in
            let rows: [[UInt8]] = [[16, 32, 64, 96], [128, 160, 192, 235]]
            let yPlane = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 0))
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
            for row in rows.indices {
                for column in rows[row].indices {
                    yPlane.storeBytes(of: rows[row][column], toByteOffset: row * stride + column, as: UInt8.self)
                }
            }
            let uvPlane = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 1))
            uvPlane.initializeMemory(as: UInt8.self, repeating: 128, count: 4)
        }
        let orientations = [
            [16, 32, 64, 96, 128, 160, 192, 235],
            [96, 64, 32, 16, 235, 192, 160, 128],
            [235, 192, 160, 128, 96, 64, 32, 16],
            [128, 160, 192, 235, 16, 32, 64, 96],
            [16, 128, 32, 160, 64, 192, 96, 235],
            [128, 16, 160, 32, 192, 64, 235, 96],
            [235, 96, 192, 64, 160, 32, 128, 16],
            [96, 235, 64, 192, 32, 160, 16, 128],
        ]
        for (index, codes) in orientations.enumerated() {
            let actual = try VideoMedia.decode(buffer, orientation: index + 1)
            let expected = codes.flatMap { code -> [Float] in
                let gray = Float(Double(code - 16) / 219)
                return [gray, gray, gray, 1]
            }
            XCTAssertEqual(actual, expected, "Orientation \(index + 1)")
        }
    }

    func testTenBitNeutralRampPreservesAllCodesBeforeRendering() throws {
        let buffer = try makeBuffer(width: 1024, height: 1, format: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange) {
            pixels in
            let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 0)).assumingMemoryBound(to: UInt16.self)
            let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 1)).assumingMemoryBound(to: UInt16.self)
            for index in 0..<1024 {
                luma[index] = UInt16(index) << 6
                chroma[index] = 512 << 6
            }
        }
        let rgba = try VideoMedia.decode(buffer)
        let actual = stride(from: 0, to: rgba.count, by: 4).map { rgba[$0] }
        XCTAssertEqual(Set(actual).count, 1024)
        XCTAssertEqual(actual, (0..<1024).map { Float(Double($0 - 64) / 876) })
    }

    private func makeBuffer(width: Int, height: Int, format: OSType,
                            fill: (CVPixelBuffer) throws -> Void) throws -> CVPixelBuffer {
        var storage: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, nil, &storage), kCVReturnSuccess)
        let buffer = try XCTUnwrap(storage)
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw VideoMediaError.read("The test fixture planes could not be locked.")
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        try fill(buffer)
        return buffer
    }
}
