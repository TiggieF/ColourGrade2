import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCore

final class LocalContrastTests: XCTestCase {
    private let gain = LocalContrast(shadows: 0.6, midtones: 0.6, highlights: 0.6)

    private func table() throws -> CubeLUT {
        var vertices = [Float]()
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 { vertices += [Float(r) / 16, Float(g) / 16, Float(b) / 16] }
            }
        }
        return try .make(CubeTable(size: 17, vertices: vertices))
    }

    private func recipe(_ lut: CubeLUT, strength: Double = 1) throws -> RecipeV1 {
        RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB,
                 outputProfileID: .sRGB, globalLUT: try lut.reference(strength: strength))
    }

    private func pixels(_ levels: [Float]) -> [Float] { levels.flatMap { [$0, $0, $0, 1] } }

    private func render(_ source: [Float], _ lut: CubeLUT, strength: Double = 1) throws -> [Float] {
        try ColorRenderer(backend: .cpu).render(source, width: 8, height: source.count / 32,
            recipe: recipe(lut, strength: strength), lut: lut).rgba
    }

    func testPersistenceValidationAndCubeBoundary() throws {
        let base = try table()
        XCTAssertFalse(String(decoding: base.manifest, as: UTF8.self).contains("local_contrast"))
        var detail = gain
        detail.protectedColour = SIMD3(0.2, 0.3, 0.4)
        let spatial = try base.withLocalContrast(detail)
        var remix = CalibrationMix()
        remix.tone = 0.75
        XCTAssertEqual(try remix.applying(to: spatial).localContrast, detail)
        XCTAssertEqual(spatial.canonicalVertices, base.canonicalVertices)
        XCTAssertNotEqual(spatial.digest, base.digest)
        XCTAssertEqual(try spatial.withLocalContrast(nil).digest, base.digest)
        let saved = try CubeLUT.load(manifest: spatial.manifest, vertices: base.canonicalVertices)
        XCTAssertEqual(saved.localContrast, detail)
        let text = String(decoding: saved.manifest, as: UTF8.self)
        for invalid in [text.replacingOccurrences(of: "1.1.0", with: "1.0.0"),
                        text.replacingOccurrences(of: "0.6", with: "1.6")] {
            XCTAssertThrowsError(try CubeLUT.load(manifest: Data(invalid.utf8), vertices: base.canonicalVertices))
        }
        detail.highlights = .nan
        XCTAssertThrowsError(try base.withLocalContrast(detail))
        let renderer = try ColorRenderer(backend: .cpu)
        XCTAssertThrowsError(try renderer.exportCube(recipe: recipe(saved), lut: saved))
        let plain = try renderer.exportCube(recipe: recipe(saved), lut: saved, globalOnly: true)
        XCTAssertEqual(plain.cube, try renderer.exportCube(recipe: recipe(base), lut: base).cube)
    }

    func testTextureIsBoundedAndRespectsProtectionAndStrength() throws {
        let base = try table()
        let spatial = try base.withLocalContrast(gain)
        let source = pixels((0..<64).map { i in (i / 8 + i % 8).isMultiple(of: 2) ? 0.48 : 0.52 })
        let plain = try render(source, base)
        let result = try render(source, spatial)
        XCTAssertGreaterThan(result[4], plain[4] + 0.005)
        XCTAssertLessThan(result[0], plain[0] - 0.005)
        XCTAssertLessThan(result[4], 0.56)
        XCTAssertEqual(try render(source, spatial, strength: 0), try render(source, base, strength: 0))
        var protected = gain
        protected.protectedColour = .init(repeating: 0.5)
        let guarded = try render(source, base.withLocalContrast(protected))
        for i in plain.indices { XCTAssertEqual(guarded[i], plain[i], accuracy: 0.000001) }
        var warm = protected
        warm.protectedColour = nil
        warm.skinRetention = 1
        var face = source
        for i in stride(from: 0, to: face.count, by: 4) { face[i] += 0.22; face[i + 2] -= 0.14 }
        let skin = try render(face, base.withLocalContrast(warm))
        let original = try render(face, base)
        for i in original.indices { XCTAssertEqual(skin[i], original[i], accuracy: 0.000001) }
    }

    func testStepNoiseAndTransparencyDoNotBleed() throws {
        let spatial = try table().withLocalContrast(gain)
        var source = pixels((0..<64).map { i in i % 8 < 4 ? 0.23 : (i % 2 == 0 ? 0.819 : 0.82) })
        source[4] = 0.31
        source[7] = 0.2
        let result = try render(source, spatial)
        for i in source.indices { XCTAssertEqual(result[i], source[i], accuracy: 0.000001) }
    }

    func testResidualGainUsesOnlyCorrespondingTexture() throws {
        let base = try table()
        func samples(_ factor: Double) -> [CalibrationSample] {
            (0..<4096).map { i in
                let delta = i.isMultiple(of: 2) ? 0.025 : -0.025
                return CalibrationSample(source: .init(repeating: 0.5 + delta),
                                         target: .init(repeating: 0.5 + factor * delta), x: i % 64, y: i / 64)
            }
        }
        XCTAssertNil(try LocalContrast.estimate(matched: samples(-1), lut: base))
        XCTAssertNil(try LocalContrast.estimate(matched: samples(0), lut: base))
        XCTAssertNil(try LocalContrast.estimate(matched: [], lut: base))
        let detail = try XCTUnwrap(LocalContrast.estimate(matched: samples(1.4), lut: base))
        XCTAssertEqual(detail.midtones, 0.4, accuracy: 0.01)
        XCTAssertEqual(detail.shadows, 0)
        XCTAssertEqual(detail.highlights, 0)
        let soft = try XCTUnwrap(LocalContrast.estimate(matched: samples(0.7), lut: base))
        XCTAssertEqual(soft.midtones, -0.3, accuracy: 0.01)
    }

    func testMetalMatchesCPUSpatialPass() throws {
        guard let metal = try? ColorRenderer(backend: .metal) else { throw XCTSkip("Metal unavailable") }
        let spatial = try table().withLocalContrast(gain)
        let source = pixels((0..<256).map { 0.29 + Float($0 % 7) * 0.017 })
        let cpu = try render(source, spatial)
        let gpu = try metal.render(source, width: 8, height: 32, recipe: recipe(spatial), lut: spatial)
        for i in cpu.indices { XCTAssertEqual(gpu.rgba[i], cpu[i], accuracy: 0.00001) }
    }
}
