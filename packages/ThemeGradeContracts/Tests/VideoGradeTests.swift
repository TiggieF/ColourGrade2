import XCTest
@testable import ThemeGradeContracts

final class VideoGradeTests: XCTestCase {
    func testAppearanceLockCodecUsesExactFieldsAndFixedEnforcement() throws {
        let from = try RationalTime(ticks: 3, timescale: 24)
        let until = try RationalTime(ticks: 4, timescale: 24)
        let lock = AppearanceLockV1(id: UUIDv7.make(), maskTrackID: UUIDv7.make(),
            maskRevisionDigest: String(repeating: "a", count: 64),
            sourceRange: try RationalRange(start: from, end: until),
            baselineGradeVersionID: UUIDv7.make(), baselineRecipeDigest: String(repeating: "b", count: 64))
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        recipe.appearanceLocks = [lock]
        let bytes = try CanonicalJSON.encode(recipe)
        XCTAssertEqual(try CanonicalJSON.decode(RecipeV1.self, from: bytes), recipe)
        guard case let .object(object) = try CanonicalJSON.value(lock) else {
            return XCTFail("Expected an appearance-lock object")
        }
        XCTAssertEqual(Set(object.keys), ["lock_id", "mask_track_id", "mask_revision_digest", "source_range",
                                          "baseline_grade_version_id", "baseline_recipe_digest", "enforcement"])
        XCTAssertEqual(object["enforcement"], .string("restore_baseline"))
        var invalid = object
        invalid["strength"] = .number(0.25)
        XCTAssertThrowsError(try CanonicalJSON.decode(AppearanceLockV1.self, from: CanonicalJSON.encode(invalid)))
        invalid = object
        invalid["enforcement"] = .string("soften")
        XCTAssertThrowsError(try CanonicalJSON.decode(AppearanceLockV1.self, from: CanonicalJSON.encode(invalid)))
    }

    func testTypedLocalLayersRoundTripWithOrderedExactRangeAndKeyframes() throws {
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
        let times = try (0...5).map { try RationalTime(ticks: Int64($0), timescale: 24) }
        let active = try RationalRange(start: times[1], end: times[5])
        let track = UUIDv7.make()
        let digest = String(repeating: "a", count: 64)
        var first = OpsV1.identity
        first.exposureEV = 1
        var last = OpsV1.identity
        last.exposureEV = 3
        let animated = LocalLayerV1(id: UUIDv7.make(), maskTrackID: track, maskRevisionDigest: digest,
            sourceRange: active, opacity: 0.25, ops: .identity, keyframes: [
                .init(sourceTime: times[2], ops: first, interpolation: .linear),
                .init(sourceTime: times[4], ops: last, interpolation: .hold)
            ])
        let staticLayer = LocalLayerV1(id: UUIDv7.make(), maskTrackID: track, maskRevisionDigest: digest,
            sourceRange: active, opacity: 1, ops: last)
        recipe.localLayers = [animated, staticLayer]
        let bytes = try CanonicalJSON.encode(recipe)
        let restored = try CanonicalJSON.decode(RecipeV1.self, from: bytes)
        XCTAssertEqual(restored, recipe)
        XCTAssertEqual(restored.activeLocalLayers(at: times[3]).map(\.id), [animated.id, staticLayer.id])
        XCTAssertEqual(restored.activeLocalLayers(at: times[3]).map { $0.operations(at: times[3])?.exposureEV }, [2, 3])
        XCTAssertEqual(animated.operations(at: times[1]), .identity)
        XCTAssertEqual(animated.operations(at: times[2]), first)
        XCTAssertEqual(animated.operations(at: times[4]), last)
        XCTAssertTrue(restored.activeLocalLayers(at: times[5]).isEmpty)
        XCTAssertTrue(restored.activeLocalLayers(at: times[0]).isEmpty)
        recipe.localLayers.append(animated)
        XCTAssertThrowsError(try CanonicalJSON.encode(recipe))
    }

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
