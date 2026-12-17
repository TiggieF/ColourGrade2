import Foundation
import Testing
@testable import ThemeGradeMasks

/// N18: the shapes an area can have, and the sky outline.
struct PhotoAreaTests {
    private func value(_ plane: MaskPlane, _ x: Int, _ y: Int) -> Double {
        Double(plane.samples[y * plane.size.width + x]) / 65535
    }

    @Test func aLineIsFullHalfAndNothingAtItsThreeLines() throws {
        let size = try MaskRasterSize(width: 512, height: 341)
        // Down, across and at an angle, on a photo that isn't square.
        for (start, end) in [(MaskPoint(x: 0.5, y: 0.2), MaskPoint(x: 0.5, y: 0.8)),
                             (MaskPoint(x: 0.9, y: 0.5), MaskPoint(x: 0.1, y: 0.5)),
                             (MaskPoint(x: 0.2, y: 0.3), MaskPoint(x: 0.7, y: 0.75))] {
            let plane = try PhotoArea(kind: .line, start: start, end: end).plane(size: size)
            let middle = MaskPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            #expect(abs(plane.coverage(at: start) - 1) <= 0.005)
            #expect(abs(plane.coverage(at: middle) - 0.5) <= 0.005)
            #expect(abs(plane.coverage(at: end)) <= 0.005)
            // Along the drag it only ever falls, and no step is larger than the steepest part of the curve.
            let length = hypot((end.x - start.x) * 512, (end.y - start.y) * 341)
            var last = 1.0
            for n in 0...400 {
                let t = Double(n) / 400
                let now = plane.coverage(at: MaskPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
                #expect(now <= last + 1e-4 && last - now <= 1.6 / 400 + 1.6 / length)
                last = now
            }
        }
        // At right angles to the drag nothing changes.
        let down = try PhotoArea(kind: .line, start: MaskPoint(x: 0.5, y: 0.2), end: MaskPoint(x: 0.5, y: 0.8)).plane(size: size)
        for y in [80, 170, 260] { #expect((0..<512).allSatisfy { value(down, $0, y) == value(down, 0, y) }) }
    }

    @Test func anOvalFadesOnlyAcrossItsSoftEdge() throws {
        let size = try MaskRasterSize(width: 400, height: 300)
        var area = PhotoArea(kind: .oval, start: MaskPoint(x: 0.5, y: 0.5), end: MaskPoint(x: 0.75, y: 0.8), softness: 0.4)
        let plane = try area.plane(size: size)
        #expect(plane.coverage(at: area.start) == 1)
        #expect(plane.coverage(at: MaskPoint(x: 0.5 + 0.25 * 0.55, y: 0.5)) == 1)
        #expect(abs(plane.coverage(at: MaskPoint(x: 0.5 + 0.25 * 0.8, y: 0.5)) - 0.5) < 0.02)
        #expect(plane.coverage(at: MaskPoint(x: 0.77, y: 0.5)) == 0 && plane.coverage(at: MaskPoint(x: 0.5, y: 0.82)) == 0)
        // The hardest edge still blends over a couple of samples.
        area.softness = 0
        let hard = try area.plane(size: size)
        #expect(hard.samples.contains { $0 > 0 && $0 < 65535 })
        area.inverted = true
        let outside = try area.plane(size: size)
        #expect(zip(hard.samples, outside.samples).allSatisfy { Int($0) + Int($1) == 65535 })
    }

    @Test func shapesKeepToTheSkyOrAroundTheSubject() throws {
        let size = try MaskRasterSize(width: 40, height: 20)
        let left = try MaskPlane(size: size, samples: (0..<800).map { $0 % 40 < 20 ? 65535 : 0 })
        var line = PhotoArea(kind: .line, start: MaskPoint(x: 0.5, y: 0), end: MaskPoint(x: 0.5, y: 1), limit: .sky)
        #expect(line.needs == [.sky])
        let sky = try line.plane(size: size, found: [.sky: left])
        #expect(value(sky, 5, 0) > 0.98 && value(sky, 30, 0) == 0)
        line.limit = .subjectExcluded
        let around = try line.plane(size: size, found: [.subject: left])
        #expect(value(around, 5, 0) == 0 && value(around, 30, 0) > 0.98)
        #expect(throws: MaskRasterError.self) { try line.plane(size: size) }
        // Background is everything but the subject, and needs the same thing found.
        let background = PhotoArea(kind: .background)
        #expect(background.needs == [.subject])
        #expect(try value(background.plane(size: size, found: [.subject: left]), 5, 5) == 0)
    }

    @Test func anAreaIsSavedAndReadBackExactly() throws {
        let areas = [PhotoArea(kind: .sky), PhotoArea(kind: .person, inverted: true, person: 2),
                     PhotoArea(kind: .line, start: MaskPoint(x: 0.123456789, y: 0), end: MaskPoint(x: 1, y: 0.7), limit: .sky),
                     PhotoArea(kind: .oval, start: MaskPoint(x: 0.5, y: 0.5), end: MaskPoint(x: 0.6, y: 0.9), softness: 0.35)]
        for area in areas {
            #expect(try JSONDecoder().decode(PhotoArea.self, from: JSONEncoder().encode(area)) == area)
        }
        // A shape without any size, or from a newer version, is refused instead of guessed.
        var flat = areas[3]
        flat.end = flat.start
        #expect(throws: (any Error).self) { try JSONDecoder().decode(PhotoArea.self, from: JSONEncoder().encode(flat)) }
        let text = String(decoding: try JSONEncoder().encode(areas[0]), as: UTF8.self).replacingOccurrences(of: "sky", with: "water")
        #expect(throws: (any Error).self) { try JSONDecoder().decode(PhotoArea.self, from: Data(text.utf8)) }
    }

    @Test func aLineCanBeSetByNumbers() {
        var area = PhotoArea(kind: .line)
        for degrees in [-135.0, -20, 0, 45, 90, 170] {
            area.setLine(middle: MaskPoint(x: 0.4, y: 0.6), length: 0.5, degrees: degrees, aspect: 1.5)
            let now = area.line(aspect: 1.5)
            #expect(abs(now.middle.x - 0.4) < 1e-9 && abs(now.middle.y - 0.6) < 1e-9)
            #expect(abs(now.length - 0.5) < 1e-9 && abs(now.degrees - degrees) < 1e-9)
        }
        area.setLine(middle: MaskPoint(x: 0.5, y: 0.5), length: 0.4, degrees: 0, aspect: 2)
        #expect(area.start.y < area.end.y && abs(area.start.x - area.end.x) < 1e-12)
    }

    @Test func leavingOutAPartAlsoClearsTheSamplesBesideIt() throws {
        let size = try MaskRasterSize(width: 9, height: 9)
        let all = try MaskPlane(size: size, samples: Array(repeating: 65535, count: 81))
        var one = [UInt16](repeating: 0, count: 81)
        one[4 * 9 + 4] = 1
        let spot = try MaskPlane(size: size, samples: one), kept = try all.leavingOut(spot)
        #expect(kept.samples.filter { $0 == 0 }.count == 9)
        #expect(try all.touches(spot) && !kept.touches(spot))
        // Nowhere does interpolation give both planes any coverage.
        for n in 0..<2500 {
            let point = MaskPoint(x: (Double(n % 50) + 0.5) / 50, y: (Double(n / 50) + 0.5) / 50)
            #expect(kept.coverage(at: point) == 0 || spot.coverage(at: point) == 0)
        }
        #expect(all.share == 1 && spot.centre == MaskPoint(x: 0.5, y: 0.5))
    }

    // MARK: - Sky

    /// A blue sky that lightens toward a hilly horizon, over textured ground, with a tree against the sky.
    private func scene(width: Int = 360, height: Int = 240) -> (rgba: [UInt8], sky: [Bool]) {
        var rgba = [UInt8](repeating: 255, count: width * height * 4), sky = [Bool](repeating: false, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let horizon = 120 + 14 * sin(Double(x) / 40), i = y * width + x
                let tree = abs(x - 250) < 9 && y > 70 || hypot(Double(x - 250), Double(y - 66)) < 22
                sky[i] = Double(y) < horizon && !tree
                let grain = Double((x * 7919 + y * 104_729) % 61) - 30
                let colour: (Double, Double, Double) = sky[i] ? (95 + Double(y) * 0.6, 150 + Double(y) * 0.45, 225)
                    : tree ? (35 + grain * 0.3, 55 + grain * 0.4, 25) : (112 + grain, 96 + grain * 0.9, 58 + grain * 0.6)
                rgba[4 * i] = UInt8(colour.0)
                rgba[4 * i + 1] = UInt8(colour.1)
                rgba[4 * i + 2] = UInt8(colour.2)
            }
        }
        return (rgba, sky)
    }

    private func hints(width: Int, height: Int, sky: Bool) -> [SkyHint] {
        let grid = SkyFinder.squares(width: width, height: height)
        return grid.rows.flatMap { y in
            grid.columns.map { _ in
                let down = (Double(y) + Double(grid.side) / 2) / Double(height)
                return sky && down < 0.5 ? SkyHint(sky: 0.9, ground: down < 0.35 ? 0.05 : 0.4) : SkyHint(sky: 0.01, ground: 0.7)
            }
        }
    }

    @Test func theSkyOutlineFollowsTheHorizonAndLeavesOutATree() throws {
        let (rgba, sky) = scene(), size = try MaskRasterSize(width: 360, height: 240)
        let plane = try #require(try SkyFinder.find(rgba: rgba, width: 360, height: 240, hints: hints(width: 360, height: 240, sky: true),
                                                    subject: nil, size: size))
        let right = zip(plane.samples, sky).filter { ($0 > 32767) == $1 }.count
        #expect(Double(right) / Double(sky.count) > 0.97)
        #expect(value(plane, 250, 64) < 0.2 && value(plane, 60, 30) > 0.98 && value(plane, 60, 200) == 0)
        // The same photo always gives the same outline.
        let again = try SkyFinder.find(rgba: rgba, width: 360, height: 240, hints: hints(width: 360, height: 240, sky: true), subject: nil, size: size)
        #expect(again?.sha256 == plane.sha256)
    }

    @Test func aPhotoWithoutSkyGetsNone() throws {
        var (rgba, _) = scene()
        for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 2] > 200 { (rgba[i], rgba[i + 1], rgba[i + 2]) = (70, 92, 48) }
        let plane = try SkyFinder.find(rgba: rgba, width: 360, height: 240, hints: hints(width: 360, height: 240, sky: false),
                                       subject: nil, size: MaskRasterSize(width: 360, height: 240))
        #expect(plane?.share == nil)
        #expect(throws: MaskRasterError.self) {
            try SkyFinder.find(rgba: rgba, width: 360, height: 240, hints: [], subject: nil, size: MaskRasterSize(width: 360, height: 240))
        }
    }
}
