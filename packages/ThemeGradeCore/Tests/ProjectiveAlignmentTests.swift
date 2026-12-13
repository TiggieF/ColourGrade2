import XCTest
import simd
@testable import ThemeGradeCore

final class ProjectiveAlignmentTests: XCTestCase {
    private let width = 320, height = 240
    private typealias Point = SIMD2<Double>
    private typealias Matrix = simd_double3x3

    private func texture(seed: UInt64 = 77) -> [Double] {
        var state = seed
        var pixels = [Double](repeating: 0, count: width * height)
        for i in pixels.indices {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            pixels[i] = Double(state >> 40) / 16_777_216
        }
        for _ in 0..<3 {
            var blurred = pixels
            for i in width..<(pixels.count - width) {
                let adjacent = pixels[i - width] + pixels[i + width] + pixels[i + 1] + pixels[i - 1]
                blurred[i] = (pixels[i] * 4 + adjacent) / 8
            }
            pixels = blurred
        }
        return pixels
    }

    /// Map reference pixels to source positions. Tests measure the round trip at
    /// independent interior landmarks and never use the fitter to generate a target.
    private func mapping(_ angle: Double, _ shift: Point, _ tilt: Point) -> Matrix {
        let c = cos(angle), s = sin(angle)
        let centre = Matrix(rows: [SIMD3(1, 0, Double(width) / 2), SIMD3(0, 1, Double(height) / 2), SIMD3(0, 0, 1)])
        let warp = Matrix(rows: [SIMD3(c, -s, shift.x), SIMD3(s, c, shift.y), SIMD3(tilt.x, tilt.y, 1)])
        return centre * warp * centre.inverse
    }

    private func render(_ raw: [Double], mapping: Matrix? = nil) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * height * 4)
        for i in raw.indices {
            let input = SIMD3(Double(i % width), Double(i / width), 1)
            let q = (mapping ?? matrix_identity_double3x3) * input
            let x = q.x / q.z, y = q.y / q.z
            guard x >= 0, y >= 0, x < Double(width - 1), y < Double(height - 1) else { continue }
            let j = Int(y) * width + Int(x), fx = x - floor(x), fy = y - floor(y)
            let top = raw[j] * (1 - fx) + raw[j + 1] * fx
            let bottom = raw[j + width] * (1 - fx) + raw[j + width + 1] * fx
            let t = Float(top * (1 - fy) + bottom * fy)
            pixels[i * 4] = mapping == nil ? t : 0.77 * t + 0.02
            pixels[i * 4 + 1] = 0.87 * t
            pixels[i * 4 + 2] = mapping == nil ? t * 0.73 : 0.8 * t + 0.15
            pixels[i * 4 + 3] = 1
        }
        return pixels
    }

    func testRecoversFractionalTranslationRotationAndPerspective() throws {
        let raw = texture()
        let source = render(raw)
        for warp in [
            mapping(0, Point(-3.48, 2.4), .zero),
            mapping(0.035, Point(3.48, -2.4), .zero),
            mapping(0.075, Point(5.1, -8.7), Point(0.00013, -0.0002)),
            mapping(0.18, Point(9.12, -7.24), Point(0.00007, 0.0001))
        ] {
            let target = render(raw, mapping: warp)
            let result = try XCTUnwrap(ReferenceAlignment.estimate(source: source, width: width, height: height,
                reference: target, referenceWidth: width, referenceHeight: height))
            XCTAssertTrue(result.usesHomography)
            for point in [Point(34, 50), Point(160, 120), Point(276, 198)] {
                let reference = result.referencePoint(x: point.x, y: point.y)
                let predicted = warp * SIMD3(reference.x, reference.y, 1)
                let error = simd_distance(Point(predicted.x, predicted.y) / predicted.z, point)
                XCTAssertLessThan(error, 0.2)
            }
            XCTAssertGreaterThan(result.samples.count, 20_000)
            XCTAssertGreaterThan(result.validation.count, 2_000)
            XCTAssertTrue(result.samples.allSatisfy { ($0.x / 32 + 2 * ($0.y / 32)) % 5 != 0 })
            XCTAssertTrue(result.validation.allSatisfy { ($0.x / 32 + 2 * ($0.y / 32)) % 5 == 0 })
            XCTAssertTrue(result.validation.allSatisfy { $0.target.z > $0.target.x })
        }
    }

    func testRejectsUnrelatedAndPartialEvidence() throws {
        let raw = texture(), source = render(raw)
        let unrelated = texture(seed: 8844)
        let warp = mapping(0.06, Point(1.5, -1.2), Point(0.00002, -0.00017))
        var partial = raw
        for i in partial.indices where i / width >= height / 3 { partial[i] = unrelated[i] }
        for target in [render(unrelated, mapping: warp), render(partial, mapping: warp)] {
            XCTAssertNil(try ReferenceAlignment.estimate(source: source, width: width, height: height,
                reference: target, referenceWidth: width, referenceHeight: height))
        }
    }
}
