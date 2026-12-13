import XCTest
@testable import ThemeGradeCore

final class ReferenceAlignmentTests: XCTestCase {
    private func texture(_ width: Int, _ height: Int, seed: UInt64 = 1) -> [Float] {
        var state = seed
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for i in 0..<(width * height) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let value = Float(state >> 40) / 16_777_216
            pixels[i * 4] = value
            pixels[i * 4 + 1] = value * 0.82
            pixels[i * 4 + 2] = value * 0.65
        }
        return pixels
    }

    func testRegistersCroppedGradeAndRejectsUnrelatedOverlay() throws {
        let width = 192, height = 144, rw = 172, rh = 146
        let dx = -13, dy = 11
        let source = texture(width, height)
        var reference = texture(rw, rh, seed: 999)
        for y in 0..<(rh - dy) {
            for x in -dx..<(rw - dx) {
                if (46..<98).contains(x), (46..<98).contains(y) { continue }
                let i = 4 * (y * width + x), j = 4 * ((y + dy) * rw + x + dx)
                reference[j] = 0.70 * source[i]
                reference[j + 1] = 0.9 * source[i + 1] + 0.11
                reference[j + 2] = source[i + 2] + 0.18
            }
        }
        let result = try XCTUnwrap(ReferenceAlignment.estimate(
            source: source, width: width, height: height, reference: reference,
            referenceWidth: rw, referenceHeight: rh
        ))
        XCTAssertEqual(result.offsetX, dx)
        XCTAssertEqual(result.offsetY, dy)
        XCTAssertTrue((0.65...1).contains(result.confidence))
        XCTAssertGreaterThan(result.samples.count, 512)
        XCTAssertGreaterThan(result.validation.count, 128)
        var seen = Set<Int>()
        for (checking, pairs) in [(false, result.samples), (true, result.validation)] {
            for pair in pairs {
                XCTAssertEqual((pair.x / 32 + 2 * (pair.y / 32)) % 5 == 0, checking)
                let i = pair.y * width + pair.x
                XCTAssertTrue(seen.insert(i).inserted)
                XCTAssertFalse((48..<96).contains(pair.x) && (48..<96).contains(pair.y))
                XCTAssertEqual(pair.source.x, Double(source[4 * i]))
                let j = (pair.y + dy) * rw + pair.x + dx
                XCTAssertEqual(pair.target.z, Double(reference[4 * j + 2]))
            }
        }
    }

    func testReducesOnlyLargerFrameAndKeepsValidationOnSmallerGrid() throws {
        let w = 112, h = 96
        let large = texture(2 * w, 2 * h)
        // Independently form a 2 × 2 linear-light box average and add a colour cast.
        var small = [Float](repeating: 1, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                for channel in 0..<3 {
                    let i = 4 * (2 * y * 2 * w + 2 * x) + channel
                    var light = 0.0
                    for index in [i, i + 4, i + 8 * w, i + 8 * w + 4] {
                        let v = Double(large[index])
                        light += (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)) / 4
                    }
                    let encoded = light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055
                    small[(y * w + x) * 4 + channel] = Float(encoded * 0.8 + Double(channel) * 0.05)
                }
            }
        }
        for reverse in [false, true] {
            let result = try XCTUnwrap(ReferenceAlignment.estimate(
                source: reverse ? small : large, width: reverse ? w : w * 2, height: reverse ? h : h * 2,
                reference: reverse ? large : small, referenceWidth: reverse ? w * 2 : w, referenceHeight: reverse ? h * 2 : h
            ))
            XCTAssertEqual(result.analysisWidth, w)
            XCTAssertEqual(result.analysisHeight, h)
            XCTAssertEqual(result.offsetX, 0)
            XCTAssertEqual(result.offsetY, 0)
            for pair in result.validation {
                XCTAssertEqual((pair.x / 32 + 2 * (pair.y / 32)) % 5, 0)
                let reduced = reverse ? pair.target : pair.source
                XCTAssertEqual(reduced.z * 0.8 + 0.1, Double(small[(pair.y * w + pair.x) * 4 + 2]), accuracy: 1e-6)
            }
        }
    }

    func testDeterministicBoundedSamplingSkipsTransparency() throws {
        let width = 608, height = 544
        var pixels = texture(width, height)
        for x in 170..<220 {
            for y in 100..<150 { pixels[(y * width + x) * 4 + 3] = 0.25 }
        }
        func run() throws -> ReferenceAlignment.Result {
            try XCTUnwrap(ReferenceAlignment.estimate(source: pixels, width: width, height: height,
                                                       reference: pixels, referenceWidth: width, referenceHeight: height))
        }
        let first = try run(), second = try run()
        XCTAssertEqual(first.offsetX, 0)
        XCTAssertEqual(first.offsetY, 0)
        XCTAssertEqual(first.confidence, 1, accuracy: 1e-8)
        XCTAssertTrue((190_000...200_000).contains(first.samples.count))
        XCTAssertTrue((47_000...50_000).contains(first.validation.count))
        for (lhs, rhs) in [(first.samples, second.samples), (first.validation, second.validation)] {
            XCTAssertEqual(lhs.count, rhs.count)
            XCTAssertTrue(zip(lhs, rhs).allSatisfy { $0.x == $1.x && $0.y == $1.y })
            XCTAssertTrue(lhs.allSatisfy { pixels[($0.y * width + $0.x) * 4 + 3] == 1 })
        }
    }

    func testDeclinesUnrelatedOrAmbiguousImagesAndOutOfRangeInput() throws {
        let side = 128
        let source = texture(side, side)
        func declines(_ a: [Float], _ b: [Float]) throws {
            XCTAssertNil(try ReferenceAlignment.estimate(source: a, width: side, height: side,
                                                        reference: b, referenceWidth: side, referenceHeight: side))
        }
        try declines(source, texture(side, side, seed: 2))
        let flat = [Float](repeating: 1, count: source.count)
        try declines(flat, flat)
        var repeating = source
        for y in 0..<side {
            for x in 0..<side {
                for c in 0..<3 {
                    repeating[(y * side + x) * 4 + c] = source[((y % 16) * side + x % 16) * 4 + c]
                }
            }
        }
        try declines(repeating, repeating)
        var malformed = source
        malformed[0] = .nan
        try declines(source, malformed)
        try declines([], source)
        XCTAssertNil(try ReferenceAlignment.estimate(source: source, width: .max, height: .max,
                                                     reference: source, referenceWidth: side, referenceHeight: side))
    }

    @MainActor
    func testCancelledAlignmentStopsBeforeReadingInput() async throws {
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try ReferenceAlignment.estimate(source: [], width: 0, height: 0,
                                                   reference: [], referenceWidth: 0, referenceHeight: 0)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
