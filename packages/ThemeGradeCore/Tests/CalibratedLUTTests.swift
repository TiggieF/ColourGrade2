import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCore

final class CalibratedLUTTests: XCTestCase {
    private typealias RGB = SIMD3<Double>

    /// Training swatches have two different casts and 6.25% incorrect pairings.
    /// Validation uses intermediate tones on different rows.
    private func chart() -> (training: [CalibrationSample], validation: [CalibrationSample]) {
        var training = [CalibrationSample]()
        var validation = [CalibrationSample]()
        for y in 0..<40 {
            for x in 0..<128 {
                let t = (Double(x) + (y < 32 ? 0 : 0.5)) / 128
                let blue = y.isMultiple(of: 2)
                let source = blue ? RGB(0.30 + 0.5 * t, 0.43 + 0.4 * t, 0.51 + 0.4 * t)
                                  : RGB(0.22 + 0.5 * t, 0.10 + 0.4 * t, 0.04 + 0.3 * t)
                let correct = source + (blue ? RGB(-0.13, 0.06, -0.02) : RGB(0.07, -0.05, -0.03))
                let pair = CalibrationSample(source: source, target: y < 2 ? RGB(1, 0, 1) : correct, x: x, y: y)
                if y < 32 { training.append(pair) } else { validation.append(pair) }
            }
        }
        return (training, validation)
    }

    func testRobustFitReplaysBothCastsAndPreservesUnseenColours() throws {
        let (training, validation) = chart()
        let result = try XCTUnwrap(CalibratedLUT.fit(samples: training, validation: validation))
        XCTAssertGreaterThan(result.before, 10)
        XCTAssertLessThan(result.after, 1.5)
        let lut = try CubeLUT.parse(result.data, inputProfile: .sRGB, outputProfile: .sRGB)
        XCTAssertEqual(lut.size, 33)
        let recipe = try RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(),
                                  inputProfileID: .sRGB, globalLUT: lut.reference())
        let input: [Float] = [0.55, 0.63, 0.71, 1, 0.47, 0.30, 0.19, 0.6, 0, 1, 0, 1]
        let expected: [Float] = [0.42, 0.69, 0.69, 1, 0.54, 0.25, 0.16, 0.6, 0, 1, 0, 1]
        let frame = try ColorRenderer(backend: .cpu).render(input, width: 3, height: 1, recipe: recipe, lut: lut)
        for (value, goal) in zip(frame.rgba, expected) { XCTAssertEqual(value, goal, accuracy: 0.012) }

        // Changing only the independent check must never change the generated table.
        let other = try XCTUnwrap(CalibratedLUT.fit(samples: training, validation: Array(validation.prefix(256))))
        XCTAssertEqual(result.data, other.data)
    }

    func testRejectsTrainingLeakageMalformedDataAndUnhelpfulMatches() throws {
        let (training, validation) = chart()
        XCTAssertNil(try CalibratedLUT.fit(samples: training, validation: []))
        XCTAssertNil(try CalibratedLUT.fit(samples: training, validation: Array(training.prefix(256))))
        XCTAssertNil(try CalibratedLUT.fit(samples: training, validation: validation + validation))
        XCTAssertNil(try CalibratedLUT.fit(samples: training + training, validation: validation))
        let invalid = CalibrationSample(source: RGB(0, .nan, 0.8), target: .zero, x: 0, y: 45)
        XCTAssertNil(try CalibratedLUT.fit(samples: training + [invalid], validation: validation))
        let unchanged = validation.map { CalibrationSample(source: $0.source, target: $0.source, x: $0.x, y: $0.y) }
        XCTAssertNil(try CalibratedLUT.fit(samples: training, validation: unchanged))
    }

    @MainActor
    func testCancellationPropagates() async throws {
        let (training, validation) = chart()
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try CalibratedLUT.fit(samples: training, validation: validation)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled calibration completed")
        } catch is CancellationError {}
    }
}
