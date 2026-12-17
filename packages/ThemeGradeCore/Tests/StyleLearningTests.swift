import CoreGraphics
import Foundation
import ImageIO
import simd
import Testing
import ThemeGradeContracts
@testable import ThemeGradeCore

/// The project's sample photo with a known colour change, so every expected answer comes from the test itself (N17).
/// The whole-Earth picture is close to the worst case for a join: fine cloud detail almost everywhere.
@Suite struct StyleLearningTests {
    typealias RGB = SIMD3<Double>

    /// The sample photo at a small size, in encoded sRGB.
    private struct Photo {
        let width: Int, height: Int, colours: [RGB]

        init() throws {
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appending(path: "../../../apps/macos/ThemeGrade/Sample/sample-photo.jpg").standardizedFileURL
            let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let scale = 560 / Double(max(image.width, image.height))
            width = Int(Double(image.width) * scale)
            height = Int(Double(image.height) * scale)
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            _ = context.makeImage()
            colours = stride(from: 0, to: bytes.count, by: 4).map {
                RGB(Double(bytes[$0]), Double(bytes[$0 + 1]), Double(bytes[$0 + 2])) / 255
            }
        }

        func callAsFunction(_ x: Int, _ y: Int) -> RGB { colours[y * width + x] }
    }

    private let scene: Photo
    private var width: Int { scene.width }
    private var height: Int { scene.height }

    init() throws { scene = try Photo() }

    /// More contrast, warm light and blue shadows.
    private func look(_ c: RGB) -> RGB {
        let s = c * c * (3 - 2 * c)
        let mixed = 0.45 * c + 0.55 * s
        return simd_clamp(mixed + RGB(0.07, 0.01, -0.06) * mixed + RGB(-0.02, 0, 0.05) * (1 - mixed), RGB(repeating: 0), RGB(repeating: 1))
    }

    private func picture(_ width: Int, _ height: Int, _ colour: (Int, Int) -> RGB) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let c = colour(x, y)
                out += [Float(c.x), Float(c.y), Float(c.z), 1]
            }
        }
        return out
    }

    private func apply(_ table: CubeTable, _ c: RGB) -> RGB {
        let p = c * Double(table.size - 1), low = simd_min(p.rounded(.down), RGB(repeating: Double(table.size - 2))), t = p - low
        var out = RGB.zero
        for corner in 0..<8 {
            let at = SIMD3(corner & 1, corner >> 1 & 1, corner >> 2)
            let i = 3 * ((Int(low.z) + at.z) * table.size * table.size + (Int(low.y) + at.y) * table.size + Int(low.x) + at.x)
            let w = (at.x == 1 ? t.x : 1 - t.x) * (at.y == 1 ? t.y : 1 - t.y) * (at.z == 1 ? t.z : 1 - t.z)
            out += w * RGB(Double(table.vertices[i]), Double(table.vertices[i + 1]), Double(table.vertices[i + 2]))
        }
        return out
    }

    /// How much of the known change is still missing over the whole photo, from 0 (learned) to 1 (nothing).
    private func missing(_ cube: Data, from start: (RGB) -> RGB = { $0 }, to end: ((RGB) -> RGB)? = nil) throws -> Double {
        let table = try CubeTable.parse(cube), end = end ?? look
        let colours = stride(from: 0, to: scene.colours.count, by: 97).map { scene.colours[$0] }
        return colours.map { simd_distance(apply(table, start($0)), end($0)) }.reduce(0, +)
            / colours.map { simd_distance(start($0), end($0)) }.reduce(0, +)
    }

    @Test func findsAndLearnsASplitShot() throws {
        let line = width * 9 / 20
        let pixels = picture(width, height) { x, y in x < line ? scene(x, y) : look(scene(x, y)) }
        let guess = try PairLayout.find(pixels, width: width, height: height)
        #expect(guess.layout.kind == .split && guess.layout.sideBySide)
        #expect(abs(guess.layout.line - Double(line) / Double(width)) < 0.01, "\(guess)")
        let layout = PairLayout(kind: .split, sideBySide: true, line: Double(line) / Double(width))
        let style = try StyleLearning.learn(pixels, width: width, height: height, layout: layout, beforeFirst: true)
        #expect(style.after < style.before, "\(style.before) to \(style.after)")
        let left = try missing(style.cube)
        #expect(left < 0.5, "\(left)")
    }

    @Test func learnsAStackedSplitWithADividerBar() throws {
        let bar = height / 2 - 3..<height / 2 + 3
        let pixels = picture(width, height) { x, y in
            bar.contains(y) ? RGB(repeating: 1) : y < bar.lowerBound ? look(scene(x, y)) : scene(x, y)
        }
        // A hand-placed line a few pixels off still finds the bar.
        let layout = PairLayout(kind: .split, sideBySide: false, line: 0.5 + 2 / Double(height))
        let turned = try StylePixels(pixels, width: width, height: height).transposed()
        #expect(StyleLearning.snap(turned, near: layout.line) == bar)
        let style = try StyleLearning.learn(pixels, width: width, height: height, layout: layout, beforeFirst: false)
        let left = try missing(style.cube)
        #expect(left < 0.6, "\(left)")
        #expect(abs(style.line - 0.5) < 0.003)
    }

    @Test func findsAndLearnsTwoCopies() throws {
        let pixels = picture(width * 2, height) { x, y in x < width ? scene(x, y) : look(scene(x - width, y)) }
        let guess = try PairLayout.find(pixels, width: width * 2, height: height)
        #expect(guess == PairLayout.Guess(layout: PairLayout(kind: .copies, sideBySide: true, line: 0.5), isSure: true))
        let style = try StyleLearning.learn(pixels, width: width * 2, height: height, layout: guess.layout, beforeFirst: true)
        #expect(style.after < 0.2 * style.before)
        let left = try missing(style.cube)
        #expect(left < 0.15, "\(left)")
    }

    @Test func swappingTheSidesLearnsTheOppositeChange() throws {
        let pixels = picture(width, height) { x, y in x < width / 2 ? scene(x, y) : look(scene(x, y)) }
        let layout = PairLayout(kind: .split, sideBySide: true, line: 0.5)
        let back = try StyleLearning.learn(pixels, width: width, height: height, layout: layout, beforeFirst: false)
        let left = try missing(back.cube, from: look, to: { $0 })
        #expect(left < 0.35, "\(left)")
    }

    @Test func anUnchangedPictureIsWeakAndUnusableInputsAreRefused() throws {
        let pixels = picture(width, height) { scene($0, $1) }
        let nothing = try StyleLearning.learn(pixels, width: width, height: height,
                                              layout: PairLayout(kind: .split, sideBySide: true, line: 0.5), beforeFirst: true)
        #expect(nothing.isWeak, "\(nothing.before) to \(nothing.after)")
        #expect(try !PairLayout.find(pixels, width: width, height: height).isSure)
        for layout in [PairLayout(kind: .split, sideBySide: true, line: 0.01), PairLayout(kind: .copies, sideBySide: true, line: 0.5)] {
            #expect(throws: StyleLearningError.self) {
                try StyleLearning.learn(pixels, width: width, height: height, layout: layout, beforeFirst: true)
            }
        }
    }

    @Test func adaptingMovesAFlatPhotoUpAndLeavesAnEqualStartAlone() throws {
        let normal = try #require(try StyleAdapter.measure(picture(width, height) { scene($0, $1) }, width: width, height: height))
        let flat = try #require(try StyleAdapter.measure(picture(width, height) { x, y in
            let c = scene(x, y), grey = RGB(repeating: simd_dot(c, RGB(0.2126, 0.7152, 0.0722))), middle = RGB(repeating: 0.5)
            return middle + (grey + (c - grey) * 0.4 - middle) * 0.5
        }, width: width, height: height))
        #expect(StyleAdapter.move(from: normal, to: normal) == .none)
        let up = StyleAdapter.move(from: flat, to: normal), down = StyleAdapter.move(from: normal, to: flat)
        #expect(up.contrast > 1.05 && up.saturation > 1.05)
        #expect(down.contrast < 0.95 && down.saturation < 0.95)
        #expect(abs(up.exposureEV) <= 1 && up.contrast <= exp(0.5) && up.saturation <= exp(1.2))
        // The flat picture has no real black, so the curve moves toward and away from it.
        #expect(up.black < 0 && down.black > 0.02 && abs(up.black) <= 0.2 && down.black <= 0.2)
        let plain = [0, 0.25, 0.5, 0.75, 1]
        #expect(StyleAdapter.Move.none.curve(from: plain) == plain)
        var lifted = down
        lifted.lift = 0.2
        for move in [up, down, lifted] {
            let curve = move.curve(from: plain)
            #expect(zip(curve, curve.dropFirst()).allSatisfy { $0 <= $1 } && curve[0] >= 0 && curve[4] <= 1, "\(curve)")
        }
        #expect(lifted.curve(from: plain)[0] > down.curve(from: plain)[0] + 0.1)
        // Darks are only lifted on a photo that is darker than the style's own picture.
        #expect(StyleAdapter.liftLimit(for: normal, style: normal) == 0 && StyleAdapter.liftLimit(for: flat, style: normal) == 0)
        #expect(StyleAdapter.liftLimit(for: normal, style: flat) > 0.1)
        let stored = try JSONEncoder().encode(normal)
        #expect(try JSONDecoder().decode(StyleAdapter.Measurement.self, from: stored) == normal)
        #expect(throws: StyleLearningError.self) { try StyleAdapter.Measurement(values: [1, 2]) }
    }
}
