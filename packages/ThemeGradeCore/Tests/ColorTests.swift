import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCore

final class ColorTests: XCTestCase {
    @MainActor
    func testCancelledTaskReceivesSwiftCancellationFromRenderer() async throws {
        let renderer = try ColorRenderer()
        let recipe = newStill()
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try renderer.render([0.1, 0.2, 0.3, 1], width: 1, height: 1, recipe: recipe)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled render returned pixels.")
        } catch is CancellationError {
            // A paused or superseded preview can exit without surfacing a render failure.
        }
    }

    func testNativeWrapperUsesDistinctViewAndExportEncodings() throws {
        let renderer = try ColorRenderer()
        var recipe = newStill(output: .rec709)
        recipe.globalOps.exposureEV = 1
        let source: [Float] = [0.38857286, 0.38857286, 0.38857286, 0.375]
        let encoded = try renderer.render(source, width: 1, height: 1, recipe: recipe)
        let preview = try renderer.render(source, width: 1, height: 1, recipe: recipe, viewProfile: .sRGB)
        let linear = try renderer.render(source, width: 1, height: 1, recipe: recipe, finalWorkingLinear: true)
        XCTAssertEqual(encoded.rgba[0], 0.5612310, accuracy: 0.000002)
        XCTAssertEqual(preview.rgba[0], 0.5370987, accuracy: 0.000002)
        XCTAssertEqual(linear.rgba[0], 0.25, accuracy: 0.000002)
        XCTAssertEqual(encoded.rgba[3], source[3])
        XCTAssertEqual(encoded.diagnostics.pixelCount, 1)
        XCTAssertEqual(encoded.diagnostics.clippedFraction, 0)
    }

    func testResolvedLocalLayersRenderThroughSwiftWithExactMaskPixels() throws {
        let renderer = try ColorRenderer()
        let recipe = newStill()
        let time = try RationalTime(ticks: -17, timescale: 24)
        let source: [Float] = [0.38857286, 0.38857286, 0.38857286, 0.25,
                               0.38857286, 0.38857286, 0.38857286, 0.75]
        let layer = try ResolvedLocalColorLayer(
            operations: OpsV1(exposureEV: 1), opacity: 1,
            maskWidth: 2, maskHeight: 1, maskUInt16LE: Data([0, 0, 255, 255])
        )
        let identity = try ResolvedLocalColorLayer(
            operations: .identity, opacity: 0.5,
            maskWidth: 1, maskHeight: 1, maskUInt16LE: Data([0, 128])
        )
        let ungraded = try renderer.render(source, width: 2, height: 1, recipe: recipe, finalWorkingLinear: true)
        let graded = try renderer.render(source, width: 2, height: 1, recipe: recipe,
                                         sourceTime: time, localLayers: [identity, layer], finalWorkingLinear: true)
        XCTAssertEqual(Array(graded.rgba.prefix(4)), Array(ungraded.rgba.prefix(4)))
        for channel in graded.rgba[4..<7] {
            XCTAssertEqual(channel, 0.25, accuracy: 0.000002)
        }
        XCTAssertEqual(graded.rgba[7], source[7])
    }

    func testHardAppearanceLockRestoresAllLinearChannelsAfterLocalGrade() throws {
        let renderer = try ColorRenderer()
        let recipe = newStill()
        let time = try RationalTime(ticks: 0, timescale: 1)
        let range = try RationalRange(start: time, end: RationalTime(ticks: 1, timescale: 1))
        let mask = Data([255, 255])
        let layer = try ResolvedLocalColorLayer(
            operations: OpsV1(exposureEV: 2), opacity: 1,
            maskWidth: 1, maskHeight: 1, maskUInt16LE: mask
        )
        let lock = try ResolvedAppearanceLock(
            lockID: UUID(uuidString: "019bb0b5-0000-7000-8000-000000000005")!,
            baselineRecipeDigest: String(repeating: "a", count: 64), sourceRange: range,
            maskWidth: 1, maskHeight: 1, maskUInt16LE: mask,
            baselineRGBA: [-0.1, 0.25, 1.125, 0.75]
        )
        let source: [Float] = [0.4, 0.5, 0.6, 0.375]
        let baseline = try renderer.render(
            source, width: 1, height: 1, recipe: recipe, sourceTime: time,
            localLayers: [layer], appearanceLocks: [lock], preClampWorkingLinear: true, purpose: .analysis
        )
        XCTAssertEqual(baseline.rgba, [-0.1, 0.25, 1.125, 0.375])
        XCTAssertEqual(baseline.diagnostics.negativeChannels, 1)
        XCTAssertEqual(baseline.diagnostics.aboveOneChannels, 1)
        let final = try renderer.render(
            source, width: 1, height: 1, recipe: recipe, sourceTime: time,
            localLayers: [layer], appearanceLocks: [lock], finalWorkingLinear: true
        )
        XCTAssertEqual(final.rgba, [0, 0.25, 1, 0.375])
    }

    func testSavedAppearanceLockRequiresItsExactActiveBinding() throws {
        let renderer = try ColorRenderer()
        var recipe = newStill()
        let start = try RationalTime(ticks: 0, timescale: 1)
        let end = try RationalTime(ticks: 1, timescale: 1)
        let range = try RationalRange(start: start, end: end)
        let mask = Data([255, 255])
        let lock = AppearanceLockV1(
            id: UUIDv7.make(), maskTrackID: UUIDv7.make(), maskRevisionDigest: ContentDigest.sha256(mask),
            sourceRange: range, baselineGradeVersionID: UUIDv7.make(),
            baselineRecipeDigest: String(repeating: "a", count: 64)
        )
        recipe.appearanceLocks = [lock]
        let source: [Float] = [0.2, 0.3, 0.4, 0.55]
        XCTAssertThrowsError(try renderer.render(
            source, width: 1, height: 1, recipe: recipe, sourceTime: start, localLayers: [], appearanceLocks: []
        ))
        let falseBinding = try ResolvedAppearanceLock(
            lockID: lock.id, baselineRecipeDigest: String(repeating: "f", count: 64), sourceRange: range,
            maskWidth: 1, maskHeight: 1, maskUInt16LE: mask, baselineRGBA: [0.7, 0.6, 0.5, 0.4]
        )
        XCTAssertThrowsError(try renderer.render(
            source, width: 1, height: 1, recipe: recipe, sourceTime: start,
            localLayers: [], appearanceLocks: [falseBinding]
        ))
        let exactBinding = try ResolvedAppearanceLock(
            lockID: lock.id, baselineRecipeDigest: lock.baselineRecipeDigest, sourceRange: range,
            maskWidth: 1, maskHeight: 1, maskUInt16LE: mask, baselineRGBA: [0.7, 0.6, 0.5, 0.4]
        )
        let active = try renderer.render(
            source, width: 1, height: 1, recipe: recipe, sourceTime: start,
            localLayers: [], appearanceLocks: [exactBinding], finalWorkingLinear: true
        )
        XCTAssertEqual(active.rgba, [0.7, 0.6, 0.5, 0.55])
        let inactive = try renderer.render(
            source, width: 1, height: 1, recipe: recipe, sourceTime: end, localLayers: [], appearanceLocks: []
        )
        recipe.appearanceLocks = []
        XCTAssertEqual(inactive, try renderer.render(source, width: 1, height: 1, recipe: recipe))
    }

    func testCubeDomainAndContentAddressedReplay() throws {
        let cube = identityCube()
        let lut = try CubeLUT.parse(cube, inputProfile: .sRGB, outputProfile: .sRGB)
        let restored = try CubeLUT.load(manifest: lut.manifest, vertices: lut.canonicalVertices)
        XCTAssertEqual(lut.digest, restored.digest)
        XCTAssertEqual(lut.size, 17)
        XCTAssertThrowsError(try CubeLUT.parse(cube, inputProfile: .rec709, outputProfile: .sRGB))
        XCTAssertThrowsError(try CubeLUT.parse(cube.dropLast(12), inputProfile: .sRGB, outputProfile: .sRGB))
        let wrongDomain = String(decoding: cube, as: UTF8.self).replacingOccurrences(
            of: "DOMAIN_MAX 1 1 1", with: "DOMAIN_MAX 2 1 1"
        )
        XCTAssertThrowsError(try CubeLUT.parse(Data(wrongDomain.utf8), inputProfile: .sRGB, outputProfile: .sRGB))
        var corrupted = lut.canonicalVertices
        corrupted[corrupted.startIndex] = 0xff
        XCTAssertThrowsError(try CubeLUT.load(manifest: lut.manifest, vertices: corrupted))

        var recipe = newStill()
        recipe.globalLUT = try lut.reference()
        let renderer = try ColorRenderer()
        let source: [Float] = [0.07, 0.24, 0.51, 1]
        XCTAssertThrowsError(try renderer.render(source, width: 1, height: 1, recipe: recipe))
        let output = try renderer.render(source, width: 1, height: 1, recipe: recipe, lut: restored)
        for (expected, actual) in zip(source, output.rgba) {
            XCTAssertEqual(expected, actual, accuracy: 0.000002)
        }
    }

    func testCubeExportChecksWrittenTableAndRejectsLocalOrTemporalTransforms() throws {
        let renderer = try ColorRenderer()
        var recipe = newStill()
        let published = try renderer.exportCube(recipe: recipe)
        XCTAssertEqual(published.size, 17)
        XCTAssertLessThanOrEqual(published.maximumError, 0.005)
        XCTAssertLessThanOrEqual(published.p99Error, 0.0015)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: published.manifest))
        try published.validateWrittenCube(published.cube)
        XCTAssertThrowsError(try published.validateWrittenCube(published.cube.dropLast()))
        recipe.globalKeyframes = [GradeKeyframe(sourceTime: try RationalTime(ticks: 0, timescale: 1), ops: .identity, interpolation: .hold)]
        XCTAssertThrowsError(try renderer.exportCube(recipe: recipe))
        let projected = try renderer.exportCube(recipe: recipe, globalOnly: true)
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: projected.manifest) as? [String: Any])
        XCTAssertEqual(manifest["grade_scope"] as? String, "global_only")
    }

    private func newStill(output: ColorProfile = .sRGB) -> RecipeV1 {
        RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(),
                 inputProfileID: .sRGB, outputProfileID: output)
    }

    private func identityCube() -> Data {
        var text = "TITLE \"Fixture #1\"\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
        for blue in 0...16 {
            for green in 0...16 {
                for red in 0...16 {
                    text += "\(Double(red) / 16) \(Double(green) / 16) \(Double(blue) / 16)\n"
                }
            }
        }
        return Data(text.utf8)
    }
}
