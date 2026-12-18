import Foundation
import Testing
import ThemeGradeContracts
@testable import ThemeGradeCore

/// N33: noise reduction, added effects, crop and sizes, on pixels alone.
struct PhotoFinishTests {
    /// A repeatable bell-shaped number with spread 1 (Box–Muller from a small generator).
    private struct Noise {
        var state: UInt64
        mutating func uniform() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        mutating func normal() -> Double { (-2 * log(uniform())).squareRoot() * cos(2 * .pi * uniform()) }
    }

    /// Soft gradients with three sharp-edged blocks; the edges are at x = 128, 256 and 384.
    private func clean(width: Int = 512, height: Int = 384) -> [Float] {
        var rgba = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / Double(width), v = Double(y) / Double(height)
                var r = 0.25 + 0.2 * u, g = 0.3 + 0.2 * v, b = 0.35
                if x >= 128 && x < 256 { r += 0.4 }
                if x >= 256 && x < 384 { g += 0.35; b -= 0.2 }
                let i = 4 * (y * width + x)
                rgba[i] = Float(r); rgba[i + 1] = Float(g); rgba[i + 2] = Float(b)
            }
        }
        return rgba
    }

    /// N33-T05: at the middle strength, at least half the noise power goes and edges stay at least 90% as sharp.
    @Test func noiseReductionRemovesNoiseAndKeepsEdges() {
        let width = 512, height = 384
        let original = clean()
        var noise = Noise(state: 7)
        var noisy = original
        for i in stride(from: 0, to: noisy.count, by: 4) { for c in 0..<3 { noisy[i + c] += Float(0.03 * noise.normal()) } }
        let measured = PhotoFinish.noiseLevel(noisy, width: width, height: height)
        let reduced = PhotoFinish.reduceNoise(noisy, width: width, height: height, strength: 0.5)
        func power(_ a: [Float]) -> Double {
            var total = 0.0, n = 0
            for i in stride(from: 0, to: a.count, by: 4) { for c in 0..<3 { let d = Double(a[i + c] - original[i + c]); total += d * d; n += 1 } }
            return total / Double(n)
        }
        let before = power(noisy), after = power(reduced)
        func step(_ a: [Float], _ edge: Int) -> Double {
            var total = 0.0
            for y in 8..<(height - 8) {
                for c in 0..<3 { total += abs(Double(a[4 * (y * width + edge) + c] - a[4 * (y * width + edge - 1) + c])) }
            }
            return total
        }
        let kept = [128, 256, 384].map { step(reduced, $0) / step(original, $0) }
        print("N33-T05 noise measured \(measured) (brightness), power \(before) to \(after) (\(after / before)), edges kept \(kept)")
        #expect(after <= 0.5 * before)
        #expect(kept.allSatisfy { $0 >= 0.9 })
        // Off is the original exactly, and the removed view is grey where nothing changed.
        #expect(PhotoFinish.reduceNoise(noisy, width: width, height: height, strength: 0) == noisy)
        let grey = PhotoFinish.removed(before: original, after: original)
        #expect(stride(from: 0, to: grey.count, by: 4).allSatisfy { grey[$0] == 0.5 && grey[$0 + 1] == 0.5 && grey[$0 + 2] == 0.5 })
    }

    /// N33-T06: off changes nothing; grain repeats; glow comes only from what is brighter than its threshold.
    @Test func effectsAddOnlyWhatTheySay() {
        let width = 320, height = 200
        var dim = [Float](repeating: 1, count: width * height * 4)
        for i in stride(from: 0, to: dim.count, by: 4) { dim[i] = 0.6; dim[i + 1] = 0.55; dim[i + 2] = 0.5 }
        #expect(PhotoFinish.addEffects(dim, width: width, height: height, finish: FinishV1(), seed: 1) == dim)
        #expect(PhotoFinish.addEffects(dim, width: width, height: height, finish: FinishV1(noise: 0.7), seed: 1) == dim)
        // Nothing above the threshold: glow adds nothing.
        #expect(PhotoFinish.addEffects(dim, width: width, height: height, finish: FinishV1(glow: 1), seed: 1) == dim)
        // A bright spot: its neighbours get lighter, nothing gets darker, and far away nothing changes.
        var spot = dim
        for y in 95..<105 { for x in 155..<165 { let i = 4 * (y * width + x); spot[i] = 1; spot[i + 1] = 1; spot[i + 2] = 1 } }
        let glowing = PhotoFinish.addEffects(spot, width: width, height: height, finish: FinishV1(glow: 1), seed: 1)
        #expect(zip(glowing, spot).allSatisfy { $0 >= $1 })
        #expect(glowing[4 * (100 * width + 150)] > spot[4 * (100 * width + 150)])
        #expect(glowing[4 * (5 * width + 5)] == spot[4 * (5 * width + 5)])
        // Grain repeats for one photo and differs for another.
        let grain = FinishV1(grain: 0.6)
        let first = PhotoFinish.addEffects(dim, width: width, height: height, finish: grain, seed: 42)
        #expect(first == PhotoFinish.addEffects(dim, width: width, height: height, finish: grain, seed: 42))
        #expect(first != PhotoFinish.addEffects(dim, width: width, height: height, finish: grain, seed: 43))
        // Soft highlights leave everything below the knee alone and bring white down.
        let soft = PhotoFinish.addEffects([0.5, 0.5, 0.5, 1, 1, 1, 1, 1], width: 2, height: 1, finish: FinishV1(soft: 1), seed: 0)
        #expect(soft[0] == 0.5 && soft[4] < 1 && soft[4] > 0.9)
    }

    /// N33-T03: every shape is exact within a pixel, a turn leaves no empty corner, and sizes give the stated edge.
    @Test func cropsAndSizes() {
        let width = 3000, height = 2000
        for (w, h) in [(9, 16), (4, 5), (1, 1), (16, 9)] {
            for angle in [0.0, 7.5, -45, 45] {
                for (x, y) in [(0.5, 0.5), (0.0, 0.0), (1.0, 0.3)] {
                    let frame = FrameV1(aspectWidth: w, aspectHeight: h, angle: angle, centreX: x, centreY: y, scale: 0.8)
                    let crop = PhotoFrame.crop(width: width, height: height, frame: frame)
                    #expect(crop.corners.allSatisfy { $0.x >= -0.01 && $0.x <= Double(width) + 0.01 && $0.y >= -0.01 && $0.y <= Double(height) + 0.01 },
                            "\(w):\(h) at \(angle)°")
                    let ow = Int(crop.width.rounded()), oh = Int(crop.height.rounded())
                    #expect(abs(Double(ow) - Double(oh) * Double(w) / Double(h)) <= 1, "\(w):\(h) is \(ow) × \(oh)")
                }
            }
        }
        #expect(PhotoSize.web.dimensions(width: 3000, height: 2000).map { max($0.0, $0.1) } == 2048)
        #expect(PhotoSize.instagram.dimensions(width: 1600, height: 2000)?.0 == 1080)
        #expect(PhotoSize.youtube.dimensions(width: 1920, height: 1080)?.0 == 1280)
        #expect(PhotoSize.web.dimensions(width: 1000, height: 800) == nil)
        // Pixels: a small photo cropped to 1:1 and turned, then sized.
        var rgba = [Float](repeating: 1, count: 300 * 200 * 4)
        for y in 0..<200 { for x in 0..<300 { rgba[4 * (y * 300 + x)] = Float(x) / 300 } }
        let cropped = PhotoFrame.apply(rgba, width: 300, height: 200, frame: FrameV1(aspectWidth: 1, aspectHeight: 1, angle: 10))
        #expect(abs(cropped.width - cropped.height) <= 1 && cropped.rgba.count == cropped.width * cropped.height * 4)
    }
}
