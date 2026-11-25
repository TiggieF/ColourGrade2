import XCTest
@testable import ThemeGradeContracts

final class VideoGradeTests: XCTestCase {
    func testFirstShotEditHoldsUntilTheNextShotAndRestoresItsBaseline() throws {
        let times = try (0..<20).map { try RationalTime(ticks: Int64($0), timescale: 1) }
        let baseline = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        var firstShot = OpsV1.identity
        firstShot.exposureEV = 1
        let shot = try RationalRange(start: times[0], end: times[10])
        let revised = try baseline.replacing(shot, with: firstShot, sampleTimes: times)
        XCTAssertEqual(revised.globalKeyframes, [
            GradeKeyframe(sourceTime: times[0], ops: firstShot, interpolation: .hold),
            GradeKeyframe(sourceTime: times[10], ops: .identity, interpolation: .hold),
        ])
        for index in times.indices.reversed() {
            XCTAssertEqual(revised.resolved(at: times[index]).globalOps, index < 10 ? firstShot : .identity)
        }
    }

    func testScopedEditKeepsEarlierAndLaterSampleStatesExactly() throws {
        let times = try (0..<16).map { try RationalTime(ticks: Int64($0) * 1001, timescale: 24000) }
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        var last = OpsV1.identity
        last.exposureEV = 2
        recipe.globalKeyframes = [
            GradeKeyframe(sourceTime: times[0], ops: .identity, interpolation: .linear),
            GradeKeyframe(sourceTime: times[15], ops: last, interpolation: .hold),
        ]
        var scoped = OpsV1.identity
        scoped.exposureEV = -0.75
        let interval = try RationalRange(start: times[6], end: times[11])
        let updated = try recipe.replacing(interval, with: scoped, sampleTimes: times)
        for (index, time) in times.enumerated() {
            let expected = (6..<11).contains(index) ? scoped : recipe.resolved(at: time).globalOps
            XCTAssertEqual(updated.resolved(at: time).globalOps, expected, "Source sample \(index)")
        }
        XCTAssertEqual(try CanonicalJSON.decode(RecipeV1.self, from: CanonicalJSON.encode(updated)), updated)
    }

    func testTimelineInterpolationDoesNotRoundLargeTimeDifferencesToZero() throws {
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        let origin = Int64.max - 20
        let first = try RationalTime(ticks: origin, timescale: 1)
        let next = try RationalTime(ticks: origin + 2, timescale: 1)
        var target = OpsV1.identity
        target.exposureEV = 1
        recipe.globalKeyframes = [
            .init(sourceTime: first, ops: .identity, interpolation: .linear),
            .init(sourceTime: next, ops: target, interpolation: .hold)
        ]
        let middle = try RationalTime(ticks: origin + 1, timescale: 1)
        XCTAssertEqual(recipe.resolved(at: middle).globalOps.exposureEV, 0.5)
    }
}
