import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCore

final class LightingOrderTests: XCTestCase {
    private func layer(_ placement: LocalLayerV1.Placement) throws -> LocalLayerV1 {
        let range = try RationalRange(start: RationalTime(ticks: 0, timescale: 60),
                                      end: RationalTime(ticks: 60, timescale: 60))
        return LocalLayerV1(id: UUIDv7.make(), maskTrackID: UUIDv7.make(),
            maskRevisionDigest: String(repeating: "a", count: 64), sourceRange: range, opacity: 1,
            ops: OpsV1(exposureEV: 1), placement: placement)
    }

    private func recipe() -> RecipeV1 {
        RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(),
                 inputProfileID: .sRGB, outputProfileID: .sRGB)
    }

    func testLegacyBytesAndStrictLightingPackets() throws {
        let old = try layer(.afterGrade)
        let bytes = try CanonicalJSON.encode(old)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("placement"))
        XCTAssertEqual(try CanonicalJSON.encode(CanonicalJSON.decode(LocalLayerV1.self, from: bytes)), bytes)
        var lighting = try layer(.beforeGrade)
        let encoded = try CanonicalJSON.encode(lighting)
        XCTAssertEqual(try CanonicalJSON.decode(LocalLayerV1.self, from: encoded), lighting)
        for value in ["after_grade", "bad"] {
            let invalid = String(decoding: encoded, as: UTF8.self).replacingOccurrences(of: "before_grade", with: value)
            XCTAssertThrowsError(try CanonicalJSON.decode(LocalLayerV1.self, from: Data(invalid.utf8)))
        }
        lighting.keyframes = [.init(sourceTime: lighting.sourceRange.start, ops: OpsV1(saturation: 0), interpolation: .hold)]
        XCTAssertThrowsError(try CanonicalJSON.encode(lighting))
        XCTAssertThrowsError(try ResolvedLocalColorLayer(operations: OpsV1(contrast: 1.2), opacity: 1,
            maskWidth: 1, maskHeight: 1, maskUInt16LE: Data([255, 255]), placement: .beforeGrade))
        let cpu = try ColorRenderer(backend: .cpu)
        var saved = recipe()
        saved.localLayers = [old]
        let mismatch = try ResolvedLocalColorLayer(operations: old.ops, opacity: 1, maskWidth: 1,
            maskHeight: 1, maskUInt16LE: Data([255, 255]), placement: .beforeGrade)
        XCTAssertThrowsError(try cpu.render([0.5, 0.5, 0.5, 1], width: 1, height: 1, recipe: saved,
            sourceTime: old.sourceRange.start, localLayers: [mismatch]))
    }

    private func checkOrder(_ renderer: ColorRenderer) throws {
        var vertices = [Float]()
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 {
                    vertices += [Float(r * r) / 256, Float(g) / 20, Float(b) / 18 + 0.05]
                }
            }
        }
        let table = try CubeLUT.make(.init(size: 17, vertices: vertices))
        let detail = LocalContrast(shadows: 0.35, midtones: 0.6, highlights: 0.2)
        let lighting = try layer(.beforeGrade)
        var finishing = try layer(.afterGrade)
        finishing.ops = OpsV1(exposureEV: -0.2, saturation: 0.8)
        let time = lighting.sourceRange.start
        func packet(_ layer: LocalLayerV1, mask: Data) throws -> ResolvedLocalColorLayer {
            try ResolvedLocalColorLayer(operations: layer.ops, opacity: 1,
                maskWidth: mask.count / 2, maskHeight: 1, maskUInt16LE: mask, placement: layer.placement)
        }
        let last = try packet(finishing, mask: Data([255, 255]))
        let first = try packet(lighting, mask: Data([255,255,255,255,0,0,0,0]))
        let baseline: [Float] = Array(repeating: [Float(0.12), 0.26, 0.51, 1], count: 8).flatMap { $0 }
        let lock = try ResolvedAppearanceLock(lockID: UUIDv7.make(), baselineRecipeDigest: String(repeating: "b", count: 64),
            sourceRange: lighting.sourceRange, maskWidth: 4, maskHeight: 1,
            maskUInt16LE: Data([255,255,0,0,0,0,0,0]), baselineRGBA: baseline)
        let pixels: [Float] = [0.38,0.37,0.36,0.5, 0.40,0.39,0.38,1, 0.47,0.44,0.43,1, 0.50,0.46,0.42,1]
        let source = pixels + pixels
        // An independent input transformed only in the first two columns.
        var prelit = source
        for i in [0, 4, 16, 20] {
            for c in 0...2 {
                let linear = pow((Double(source[i+c]) + 0.055) / 1.055, 2.4)
                prelit[i+c] = Float(1.055 * pow(2 * linear, 1 / 2.4) - 0.055)
            }
        }
        let cpu = try ColorRenderer(backend: .cpu)
        for cube in [table, try table.withLocalContrast(detail)] {
            var grade = recipe()
            grade.globalOps = OpsV1(contrast: 1.25)
            grade.globalLUT = try cube.reference()
            grade.localLayers = [finishing]
            let expected = try cpu.render(prelit, width: 4, height: 2, recipe: grade, sourceTime: time,
                localLayers: [last], appearanceLocks: [lock], lut: cube, finalWorkingLinear: true)
            grade.localLayers.append(lighting)
            let result = try renderer.render(source, width: 4, height: 2, recipe: grade, sourceTime: time,
                localLayers: [last, first], appearanceLocks: [lock], lut: cube, finalWorkingLinear: true)
            XCTAssertEqual(Array(result.rgba.prefix(4)), [0.12, 0.26, 0.51, 0.5])
            for i in result.rgba.indices { XCTAssertEqual(result.rgba[i], expected.rgba[i], accuracy: 0.00002) }
            let noPins = try renderer.render(source, width: 4, height: 2, recipe: grade, sourceTime: time,
                localLayers: [last, first], lut: cube, finalWorkingLinear: true)
            XCTAssertNotEqual(noPins.rgba[0], result.rgba[0])
            XCTAssertEqual(noPins.rgba[4], result.rgba[4], accuracy: 0.00002)
        }
    }

    func testCPULightingBeforeLUTAndDetailThenLocks() throws {
        try checkOrder(ColorRenderer(backend: .cpu))
    }

    func testMetalLightingBeforeLUTAndDetailThenLocks() throws {
        guard let metal = try? ColorRenderer(backend: .metal) else { throw XCTSkip("Metal unavailable") }
        try checkOrder(metal)
    }
}
