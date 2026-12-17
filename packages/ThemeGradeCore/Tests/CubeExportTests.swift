import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCore

/// N22: every grade gives a LUT file, the file says how close it is, and ordinary files from other apps can be read.
final class CubeExportTests: XCTestCase {
    func testEveryGradeGivesAFileThatSaysHowCloseItIs() throws {
        let renderer = try ColorRenderer(backend: .cpu)
        // The last three used to be refused: strong colour bends sharply where it clips.
        let grades: [(OpsV1, CubeExport.Closeness, Int)] = [
            (OpsV1(exposureEV: 0.1, warmth: 0.05, contrast: 1.02), .looksTheSame, 33),
            (OpsV1(exposureEV: -0.3, saturation: 0.8), .looksTheSame, 33),
            (OpsV1(saturation: 1.1), .looksTheSame, 65),
            (OpsV1(saturation: 1.4), .veryClose, 65),
            (OpsV1(exposureEV: 2, contrast: 1.5, shadowRGB: [0.1, 0, -0.1], highlightRGB: [-0.1, 0, 0.1], saturation: 2), .strongColoursDiffer, 65)
        ]
        for (ops, closeness, size) in grades {
            let file = try renderer.exportCube(recipe: recipe(ops), title: "A \"look\"\nby hand")
            XCTAssertEqual(file.closeness, closeness, "\(ops) \(file.error * 255)")
            XCTAssertEqual(file.size, size, "\(ops) \(file.error * 255)")
            let text = String(decoding: file.cube.prefix(400), as: UTF8.self)
            XCTAssertTrue(text.hasPrefix("TITLE \"A lookby hand\"\n# Made with ThemeGrade for sRGB pictures.\n# Colours are within "), text)
            XCTAssertEqual(try CubeLUT.parse(file.cube, inputProfile: .sRGB, outputProfile: .sRGB).size, file.size)
        }
    }

    /// A grade put back on a picture through its own file has to look like the grade.
    func testAFileReadBackGivesTheGrade() throws {
        let renderer = try ColorRenderer(backend: .cpu)
        let ops = OpsV1(exposureEV: 0.3, warmth: 0.2, contrast: 1.1, saturation: 1.2)
        for profile in [ColorProfile.sRGB, .rec709] {
            let graded = recipe(ops, profile)
            let file = try renderer.exportCube(recipe: graded)
            let table = try CubeLUT.parse(file.cube, inputProfile: profile, outputProfile: profile)
            var through = recipe(.identity, profile)
            through.globalLUT = try table.reference()
            let pixels = picture()
            let wanted = try renderer.render(pixels, width: 64, height: 64, recipe: graded).rgba
            let shown = try renderer.render(pixels, width: 64, height: 64, recipe: through, lut: table).rgba
            let off = zip(wanted, shown).map { abs($0 - $1) }.sorted()
            XCTAssertLessThan(off[off.count * 99 / 100], 2 / 255, "\(profile)")
        }
    }

    /// Other apps leave the domain out, use other sizes, and go past black and white.
    func testReadsOrdinaryFilesFromOtherApps() throws {
        func file(_ size: Int, head: String = "", _ colour: (Double) -> Double = { $0 }) -> Data {
            var text = head + "LUT_3D_SIZE \(size)\n"
            for b in 0..<size { for g in 0..<size { for r in 0..<size {
                text += [r, g, b].map { String(colour(Double($0) / Double(size - 1))) }.joined(separator: " ") + "\r\n"
            } } }
            return Data(text.utf8)
        }
        func read(_ data: Data) throws -> CubeLUT { try CubeLUT.parse(data, inputProfile: .sRGB, outputProfile: .sRGB) }
        for (size, kept) in [(2, 33), (16, 33), (17, 17), (25, 65), (32, 65), (33, 33), (64, 65), (65, 65)] {
            let table = try read(file(size))
            XCTAssertEqual(table.size, kept)
            for point in [0, 5, kept * kept + 3 * kept + 2] {
                XCTAssertEqual(table.vertices[3 * point], Float(point % kept) / Float(kept - 1), accuracy: 1e-5)
            }
        }
        XCTAssertEqual(try read(file(17, head: "# a comment\nLUT_3D_INPUT_RANGE 0.0 1.0\n")).size, 17)
        let past = try read(file(17) { 3 * $0 - 1 }).vertices
        XCTAssertEqual(past.min(), -0.5)
        XCTAssertEqual(past.max(), 1.5)

        for (bad, said) in [(file(17, head: "DOMAIN_MAX 10 10 10\n"), "outside the usual 0 to 1"), (file(17, head: "LUT_1D_SIZE 4\n"), "3D LUTs"),
                            (file(17).dropLast(40), "line ThemeGrade can’t read"), (Data("hello".utf8), "line ThemeGrade can’t read"),
                            (file(17, head: "LUT_3D_SIZE 99\n"), "2 to 65 points"), (Data([0xff, 0xfe, 0x00]), "isn’t a .cube file")] {
            XCTAssertThrowsError(try read(bad)) { XCTAssertTrue($0.localizedDescription.contains(said), $0.localizedDescription) }
        }
    }

    private func recipe(_ ops: OpsV1, _ profile: ColorProfile = .sRGB) -> RecipeV1 {
        RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: profile, outputProfileID: profile, globalOps: ops)
    }

    /// 4,096 muted and some strong colours, as photos have.
    private func picture() -> [Float] {
        (0..<4096).flatMap { i -> [Float] in
            let r = Float(i % 16) / 15, g = Float(i / 16 % 16) / 15, b = Float(i / 256) / 15, grey = (r + g + b) / 3
            return [0.5 * grey + 0.5 * r, 0.5 * grey + 0.5 * g, 0.5 * grey + 0.5 * b, 1]
        }
    }
}
