import CoreGraphics
import CryptoKit
import Foundation
import simd
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
@testable import ThemeGrade

/// N25's pass marks on real photos, through the app's own measurement, fit, groups and marks.
///
/// An "event" is twelve framings of one photo: the same light, different subject in each. Known shifts of exposure,
/// warmth and tint are put on some; the right answer is each photo without its shift. The photos are the scene test's
/// (shipped with macOS, listed in tools/evaluation/match_scenes_photos.json) and the free CC0 photos of
/// free_photos.json. Only the held-out ones, fixed by name before anything was tuned, are scored. The settings were
/// chosen on the development photos with a Python copy of the method.
///
///   THEMEGRADE_N25_EVALUATION=report.json THEMEGRADE_N25_FREE=folder \
///     swift test -c release -Xswiftc -enable-testing --filter EvenOutEvaluation
@MainActor
struct EvenOutEvaluation {
    static let set = 12

    struct Photo {
        let name: String
        let picture: StillImage
    }

    static func photos(heldOut: Bool = true) throws -> [Photo] {
        let tools = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../../tools/evaluation")
        var result: [Photo] = []
        func open(_ url: URL) -> StillImage? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            if let picture = try? StillMedia.open(data, declareSRGB: true) { return picture.preview(maxEdge: 900) }
            guard let converted = (try? StillMedia.convert(data, declareSRGB: true, fileExtension: url.pathExtension)) ?? nil else { return nil }
            return (try? converted.image())?.preview(maxEdge: 900)
        }
        let system = try JSONSerialization.jsonObject(with: Data(contentsOf: tools.appending(path: "match_scenes_photos.json"))) as? [[String: Any]] ?? []
        for photo in system where photo["held_out"] as? Bool == heldOut {
            if let path = photo["path"] as? String, let picture = open(URL(fileURLWithPath: path)) {
                result.append(Photo(name: photo["name"] as? String ?? path, picture: picture))
            }
        }
        if let folder = ProcessInfo.processInfo.environment["THEMEGRADE_N25_FREE"] {
            let free = try JSONSerialization.jsonObject(with: Data(contentsOf: tools.appending(path: "free_photos.json"))) as? [[String: Any]] ?? []
            for photo in free where photo["held_out"] as? Bool == heldOut {
                guard let name = photo["name"] as? String else { continue }
                let file = Seeded.hex(name) + ".jpg"
                if let picture = open(URL(fileURLWithPath: folder).appending(path: file)) { result.append(Photo(name: "free: " + name, picture: picture)) }
            }
        }
        return result
    }

    static func crop(_ picture: StillImage, _ x: Int, _ y: Int, _ w: Int, _ h: Int) throws -> StillImage {
        var out: [Float] = []
        out.reserveCapacity(w * h * 4)
        for row in y..<(y + h) {
            let start = (row * picture.width + x) * 4
            out += picture.rgba[start..<(start + w * 4)]
        }
        return try StillMedia.open(try StillMedia.encode(out, width: w, height: h, preset: .png), declareSRGB: true).preview(maxEdge: EvenOutMeasure.edge)
    }

    static func framings(_ photo: Photo) throws -> [StillImage] { try framed(photo).map(\.image) }

    /// Twelve crops of the photo, and where each came from.
    static func framed(_ photo: Photo) throws -> [(image: StillImage, rect: SIMD4<Double>)] {
        var random = Seeded(name: photo.name)
        return try (0..<set).map { _ in
            let share = random.uniform(0.5, 0.85)
            let w = Int(Double(photo.picture.width) * share), h = Int(Double(photo.picture.height) * share)
            let x = Int(random.unit() * Double(photo.picture.width - w)), y = Int(random.unit() * Double(photo.picture.height - h))
            return (try crop(photo.picture, x, y, w, h), SIMD4(Double(x), Double(y), Double(w), Double(h)))
        }
    }

    /// How pairing does on development photos, against where each crop really came from.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_N25_PAIRS"] != nil))
    func pairsOnDevelopmentPhotos() throws {
        let renderer = try ColorRenderer(backend: .cpu)
        let count = Int(ProcessInfo.processInfo.environment["THEMEGRADE_N25_PAIRS"] ?? "") ?? 3
        let name = ProcessInfo.processInfo.environment["THEMEGRADE_N25_PAIRS_NAME"]
        let photos = try Self.photos(heldOut: false).filter { name == nil || $0.name.contains(name!) }
        var found = 0, missed = 0, wrong = 0, errors: [Double] = []
        for photo in photos.prefix(count) {
            let framed = try Self.framed(photo)
            let looks = try framed.map { try EvenOutMeasure.look($0.image, grade: PhotoGrade(recipe: EvenOutAppTests.recipe(.zero)),
                                                                 ops: .identity, renderer: renderer) }
            for i in 0..<Self.set {
                for j in (i + 1)..<min(Self.set, i + 5) {
                    let a = framed[i].rect, b = framed[j].rect
                    let si = Double(looks[i].width) / a.z, sj = Double(looks[j].width) / b.z
                    let overlapW = max(0, min(a.x + a.z, b.x + b.z) - max(a.x, b.x)), overlapH = max(0, min(a.y + a.w, b.y + b.w) - max(a.y, b.y))
                    let share = overlapW * overlapH / (a.z * a.w)
                    let trueZoom = si / sj
                    let result = EvenOutMeasure.match(looks[i], looks[j])
                    let line = result.tried.map { String(format: "z%.2f c%.2f s%.3f n%d g%+.2f", $0.placement.zoom, $0.placement.score, $0.spread,
                                                         $0.count, $0.gap.x) }.joined(separator: " | ")
                    if let best = result.best {
                        let error = simd_length(best.gap)
                        errors.append(error)
                        if error > 0.1 { wrong += 1 } else { found += 1 }
                        print(String(format: "PAIR %@ %d-%d overlap %.2f zoom %.2f → z%.2f c%.2f s%.3f err %.3f", photo.name, i, j, share, trueZoom,
                                     best.placement.zoom, best.placement.score, best.spread, error))
                    } else {
                        missed += 1
                        print(String(format: "PAIR %@ %d-%d overlap %.2f zoom %.2f → none :: %@", photo.name, i, j, share, trueZoom, line))
                    }
                }
            }
        }
        print("PAIRS found \(found), wrong \(wrong), missed \(missed), median error \(errors.isEmpty ? 0 : EvenOut.median(errors))")
    }

    static func render(_ image: StillImage, _ controls: SIMD3<Double>, _ renderer: ColorRenderer) throws -> [SIMD3<Double>] {
        EvenOutMeasure.linear(try PhotoGrade(recipe: EvenOutAppTests.recipe(controls)).render(image, renderer: renderer))
    }

    static func error(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double {
        zip(a, b).reduce(0) { $0 + ciede2000(OverviewColour.lab($1.0), OverviewColour.lab($1.1)) } / Double(a.count)
    }

    static func average(_ pixels: [SIMD3<Double>]) -> SIMD3<Double> { OverviewColour.lab(pixels.reduce(.zero, +) / Double(pixels.count)) }

    /// The Overview's groups for a set: by colour, then joined where photos show the same things; or one group.
    static func groups(_ images: [StillImage], _ starts: [SIMD3<Double>], ids: [UUID], renderer: ColorRenderer) throws
        -> (groups: [[UUID]], colours: [UUID: SIMD3<Double>], matched: MatchedOddOnes.Result) {
        var colours: [UUID: SIMD3<Double>] = [:], photos: [MatchedOddOnes.Photo] = []
        for (id, (image, start)) in zip(ids, zip(images, starts)) {
            let rgba = try PhotoGrade(recipe: EvenOutAppTests.recipe(start)).render(image, renderer: renderer)
            colours[id] = GradedTiles.averageLab(rgba)
            photos.append(MatchedOddOnes.Photo(id: id, key: id.uuidString,
                                               picture: try StillMedia.displayImage(rgba, width: image.width, height: image.height)))
        }
        let byColour = ProcessInfo.processInfo.environment["THEMEGRADE_N25_GROUPS"] != "off" ? OverviewGroups.groups(ids, colours: colours) : [ids]
        let matched = MatchedOddOnes.measure(photos, groups: byColour, known: [:])
        return (OverviewGroups.merged(byColour, links: Set(matched.links.keys)), colours, matched)
    }

    /// Even Out on one set, the app's way: looks, the Overview's groups, pairs and the fit, one group at a time.
    static func evenOut(_ images: [StillImage], _ starts: [SIMD3<Double>], fixed: [Bool], renderer: ColorRenderer) throws -> [SIMD3<Double>] {
        let looks = try zip(images, starts).map { image, start in
            try EvenOutMeasure.look(image, grade: PhotoGrade(recipe: EvenOutAppTests.recipe(start)),
                                    ops: EvenOutAppTests.recipe(start).globalOps, renderer: renderer)
        }
        let ids = images.map { _ in UUID() }
        var result = starts
        for group in try groups(images, starts, ids: ids, renderer: renderer).groups {
            let members = group.compactMap { ids.firstIndex(of: $0) }
            guard members.contains(where: { fixed[$0] }) else { continue }
            let change = EvenOutMeasure.changes(members.map { looks[$0] }, fixed: members.map { fixed[$0] }).changes
            for (k, index) in members.enumerated() {
                let ops = EvenOutMeasure.apply(change[k], to: EvenOutAppTests.recipe(starts[index]).globalOps)
                result[index] = SIMD3(ops.exposureEV, ops.warmth, ops.tint)
            }
        }
        return result
    }

    /// Sharma, Wu and Dalal's first two test pairs.
    @Test func colourDifferenceMatchesThePublishedPairs() {
        #expect(abs(ciede2000(SIMD3(50, 2.6772, -79.7751), SIMD3(50, 0, -82.7485)) - 2.0425) < 1e-4)
        #expect(abs(ciede2000(SIMD3(50, 3.1571, -77.2803), SIMD3(50, 0, -82.7485)) - 2.8615) < 1e-4)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_N25_EVALUATION"] != nil))
    func passMarksOnHeldOutPhotos() async throws {
        let renderer = try ColorRenderer(backend: .cpu)
        let development = ProcessInfo.processInfo.environment["THEMEGRADE_N25_SET"] == "development"
        let photos = try Self.photos(heldOut: !development)
        try #require(!photos.isEmpty)
        var rows: [[String: Any]] = []
        let started = Date()
        for photo in photos {
            var random = Seeded(name: "even " + photo.name)
            let images = try Self.framings(photo)
            let truths = try images.map { try Self.render($0, .zero, renderer) }
            let chosen = Int(random.unit() * Double(Self.set))
            let fixed = (0..<Self.set).map { $0 == chosen }
            var row: [String: Any] = ["photo": photo.name]

            // T01: random shifts on all but the chosen photo.
            let shifts = (0..<Self.set).map { i -> SIMD3<Double> in
                let s = SIMD3(random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-1, 1)) * SIMD3(0.6, 0.3, 0.3)
                return i == chosen ? .zero : s
            }
            let answer = try Self.evenOut(images, shifts, fixed: fixed, renderer: renderer)
            let others = (0..<Self.set).filter { $0 != chosen }
            row["t01_before"] = try others.map { Self.error(try Self.render(images[$0], shifts[$0], renderer), truths[$0]) }.reduce(0, +) / 11
            row["t01_after"] = try others.map { Self.error(try Self.render(images[$0], answer[$0], renderer), truths[$0]) }.reduce(0, +) / 11

            // T02: an even set.
            let still = try Self.evenOut(images, Array(repeating: .zero, count: Self.set), fixed: fixed, renderer: renderer)
            row["t02_moved"] = try (0..<Self.set).map { Self.error(try Self.render(images[$0], still[$0], renderer), truths[$0]) }
                .reduce(0, +) / Double(Self.set)

            // T03: two clear shifts of one control each; marked against their group.
            var starts = Array(repeating: SIMD3<Double>.zero, count: Self.set)
            var shifted: Set<Int> = []
            while shifted.count < 2 { shifted.insert(Int(random.unit() * Double(Self.set))) }
            for i in shifted.sorted() {
                let control = Int(random.unit() * 3)
                let size = control == 0 ? random.uniform(0.5, 0.8) : random.uniform(0.3, 0.5)
                starts[i][control] = size * (random.unit() < 0.5 ? -1 : 1)
            }
            // Marked as the Overview marks: matched pixels between the tiles, the colour rule where nothing matches.
            let ids = images.map { _ in UUID() }
            let found = try Self.groups(images, starts, ids: ids, renderer: renderer)
            let marked = MatchedOddOnes.marks(groups: found.groups, colours: found.colours, matched: found.matched)
            row["t03_found"] = shifted.filter { marked.contains(ids[$0]) }.count
            row["t03_wrong"] = (0..<Self.set).filter { !shifted.contains($0) && marked.contains(ids[$0]) }.count

            // T04: one place over a day, cool morning to warm evening, with two jumps. Noon is chosen.
            let whole = photo.picture.preview(maxEdge: EvenOutMeasure.edge)
            let day = (0..<Self.set).map { n -> SIMD3<Double> in let t = Double(n) / Double(Self.set - 1); return SIMD3(-0.4 + 0.6 * t, -0.35 + 0.7 * t, 0) }
            var jumps: Set<Int> = []
            while jumps.count < 2 { let i = 1 + Int(random.unit() * Double(Self.set - 2)); if i != Self.set / 2 { jumps.insert(i) } }
            var dayStarts = day
            for i in jumps { dayStarts[i] += SIMD3(random.uniform(-1, 1), random.uniform(-1, 1), random.uniform(-1, 1)) * SIMD3(0.5, 0.3, 0.3) }
            let noon = (0..<Self.set).map { $0 == Self.set / 2 }
            let dayAnswer = try Self.evenOut(Array(repeating: whole, count: Self.set), dayStarts, fixed: noon, renderer: renderer)
            let kept = (0..<Self.set).filter { !jumps.contains($0) }
            let warmth = try kept.map { Self.average(try Self.render(whole, dayAnswer[$0], renderer)).z }
            row["t04_order_kept"] = zip(warmth, warmth.dropFirst()).allSatisfy { $0 < $1 }
            // The same by the warmth control, and whether the photo's average colour can show the order at all.
            let controls = kept.map { dayAnswer[$0].y }
            row["t04_control_order_kept"] = zip(controls, controls.dropFirst()).allSatisfy { $0 < $1 }
            let truth = try kept.map { Self.average(try Self.render(whole, day[$0], renderer)).z }
            row["t04_truth_order"] = zip(truth, truth.dropFirst()).allSatisfy { $0 < $1 }
            let range = try Self.average(Self.render(whole, day[Self.set - 1], renderer)).z - Self.average(Self.render(whole, day[0], renderer)).z
            row["t04_range_kept"] = (warmth.last! - warmth.first!) / range
            row["t04_jumps_before"] = try jumps.map { Self.error(try Self.render(whole, dayStarts[$0], renderer), try Self.render(whole, day[$0], renderer)) }.reduce(0, +) / 2
            row["t04_jumps_after"] = try jumps.map { Self.error(try Self.render(whole, dayAnswer[$0], renderer), try Self.render(whole, day[$0], renderer)) }.reduce(0, +) / 2
            rows.append(row)
        }
        func mean(_ key: String) -> Double { rows.compactMap { $0[key] as? Double }.reduce(0, +) / Double(rows.count) }
        let summary: [String: Double] = [
            "photos": Double(rows.count),
            "t01_error_before": mean("t01_before"), "t01_error_after": mean("t01_after"),
            "t01_removed": 1 - mean("t01_after") / mean("t01_before"),
            "t02_moved": mean("t02_moved"), "t02_worst": rows.compactMap { $0["t02_moved"] as? Double }.max() ?? 0,
            "t03_found": Double(rows.compactMap { $0["t03_found"] as? Int }.reduce(0, +)) / Double(2 * rows.count),
            "t03_wrong": Double(rows.compactMap { $0["t03_wrong"] as? Int }.reduce(0, +)) / Double((Self.set - 2) * rows.count),
            "t04_order_kept": Double(rows.filter { $0["t04_order_kept"] as? Bool == true }.count) / Double(rows.count),
            "t04_control_order_kept": Double(rows.filter { $0["t04_control_order_kept"] as? Bool == true }.count) / Double(rows.count),
            "t04_truth_order": Double(rows.filter { $0["t04_truth_order"] as? Bool == true }.count) / Double(rows.count),
            "t04_range_kept": mean("t04_range_kept"),
            "t04_jumps_removed": 1 - mean("t04_jumps_after") / mean("t04_jumps_before"),
            "seconds": Date().timeIntervalSince(started),
        ]
        print(development ? "N25 development:" : "N25 held-out:", summary.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.3f", $0.value))" }.joined(separator: ", "))
        let path = ProcessInfo.processInfo.environment["THEMEGRADE_N25_EVALUATION"] ?? ""
        if path.hasSuffix(".json") {
            try JSONSerialization.data(withJSONObject: ["summary": summary, "rows": rows], options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: path))
        }
    }
}

extension Seeded {
    /// The first 16 hex digits of the name's SHA-256, as free_photos.py names its files.
    static func hex(_ name: String) -> String {
        String(SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
    }
}

/// CIEDE2000 between two CIELAB colours (Sharma, Wu and Dalal, 2005).
func ciede2000(_ first: SIMD3<Double>, _ second: SIMD3<Double>) -> Double {
    let (l1, a1, b1) = (first.x, first.y, first.z), (l2, a2, b2) = (second.x, second.y, second.z)
    let meanC = pow((hypot(a1, b1) + hypot(a2, b2)) / 2, 7)
    let g = 0.5 * (1 - sqrt(meanC / (meanC + pow(25, 7))))
    let a1p = a1 * (1 + g), a2p = a2 * (1 + g)
    let c1 = hypot(a1p, b1), c2 = hypot(a2p, b2)
    func hue(_ a: Double, _ b: Double) -> Double { let h = atan2(b, a) * 180 / .pi; return h < 0 ? h + 360 : h }
    let h1 = hue(a1p, b1), h2 = hue(a2p, b2)
    var turn = h2 - h1
    if c1 * c2 == 0 { turn = 0 } else if turn > 180 { turn -= 360 } else if turn < -180 { turn += 360 }
    let dl = l2 - l1, dc = c2 - c1, dh = 2 * sqrt(c1 * c2) * sin(turn * .pi / 360)
    let light = (l1 + l2) / 2, chroma = (c1 + c2) / 2
    var meanH = h1 + h2
    if c1 * c2 != 0 { meanH = abs(h1 - h2) <= 180 ? (h1 + h2) / 2 : (h1 + h2 + (h1 + h2 < 360 ? 360 : -360)) / 2 }
    let t = 1 - 0.17 * cos((meanH - 30) * .pi / 180) + 0.24 * cos(2 * meanH * .pi / 180)
        + 0.32 * cos((3 * meanH + 6) * .pi / 180) - 0.20 * cos((4 * meanH - 63) * .pi / 180)
    let sl = 1 + 0.015 * pow(light - 50, 2) / sqrt(20 + pow(light - 50, 2)), sc = 1 + 0.045 * chroma, sh = 1 + 0.015 * chroma * t
    let rt = -2 * sqrt(pow(chroma, 7) / (pow(chroma, 7) + pow(25, 7))) * sin(60 * exp(-pow((meanH - 275) / 25, 2)) * .pi / 180)
    return sqrt(max(0, pow(dl / sl, 2) + pow(dc / sc, 2) + pow(dh / sh, 2) + rt * (dc / sc) * (dh / sh)))
}
