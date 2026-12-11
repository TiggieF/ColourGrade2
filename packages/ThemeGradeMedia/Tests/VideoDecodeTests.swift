import CoreVideo
import XCTest
@testable import ThemeGradeMedia

final class VideoDecodeTests: XCTestCase {
    private typealias YCbCr8 = (y: UInt8, cb: UInt8, cr: UInt8)
    private let barWidth = 6

    func testLimitedRangeNeutralEndpointsBeforeEncoding() throws {
        let buffer = try makeBars([(16, 128, 128), (235, 128, 128)],
                                  format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let actual = try VideoMedia.decode(buffer)
        let black: [Float] = [0, 0, 0, 1]
        let white: [Float] = [1, 1, 1, 1]
        let row = Array(repeating: black, count: barWidth).flatMap { $0 }
            + Array(repeating: white, count: barWidth).flatMap { $0 }
        XCTAssertEqual(actual, row + row)
    }

    func testPairedSDRBarsMatchWithinEightBitQuantizationBeforeEncoding() throws {
        // Independent BT.709 RGB' targets and their nearest 8-bit codes. To derive the
        // literals, form Y' = 0.2126R' + 0.7152G' + 0.0722B', Cb = (B' - Y') / 1.8556
        // and Cr = (R' - Y') / 1.5748. Apply each range's scale and offset, then round.
        let bars: [(name: String, rgb: [Double], full: YCbCr8, limited: YCbCr8)] = [
            ("25% grey", [0.25, 0.25, 0.25], (64, 128, 128), (71, 128, 128)),
            ("50% grey", [0.50, 0.50, 0.50], (128, 128, 128), (126, 128, 128)),
            ("75% grey", [0.75, 0.75, 0.75], (191, 128, 128), (180, 128, 128)),
            ("red",     [0.75, 0.25, 0.25], (91, 113, 192), (94, 115, 184)),
            ("green",   [0.25, 0.75, 0.25], (155, 79, 70), (149, 85, 77)),
            ("blue",    [0.25, 0.25, 0.75], (73, 192, 122), (79, 184, 123)),
            ("yellow",  [0.75, 0.75, 0.25], (182, 64, 134), (172, 72, 133)),
            ("cyan",    [0.25, 0.75, 0.75], (164, 143, 64), (157, 141, 72)),
            ("magenta", [0.75, 0.25, 0.75], (100, 177, 186), (102, 171, 179)),
        ]
        let full = try VideoMedia.decode(makeBars(bars.map { $0.full },
                                                 format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange))
        let limited = try VideoMedia.decode(makeBars(bars.map { $0.limited },
                                                    format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))
        let width = bars.count * barWidth
        XCTAssertEqual(full.count, width * 2 * 4)
        XCTAssertEqual(limited.count, width * 2 * 4)
        guard full.count == width * 2 * 4, limited.count == width * 2 * 4 else { return }

        // A nearest code contributes at most half a Y' LSB and half a Cb/Cr LSB.
        // Use the spec's BT.709 absolute chroma coefficient sums to bound their RGB'
        // contribution, plus one Float ulp per conversion for output rounding.
        let chromaWeights = [1.5748, 0.1873242729306488 + 0.4681242729306488, 1.8556]
        let floatAllowance = Double(Float(1).ulp)
        var maximumFullError = 0.0
        var maximumLimitedError = 0.0
        var maximumPairError = 0.0
        for (index, bar) in bars.enumerated() {
            for y in 0..<2 {
                // Interior pixels share the same chroma on both sides of the interpolant.
                for x in 2..<(barWidth - 2) {
                    let offset = (y * width + index * barWidth + x) * 4
                    for (channel, chromaWeight) in chromaWeights.enumerated() {
                        let fullBound = 0.5 / 255 + 0.5 * chromaWeight / 255 + floatAllowance
                        let limitedBound = 0.5 / 219 + 0.5 * chromaWeight / 224 + floatAllowance
                        let fullValue = Double(full[offset + channel])
                        let limitedValue = Double(limited[offset + channel])
                        let context = "\(bar.name), interior (\(x), \(y)), RGB channel \(channel)"
                        XCTAssertEqual(fullValue, bar.rgb[channel], accuracy: fullBound, "Full: \(context)")
                        XCTAssertEqual(limitedValue, bar.rgb[channel], accuracy: limitedBound, "Limited: \(context)")
                        XCTAssertEqual(fullValue, limitedValue, accuracy: fullBound + limitedBound, "Pair: \(context)")
                        maximumFullError = max(maximumFullError, abs(fullValue - bar.rgb[channel]))
                        maximumLimitedError = max(maximumLimitedError, abs(limitedValue - bar.rgb[channel]))
                        maximumPairError = max(maximumPairError, abs(fullValue - limitedValue))
                    }
                }
            }
        }
        print("BT.709 bar RGB' peak errors (full-to-target, limited-to-target, paired): "
              + "\(maximumFullError), \(maximumLimitedError), \(maximumPairError)")
    }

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

    func testLargeRotatedTenBitFrameMatchesTheScalarChromaOracle() throws {
        let width = 274
        let height = 42
        func luma(_ x: Int, _ y: Int) -> Int { (37 * x + 53 * y) % 1024 }
        func chroma(_ x: Int, _ y: Int, _ channel: Int) -> Int {
            (61 * x + 101 * y + 113 * channel) % 1024
        }
        let buffer = try makeBuffer(width: width, height: height,
                                    format: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) { pixels in
            let yPlane = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 0))
            let uvPlane = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 1))
            let yStride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
            let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 1)
            for y in 0..<height {
                for x in 0..<width {
                    yPlane.storeBytes(of: UInt16(luma(x, y)) << 6, toByteOffset: y * yStride + x * 2, as: UInt16.self)
                }
            }
            for y in 0..<(height / 2) {
                for x in 0..<(width / 2) {
                    let offset = y * uvStride + x * 4
                    uvPlane.storeBytes(of: UInt16(chroma(x, y, 0)) << 6, toByteOffset: offset, as: UInt16.self)
                    uvPlane.storeBytes(of: UInt16(chroma(x, y, 1)) << 6, toByteOffset: offset + 2, as: UInt16.self)
                }
            }
            CVBufferSetAttachment(pixels, kCVImageBufferChromaLocationTopFieldKey,
                                  kCVImageBufferChromaLocation_Center, .shouldPropagate)
        }
        let decoded = try VideoMedia.decode(buffer, orientation: 8)
        XCTAssertEqual(decoded.count, width * height * 4)
        guard decoded.count == width * height * 4 else { return }
        func expectedChroma(_ x: Int, _ y: Int, _ channel: Int) -> Double {
            let u = min(Double(width / 2 - 1), max(0, (Double(x) - 0.5) / 2))
            let v = min(Double(height / 2 - 1), max(0, (Double(y) - 0.5) / 2))
            let left = Int(u), right = Int(ceil(u))
            let top = Int(v), bottom = Int(ceil(v))
            let fx = u - Double(left), fy = v - Double(top)
            let rows = Double(chroma(left, top, channel)) * (1 - fx) + Double(chroma(right, top, channel)) * fx
            let next = Double(chroma(left, bottom, channel)) * (1 - fx) + Double(chroma(right, bottom, channel)) * fx
            return (rows * (1 - fy) + next * fy - 512) / 896
        }
        for row in 0..<width {
            for column in 0..<height {
                let x = width - 1 - row, y = column
                let yp = Double(luma(x, y) - 64) / 876
                let cb = expectedChroma(x, y, 0), cr = expectedChroma(x, y, 1)
                let expected = SIMD4(Float(yp + 1.5748 * cr),
                                     Float(yp - 0.1873242729306488 * cb - 0.4681242729306488 * cr),
                                     Float(yp + 1.8556 * cb), 1)
                let i = (row * height + column) * 4
                let actual = SIMD4(decoded[i], decoded[i + 1], decoded[i + 2], decoded[i + 3])
                guard actual == expected else {
                    XCTFail("Unexpected rotated pixel at (\(column), \(row)): \(actual), expected \(expected)")
                    return
                }
            }
        }
    }

    private func makeBars(_ bars: [YCbCr8], format: OSType) throws -> CVPixelBuffer {
        try makeBuffer(width: bars.count * barWidth, height: 2, format: format) { buffer in
            let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
            let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
            for (index, bar) in bars.enumerated() {
                let start = index * barWidth
                for row in 0..<2 {
                    for column in start..<(start + barWidth) {
                        luma.storeBytes(of: bar.y, toByteOffset: row * lumaStride + column, as: UInt8.self)
                    }
                }
                for column in stride(from: start, to: start + barWidth, by: 2) {
                    chroma.storeBytes(of: bar.cb, toByteOffset: column, as: UInt8.self)
                    chroma.storeBytes(of: bar.cr, toByteOffset: column + 1, as: UInt8.self)
                }
            }
        }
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
