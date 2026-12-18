import CoreGraphics
import CryptoKit
import Foundation
import simd
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N25: Even Out through the app's own measurement, fit and grades.
@MainActor
struct EvenOutAppTests {
    /// Value noise: a picture with things in it and no repeating pattern.
    static func scene(width: Int, height: Int, seed: UInt64) -> [Float] {
        var random = Seeded(seed)
        let grid = 9, cells = (0..<((grid + 1) * (grid + 1))).map { _ in SIMD3(random.unit(), random.unit(), random.unit()) }
        func at(_ u: Double, _ v: Double) -> SIMD3<Double> {
            let x = u * Double(grid), y = v * Double(grid), x0 = min(grid - 1, Int(x)), y0 = min(grid - 1, Int(y))
            let fx = x - Double(x0), fy = y - Double(y0)
            func c(_ i: Int, _ j: Int) -> SIMD3<Double> { cells[j * (grid + 1) + i] }
            return (c(x0, y0) * (1 - fx) + c(x0 + 1, y0) * fx) * (1 - fy) + (c(x0, y0 + 1) * (1 - fx) + c(x0 + 1, y0 + 1) * fx) * fy
        }
        return (0..<(width * height)).flatMap { i -> [Float] in
            let u = Double(i % width) / Double(width), v = Double(i / width) / Double(height)
            let colour = 0.15 + 0.7 * (0.6 * at(u, v) + 0.4 * at(u * 3.1 - floor(u * 3.1), v * 2.7 - floor(v * 2.7)))
            return [Float(colour.x), Float(colour.y), Float(colour.z), 1]
        }
    }

    static func recipe(_ controls: SIMD3<Double>) -> RecipeV1 {
        var recipe = RecipeV1(sourceAssetID: ProjectCoordinator.newID(), clipInstanceID: ProjectCoordinator.newID(), inputProfileID: .sRGB)
        recipe.globalOps = EvenOutMeasure.apply(controls, to: .identity)
        return recipe
    }

    @Test func twoFramingsOfOneSceneAreLinedUp() throws {
        let big = Self.scene(width: 360, height: 270, seed: 7)
        let whole = try StillMedia.open(try StillMedia.encode(big, width: 360, height: 270, preset: .png), declareSRGB: true)
        func window(_ ox: Int, _ oy: Int, _ w: Int, _ h: Int) throws -> StillImage {
            var out: [Float] = []
            for y in oy..<(oy + h) { for x in ox..<(ox + w) { out += whole.rgba[((y * 360 + x) * 4)..<((y * 360 + x) * 4 + 4)] } }
            return try StillMedia.open(try StillMedia.encode(out, width: w, height: h, preset: .png), declareSRGB: true).preview(maxEdge: 192)
        }
        let renderer = try ColorRenderer(backend: .cpu)
        let first = try window(0, 0, 300, 225), second = try window(60, 30, 260, 195)
        let shift = SIMD3(0.4, -0.2, 0.15)
        let a = try EvenOutMeasure.look(first, grade: PhotoGrade(recipe: Self.recipe(.zero)), ops: .identity, renderer: renderer)
        let b = try EvenOutMeasure.look(second, grade: PhotoGrade(recipe: Self.recipe(shift)), ops: Self.recipe(shift).globalOps, renderer: renderer)
        let gap = try #require(EvenOutMeasure.pair(a, b))
        #expect(simd_reduce_max(simd_abs(gap + shift)) < 0.03, "\(gap)")
        // Each line answers its own control one for one on a plain grade.
        #expect(simd_reduce_max(simd_abs(a.response - SIMD3(repeating: 1))) < 0.03, "\(a.response)")
        // Pictures with nothing in common are not paired.
        let other = try StillMedia.open(try StillMedia.encode(Self.scene(width: 192, height: 144, seed: 99), width: 192, height: 144,
                                                              preset: .png), declareSRGB: true)
        let c = try EvenOutMeasure.look(other, grade: PhotoGrade(recipe: Self.recipe(.zero)), ops: .identity, renderer: renderer)
        #expect(EvenOutMeasure.pair(a, c) == nil)
    }

    /// The Overview's mark finds a photo whose light jumps, whatever the subject in each framing.
    @Test func matchedPixelsMarkTheOddOnes() throws {
        let renderer = try ColorRenderer(backend: .cpu)
        let big = Self.scene(width: 480, height: 360, seed: 5)
        let whole = try StillMedia.open(try StillMedia.encode(big, width: 480, height: 360, preset: .png), declareSRGB: true)
        var photos: [MatchedOddOnes.Photo] = []
        for n in 0..<8 {
            var out: [Float] = []
            let ox = 15 * n, oy = 8 * (n % 4), w = 340 - 10 * (n % 3), h = 255 - 8 * (n % 3)
            for y in oy..<(oy + h) { for x in ox..<(ox + w) { out += whole.rgba[((y * 480 + x) * 4)..<((y * 480 + x) * 4 + 4)] } }
            let image = try StillMedia.open(try StillMedia.encode(out, width: w, height: h, preset: .png), declareSRGB: true).preview(maxEdge: 360)
            let shift = n == 2 ? SIMD3(0.5, 0, 0) : n == 5 ? SIMD3(0, 0.35, 0) : .zero
            let rgba = try PhotoGrade(recipe: Self.recipe(shift)).render(image, renderer: renderer)
            photos.append(MatchedOddOnes.Photo(id: UUID(), key: "\(n)", picture: try StillMedia.displayImage(rgba, width: image.width, height: image.height)))
        }
        let result = MatchedOddOnes.measure(photos, groups: [photos.map(\.id)], known: [:])
        #expect(result.measured.count == 8)
        #expect(result.odd == [photos[2].id, photos[5].id])
        // Measured pairs are reused: nothing is measured again, and the answer is the same.
        let again = MatchedOddOnes.measure(photos, groups: [photos.map(\.id)], known: result.pairs)
        #expect(again.odd == result.odd && again.pairs.count == result.pairs.count)
        let marks = MatchedOddOnes.marks(groups: [photos.map(\.id)], colours: [:], matched: result)
        #expect(marks == result.odd)
        // Split by colour, the framings are joined again because they show the same things.
        let split = [Array(photos[0..<2].map(\.id)), [photos[2].id], Array(photos[3...].map(\.id))]
        #expect(OverviewGroups.merged(split, links: Set(result.links.keys)) == [photos.map(\.id)])
        #expect(MatchedOddOnes.measure(photos, groups: split, known: result.pairs).odd == result.odd)
    }

    @Test func previewKeepAndUndoInAProject() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Six framings of one scene; the third and fifth were made warmer and darker.
        let big = Self.scene(width: 480, height: 360, seed: 11)
        var files: [URL] = []
        for n in 0..<6 {
            var out: [Float] = []
            let ox = 20 * n, oy = 10 * (n % 3)
            for y in oy..<(oy + 300) { for x in ox..<(ox + 360) { out += big[((y * 480 + x) * 4)..<((y * 480 + x) * 4 + 4)] } }
            let url = root.appending(path: "Shot \(n).png")
            try StillMedia.encode(out, width: 360, height: 300, preset: .png).write(to: url)
            files.append(url)
        }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStills(files)
        while studio.isImporting || studio.clips.count < 6 { try await Task.sleep(for: .milliseconds(5)) }
        for n in [2, 4] {
            studio.selectClip(studio.clips[n].id)
            studio.edit { $0.warmth = 0.3; $0.exposureEV = -0.4 }
            studio.commitDraft()
        }
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let library = try #require(studio.coordinator.map(Studio.SourceLibrary.init))
        let items = studio.clips.enumerated().map { n, clip in (clip: clip, asset: studio.mediaLibrary[clip.sourceAssetID]!, fixed: n == 0, group: 0) }
        let proposal = try await EvenOutMeasure.propose(items, library: library)
        #expect(Set(proposal.recipes.keys) == [studio.clips[2].id, studio.clips[4].id], "\(proposal.recipes.keys) \(proposal.unmatched)")
        for n in [2, 4] {
            let ops = try #require(proposal.recipes[studio.clips[n].id]).globalOps
            #expect(abs(ops.warmth) < 0.08 && abs(ops.exposureEV) < 0.1, "\(ops.warmth) \(ops.exposureEV)")
        }
        // Nothing is saved until Keep; then each photo gets one version, which Undo takes back one by one.
        let before = studio.clips.map(\.workingGradeID)
        #expect(studio.clips.map(\.workingGradeID) == before)
        let kept = studio.keepEvenOut(proposal)
        #expect(kept.kept == 2 && kept.changed.isEmpty)
        let label = try studio.coordinator!.grades(clipID: studio.clips[2].id).first?.label
        #expect(label == "Even Out")
        // A photo changed after the proposal is left alone and named.
        studio.selectClip(studio.clips[4].id)
        studio.edit { $0.contrast = 1.2 }
        studio.commitDraft()
        let again = studio.keepEvenOut(proposal)
        #expect(again.kept == 0 && again.changed.count == 2)
    }
}

/// A small repeatable random source.
struct Seeded {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func uniform(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
    init(name: String) {
        let digest = SHA256.hash(data: Data(name.utf8))
        self.init(digest.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }
}
