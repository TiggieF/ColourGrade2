import ThemeGradeContracts
import XCTest
@testable import ThemeGradeCore

final class PhotoDetailTests: XCTestCase {
    private func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    private func encoded(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }

    /// Dark and light shapes with hard edges, softened in linear light the way a lens does it, with optional noise.
    private func photo(_ width: Int, _ height: Int, blur: Double, noise: Double = 0, shift: Int = 0) -> [Float] {
        var light = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let block = ((x + shift) / 23 * 7 + y / 19 * 13) % 11
                light[y * width + x] = linear(0.25 + 0.05 * Double(block))
            }
        }
        if blur > 0 {
            let radius = Int(4 * blur) + 1, line = (-radius...radius).map { exp(-Double($0 * $0) / (2 * blur * blur)) }
            let total = line.reduce(0, +)
            for across in [true, false] {
                let before = light
                before.withUnsafeBufferPointer { from in
                    for y in 0..<height {
                        for x in 0..<width {
                            var sum = 0.0
                            for (k, weight) in line.enumerated() {
                                let i = across ? min(width - 1, max(0, x + k - radius)) : x
                                let j = across ? y : min(height - 1, max(0, y + k - radius))
                                sum += from[j * width + i] * weight
                            }
                            light[y * width + x] = sum / total
                        }
                    }
                }
            }
        }
        var state: UInt64 = 7
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        return light.flatMap { value -> [Float] in
            let grain = noise == 0 ? 0 : noise * (-2 * log(max(1e-12, random()))).squareRoot() * cos(2 * .pi * random())
            let v = min(1, max(0, encoded(value) + grain))
            return [Float(v), Float(v * 0.9), Float(v * 0.75), 1]
        }
    }

    private func detail(_ rgba: [Float], _ width: Int, _ height: Int, sharpness: Double = 1, texture: Double = 0) throws -> DetailV1 {
        let reading = try PhotoDetail.measure(rgba, width: width, height: height)
        return DetailV1(sharpness: sharpness, texture: texture, blur: reading.blur, edge: max(width, height),
                        grain: reading.grain, noise: reading.noise)
    }

    private func distance(_ a: [Float], _ b: [Float]) -> Double {
        (zip(a, b).reduce(0) { $0 + pow(Double($1.0 - $1.1), 2) } / Double(a.count)).squareRoot()
    }

    func testMeasuresBlurAndComesCloserToTheSharpPhoto() throws {
        let (w, h) = (420, 300), sharp = photo(w, h, blur: 0)
        // Perfectly hard edges, as in a screenshot, must not be taken for a slight blur.
        XCTAssertEqual(try PhotoDetail.measure(sharp, width: w, height: h).blur, 0)
        var last = 0.5
        for sigma in [0.8, 1.2, 1.8] {
            let soft = photo(w, h, blur: sigma), found = try detail(soft, w, h)
            XCTAssertEqual(found.blur, sigma, accuracy: 0.35, "at \(sigma)")
            XCTAssertGreaterThan(found.blur, last)
            last = found.blur
            let result = try PhotoDetail.apply(found, to: soft, width: w, height: h)
            XCTAssertLessThan(distance(result, sharp), 0.85 * distance(soft, sharp), "at \(sigma)")
        }
    }

    func testASharpPhotoIsReturnedUnchanged() throws {
        let (w, h) = (300, 200), sharp = photo(w, h, blur: 0), soft = photo(w, h, blur: 1.2)
        XCTAssertEqual(try PhotoDetail.apply(detail(sharp, w, h), to: sharp, width: w, height: h), sharp)
        XCTAssertEqual(try PhotoDetail.apply(detail(soft, w, h, sharpness: 0), to: soft, width: w, height: h), soft)
    }

    func testGrainIsNotRaised() throws {
        // One tone with grain has nothing to sharpen, whatever blur is claimed for it.
        let (w, h) = (320, 320)
        var state: UInt64 = 99
        let flat = (0..<(w * h)).flatMap { _ -> [Float] in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let v = 0.45 + 0.05 * (Float(state >> 40) / 16_777_216 - 0.5)
            return [v, v, v, 1]
        }
        let reading = try PhotoDetail.measure(flat, width: w, height: h)
        XCTAssertEqual(reading.grain, 0.05 / 12.0.squareRoot(), accuracy: 0.002)
        let settings = DetailV1(sharpness: 1, texture: 0.5, blur: 1.2, edge: w, grain: reading.grain, noise: reading.noise)
        let result = try PhotoDetail.apply(settings, to: flat, width: w, height: h)
        func spread(_ p: [Float]) -> Double {
            let v = stride(from: 0, to: p.count, by: 4).map { Double(p[$0]) }, mean = v.reduce(0, +) / Double(v.count)
            return (v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(v.count)).squareRoot()
        }
        XCTAssertLessThan(spread(result), 1.1 * spread(flat))
    }

    func testHueAndTransparencyStayAndOutlinesAreLimited() throws {
        let (w, h) = (420, 300)
        var soft = photo(w, h, blur: 1.2)
        for i in stride(from: 3, to: soft.count, by: 8) { soft[i] = 0.5 }
        let result = try PhotoDetail.apply(detail(soft, w, h, texture: 1), to: soft, width: w, height: h)
        let sharp = photo(w, h, blur: 0)
        let highest = stride(from: 0, to: sharp.count, by: 4).map { sharp[$0] }.max() ?? 0
        for i in stride(from: 0, to: soft.count, by: 4) {
            XCTAssertEqual(result[i + 3], soft[i + 3])
            XCTAssertLessThan(result[i], highest + 0.08)
            let before = linear(Double(soft[i + 2])) / linear(Double(soft[i])), after = linear(Double(result[i + 2])) / linear(Double(result[i]))
            XCTAssertEqual(before, after, accuracy: 0.002)
        }
    }

    func testTilesLeaveNoSeams() throws {
        // The same picture moved by 100 pixels falls on other tiles and must give the same result.
        let (w, h) = (900, 540), a = photo(w, h, blur: 1.2, shift: 100), b = photo(w, h, blur: 1.2)
        let settings = DetailV1(sharpness: 1, texture: 0.5, blur: 1.2, edge: w, grain: 0.002, noise: Array(repeating: 0.002, count: 8))
        let one = try PhotoDetail.apply(settings, to: a, width: w, height: h)
        let two = try PhotoDetail.apply(settings, to: b, width: w, height: h)
        var largest: Float = 0
        for y in 40..<(h - 40) {
            for x in 40..<(w - 140) { largest = max(largest, abs(one[4 * (y * w + x)] - two[4 * (y * w + x + 100)])) }
        }
        XCTAssertLessThan(largest, 1e-4)
    }

    func testASmallerCopyGetsLessAndSmallPhotosWork() throws {
        // At a third of the size, 0.8 pixels of blur are gone, so there is nothing left to sharpen.
        let (w, h) = (300, 200), soft = photo(w, h, blur: 0.8)
        var settings = DetailV1(sharpness: 1, texture: 0, blur: 0.8, edge: 900, grain: 0.001, noise: Array(repeating: 0.001, count: 8))
        XCTAssertEqual(try PhotoDetail.apply(settings, to: soft, width: w, height: h), soft)
        settings.texture = 1
        for (w, h) in [(1, 1), (3, 200), (200, 3), (17, 15)] {
            let tiny = photo(w, h, blur: 0)
            XCTAssertEqual(try PhotoDetail.measure(tiny, width: w, height: h).blur, 0)
            let result = try PhotoDetail.apply(settings, to: tiny, width: w, height: h)
            XCTAssertEqual(result.count, tiny.count)
            XCTAssertTrue(result.allSatisfy { $0.isFinite && (0...1).contains($0) })
        }
        XCTAssertThrowsError(try PhotoDetail.measure([], width: 0, height: 0))
        XCTAssertThrowsError(try PhotoDetail.apply(settings, to: soft, width: w + 1, height: h))
    }

    func testTheFilterKeepsBrightnessAndIsBounded() {
        for sigma in [0.3, 1.0, 2.0, 3.0] {
            for noise in [0.03, 0.1, 1.0] {
                let kernel = PhotoDetail.restoring(sigma, noise: noise), side = 2 * kernel.radius + 1
                XCTAssertEqual(kernel.values.reduce(0, +), 1, accuracy: 1e-4)
                XCTAssertEqual(kernel.values.count, side * side)
                for frequency in stride(from: 0.0, through: 0.5, by: 0.05) {
                    let gain = (0..<side).reduce(0.0) { sum, x in
                        sum + (0..<side).reduce(0.0) { $0 + Double(kernel.values[$1 * side + x]) } * cos(2 * .pi * frequency * Double(x - kernel.radius))
                    }
                    XCTAssertLessThan(abs(gain), 6, "sigma \(sigma), noise \(noise), frequency \(frequency)")
                }
            }
        }
    }
}
