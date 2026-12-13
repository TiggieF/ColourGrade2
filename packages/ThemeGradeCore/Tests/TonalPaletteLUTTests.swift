import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCore

final class TonalPaletteLUTTests: XCTestCase {
    // One layout has a horizontal gradient, the other vertically separated
    // stripes in a different order. There is no registered pair of pixels.
    private func chart(_ transform: (Float) -> [Float], permuted: Bool = false) -> [Float] {
        var pixels: [Float] = []
        for row in 0..<32 {
            for column in 0..<64 {
                let rank = permuted ? ((row * 2 + column / 32) * 37) % 64 : column
                pixels += transform((Float(rank) + 0.5) / 64) + [1]
            }
        }
        return pixels
    }

    private func fit(_ a: [Float], _ b: [Float]) throws -> Data? {
        try TonalPaletteLUT.fit(source: a, width: 64, height: 32, reference: b,
                                referenceWidth: 32, referenceHeight: 64)
    }

    private func splitTone(_ x: Float) -> [Float] {
        let y = 0.5 + (x - 0.5) * 1.16
        let warmth = 0.10 * (1 - 2 * x)
        return [y + warmth, y, y - warmth].map { min(1, max(0, $0)) }
    }

    func testIndependentLayoutsTransferContrastAndOppositeCasts() throws {
        let source = chart { [$0, $0, $0] }
        let target = chart(splitTone, permuted: true)
        let data = try XCTUnwrap(fit(source, target))
        XCTAssertEqual(try CubeLUT.parse(data, inputProfile: .sRGB, outputProfile: .sRGB).size, 33)
        let cube = try CubeTable.parse(data)
        var last = -1.0
        for step in 0...256 {
            let x = Float(step) / 256
            let value = cube.trilinear([x, x, x][...])
            let y = value[0] * 0.2126 + value[1] * 0.7152 + value[2] * 0.0722
            XCTAssertGreaterThan(y, last, "Grey scale folded or flattened at step \(step)")
            last = y
            switch step {
            case 0, 256: XCTAssertEqual(value, [Double(x), Double(x), Double(x)])
            case 64:
                XCTAssertLessThan(y, 0.235)
                XCTAssertGreaterThan(value[0] - value[2], 0.07)
            case 192:
                XCTAssertGreaterThan(y, 0.765)
                XCTAssertGreaterThan(value[2] - value[0], 0.07)
            default: break
            }
        }
        XCTAssertEqual(try fit(source, chart(splitTone)), data, "Spatial permutations changed a statistical fit.")
    }

    func testDifferentSceneOccupancyAndSparseGraphic() throws {
        // The source is a dark neutral landscape. The reference has a bright
        // cool background, warmer foreground and a sparse magenta graphic.
        let source = chart { x in
            let value = 0.08 + 0.85 * x * x
            return [value, value, value]
        }
        var target = chart({ x in
            let value = 0.14 + 0.68 * x.squareRoot()
            return x < 0.30 ? [value + 0.08, value, value - 0.03] : [value - 0.09, value, value + 0.04]
        }, permuted: true)
        for i in stride(from: 0, to: target.count, by: 4 * 97) {
            target[i] = 1
            target[i + 1] = 0
            target[i + 2] = 1
        }
        let data = try XCTUnwrap(fit(source, target))
        let cube = try CubeTable.parse(data)
        let shadows = cube.trilinear([0.1, 0.1, 0.1][...])
        let high = cube.trilinear([0.75, 0.75, 0.75][...])
        XCTAssertGreaterThan(shadows[0] - shadows[2], 0.05)
        XCTAssertGreaterThan(high[2] - high[0], 0.07)
        let mid = cube.trilinear([0.4, 0.4, 0.4][...])
        let brightness = mid[0] * 0.2126 + mid[1] * 0.7152 + mid[2] * 0.0722
        XCTAssertGreaterThan(brightness, 0.50)
        XCTAssertLessThanOrEqual(brightness, 0.61001)
    }

    func testUnchangedPaletteDoesNotTintOrCompressExistingColours() throws {
        let colour: (Float) -> [Float] = { [$0, 0.8 * $0, 0.1 + 0.9 * $0] }
        let cube = try CubeTable.parse(XCTUnwrap(fit(chart(colour), chart(colour, permuted: true))))
        for sample: [Float] in [[0, 0, 1], [0.02, 0.03, 0.01], [0.77, 0.32, 0.52], [1, 0.95, 0.73]] {
            let replay = cube.trilinear(sample[...])
            for c in 0..<3 { XCTAssertEqual(replay[c], Double(sample[c]), accuracy: 0.00001) }
        }
    }

    func testExcludesTransparentRGBAndRejectsInsufficientEvidence() throws {
        let source = chart { [$0, $0, $0] }
        var target = chart(splitTone)
        for i in stride(from: 0, to: target.count, by: 16) { target[i + 3] = 0 }
        var changed = target
        for i in stride(from: 0, to: target.count, by: 16) {
            changed[i] = 1
            changed[i + 1] = 0
            changed[i + 2] = 1
        }
        let valid = try XCTUnwrap(fit(source, target))
        XCTAssertEqual(try fit(source, changed), valid)
        XCTAssertNil(try fit(source, .init(repeating: 0, count: target.count)))
        XCTAssertNil(try fit(chart { _ in [0.12, 0.33, 0.8] }, source))
        XCTAssertNil(try fit(source, chart { [$0 * 0.01, $0 * 0.01, $0 * 0.01] }))
        XCTAssertNil(try fit(source, chart { $0 > 0.5 ? [1, 1, 1] : [0, 0, 0] }))
    }

    func testInvalidDomainsAndDimensionsThrow() throws {
        let source = chart { [$0, $0, $0] }
        XCTAssertThrowsError(try fit(source, []))
        XCTAssertThrowsError(try TonalPaletteLUT.fit(source: [], width: Int.max, height: Int.max,
                                                   reference: source, referenceWidth: 64, referenceHeight: 32))
        var bad = source
        for invalid: Float in [.nan, .infinity, -0.1, 1.1] {
            bad[bad.count - 2] = invalid
            XCTAssertThrowsError(try fit(bad, source))
        }
    }

    @MainActor
    func testCancellationPropagates() async throws {
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try TonalPaletteLUT.fit(source: [], width: 0, height: 0, reference: [], referenceWidth: 0, referenceHeight: 0)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled task returned a palette.")
        } catch is CancellationError {}
    }
}
