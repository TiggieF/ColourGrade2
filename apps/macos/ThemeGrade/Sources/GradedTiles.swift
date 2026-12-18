import CoreGraphics
import CoreMedia
import Foundation
import Observation
import simd
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Small graded pictures of every photo and video in the project, for the Overview (N24).
///
/// Each tile is made from the library's checked source with the clip's current grade, rendered the way the viewer and
/// export render it. A tile is kept by the source, its colour format and the grade, so changing one photo makes only
/// that tile again. Pictures beyond the limit go, the ones not shown for longest first, and all can be cleared.
@MainActor @Observable
final class GradedTiles {
    struct Tile {
        /// One picture for a photo; frames from across a video.
        let graded: [CGImage]
        let original: [CGImage]
        /// The average colour of the graded picture in CIELAB, for the colour strip, the groups and the odd ones.
        let average: SIMD3<Double>
        /// Said under the tile, such as areas that a video's small frames leave out.
        let note: String?
        var bytes: Int { (graded + original).reduce(0) { $0 + $1.bytesPerRow * $1.height } }
    }

    /// The long edge of a tile in the grid, and of one in the side-by-side view.
    nonisolated static let gridEdge = 360, largeEdge = 1400
    nonisolated static let byteLimit = 160 * 1024 * 1024
    nonisolated static let videoFrames = 4

    private(set) var tiles: [String: Tile] = [:]
    /// Why a tile couldn't be made, such as an original that moved.
    private(set) var failures: [String: String] = [:]
    private(set) var byteCount = 0
    /// Changes when every tile was cleared, so the ones on screen are made again.
    private(set) var generation = 0
    @ObservationIgnored private var lastShown: [String: Int] = [:]
    @ObservationIgnored private var clock = 0
    /// Tiles being made, so a second request waits for the first instead of making it twice.
    @ObservationIgnored private var loading: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let queue = TileQueue(width: max(1, ProcessInfo.processInfo.activeProcessorCount - 2))
    @ObservationIgnored private var videoQueue: Task<Void, Never>?

    /// A proposed grade shown in place of the saved one, such as Even Out's, by item (N25).
    var proposals: [UUID: RecipeV1] = [:]
    /// Originals already read at tile size, so a proposed grade is drawn again without reading the file, while sliders move.
    @ObservationIgnored private var sources: [String: StillImage] = [:]
    nonisolated static let sourceLimit = 48

    nonisolated static func key(_ clip: ClipRecord, _ asset: AssetRecord, edge: Int = gridEdge, proposal: RecipeV1? = nil) -> String {
        let grade = proposal.flatMap { try? CanonicalJSON.encode($0) }.map { "proposed " + ContentDigest.sha256($0) }
        return "\(asset.sha256) \(asset.colorFormat) \(grade ?? clip.workingGradeID.uuidString) \(edge)"
    }

    func key(_ clip: ClipRecord, _ asset: AssetRecord, edge: Int = gridEdge) -> String {
        Self.key(clip, asset, edge: edge, proposal: proposals[clip.id])
    }

    func tile(for clip: ClipRecord, _ asset: AssetRecord, edge: Int = gridEdge) -> Tile? {
        let key = key(clip, asset, edge: edge)
        guard let tile = tiles[key] else { return nil }
        clock += 1
        lastShown[key] = clock
        return tile
    }

    /// The tile with the saved grade, even while a proposal is shown. Groups are made from it, so they stay where they
    /// are while a style is tried or a change is previewed.
    func savedTile(for clip: ClipRecord, _ asset: AssetRecord, edge: Int = gridEdge) -> Tile? {
        tiles[Self.key(clip, asset, edge: edge)]
    }

    /// What holding \\ shows: the saved grade while a proposal is shown in its place, otherwise the original.
    func before(for clip: ClipRecord, _ asset: AssetRecord, edge: Int = gridEdge) -> [CGImage]? {
        let tile = tile(for: clip, asset, edge: edge)
        guard proposals[clip.id] != nil else { return tile?.original }
        return tiles[Self.key(clip, asset, edge: edge)]?.graded ?? tile?.original
    }

    func failure(for clip: ClipRecord, _ asset: AssetRecord, edge: Int = gridEdge) -> String? {
        failures[key(clip, asset, edge: edge)]
    }

    func clear() {
        sources = [:]
        tiles = [:]
        failures = [:]
        lastShown = [:]
        byteCount = 0
        generation += 1
    }

    private func keep(_ tile: Tile, as key: String) {
        tiles[key] = tile
        byteCount += tile.bytes
        clock += 1
        lastShown[key] = clock
        for old in tiles.keys.sorted(by: { lastShown[$0, default: 0] < lastShown[$1, default: 0] }) {
            guard byteCount > Self.byteLimit, old != key, let gone = tiles.removeValue(forKey: old) else { return }
            byteCount -= gone.bytes
            lastShown[old] = nil
        }
    }

    /// Makes the tile if it isn't known yet. Photos are made several at a time; videos one at a time.
    /// A tile that moves, for example when groups change, asks again while its first request is being cancelled: the
    /// second request waits for the first and starts again if the first ended without a tile.
    func load(_ clip: ClipRecord, _ asset: AssetRecord, from library: Studio.SourceLibrary?, edge: Int = gridEdge) async {
        let proposal = proposals[clip.id]
        let key = Self.key(clip, asset, edge: edge, proposal: proposal)
        while !Task.isCancelled {
            guard let library, tiles[key] == nil, failures[key] == nil else { return }
            if let running = loading[key] {
                await running.value
                continue
            }
            let work = Task { await make(clip, asset, library: library, edge: edge, proposal: proposal, key: key) }
            loading[key] = work
            await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            return
        }
    }

    private func make(_ clip: ClipRecord, _ asset: AssetRecord, library: Studio.SourceLibrary, edge: Int,
                      proposal: RecipeV1?, key: String) async {
        defer { loading[key] = nil }
        do {
            let tile: Tile
            switch asset.mediaKind {
            case .still:
                let sourceKey = "\(asset.sha256) \(edge)"
                let source = proposal == nil ? nil : sources[sourceKey]
                let original = proposal == nil ? nil : tiles[Self.key(clip, asset, edge: edge)]?.original
                let made = try await queue.run {
                    try Self.photoAndSource(clip, asset, library: library, edge: edge, recipe: proposal, source: source, original: original)
                }
                if proposal != nil {
                    if sources.count >= Self.sourceLimit, sources[sourceKey] == nil, let any = sources.keys.first { sources[any] = nil }
                    sources[sourceKey] = made.source
                    // Holding \ shows the saved grade, so it stays while its proposal is shown.
                    let saved = Self.key(clip, asset, edge: edge)
                    if tiles[saved] != nil { clock += 1; lastShown[saved] = clock }
                } else if proposals.isEmpty {
                    sources = [:]
                }
                tile = made.tile
            case .video:
                let previous = videoQueue
                let made = Task.detached(priority: .utility) { () throws -> Tile in
                    await previous?.value
                    return try await Self.video(clip, asset, library: library, edge: edge)
                }
                videoQueue = Task { _ = try? await made.value }
                tile = try await made.value
            }
            keep(tile, as: key)
        } catch is CancellationError {
        } catch {
            failures[key] = Self.reason(error)
        }
    }

    /// Only an original the library can't find is called missing; any other reason, such as a file that changed,
    /// is not, so the tile doesn't send people looking for a file that is where it was.
    nonisolated static func reason(_ error: Error) -> String {
        if case PersistenceError.missing = error { return "Original not found" }
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("can’t find the original") || text.localizedCaseInsensitiveContains("not found") {
            return "Original not found"
        }
        return "Can’t show this"
    }

    // Making tiles

    nonisolated static func photo(_ clip: ClipRecord, _ asset: AssetRecord, library: Studio.SourceLibrary, edge: Int,
                                  recipe proposal: RecipeV1? = nil) throws -> Tile {
        try photoAndSource(clip, asset, library: library, edge: edge, recipe: proposal).tile
    }

    /// A photo's tile, from an original already read and an original picture already drawn when they are given.
    nonisolated static func photoAndSource(_ clip: ClipRecord, _ asset: AssetRecord, library: Studio.SourceLibrary, edge: Int,
                                           recipe proposal: RecipeV1? = nil, source: StillImage? = nil,
                                           original drawn: [CGImage]? = nil) throws -> (tile: Tile, source: StillImage) {
        let image = try source ?? library.readStillPreview(asset, maxEdge: edge, reduced: true)
        try Task.checkCancellation()
        let grade = try PhotoGrade(clip, library: library, recipe: proposal)
        let renderer = try ColorRenderer(backend: .cpu)
        let graded = try grade.render(image, renderer: renderer)
        let original: [CGImage]
        if let drawn {
            original = drawn
        } else {
            let recipe = grade.recipe
            let pixels = try renderer.render(image.rgba, width: image.width, height: image.height,
                                             recipe: RecipeV1(sourceAssetID: recipe.sourceAssetID, clipInstanceID: recipe.clipInstanceID,
                                                              inputProfileID: recipe.inputProfileID),
                                             viewProfile: .sRGB).rgba
            original = [try StillMedia.displayImage(pixels, width: image.width, height: image.height)]
        }
        // The tile shows the crop the export writes (N33); Originals show the whole photo.
        var shown = (rgba: graded, width: image.width, height: image.height)
        if let frame = grade.recipe.frame, !frame.isWhole {
            shown = PhotoFrame.apply(graded, width: image.width, height: image.height, frame: frame)
        }
        return (Tile(graded: [try StillMedia.displayImage(shown.rgba, width: shown.width, height: shown.height)],
                     original: original, average: averageLab(shown.rgba), note: nil), image)
    }

    nonisolated static func video(_ clip: ClipRecord, _ asset: AssetRecord, library: Studio.SourceLibrary, edge: Int) async throws -> Tile {
        let state = library.coordinator
        let source = try await library.inspectVideo(assetID: asset.id, expectedDigest: asset.sha256)
        let accessing = source.url.startAccessingSecurityScopedResource()
        defer { if accessing { source.url.stopAccessingSecurityScopedResource() } }
        let recipe = try state.recipe(gradeID: clip.workingGradeID)
        let lut = try recipe.globalLUT.map { try Studio.cube(digest: $0.sha256, in: state) }
        let local = recipe.hasSpatialEdits ? try state.previewLocalGrade(gradeID: clip.workingGradeID) : nil
        let samples = source.frameIndex.samples
        guard !samples.isEmpty else { throw VideoMediaError.read("The video has no frames.") }
        // Frames spread evenly from just after the start to just before the end.
        let picks = (0..<videoFrames).map { samples[min(samples.count - 1, (2 * $0 + 1) * samples.count / (2 * videoFrames))] }
        var graded: [CGImage] = [], original: [CGImage] = [], colours: [Float] = []
        let renderer = try ColorRenderer(backend: .cpu)
        let frameEdge = max(96, edge / 2)
        for sample in picks {
            try Task.checkCancellation()
            let reader = try await VideoMedia.openFrameSource(source, startingAt: sample.time)
            var decoded: [Float]?
            while let frame = try reader.frame() {
                if frame.pts >= sample.time { decoded = frame.rgba; break }
            }
            guard let rgba = decoded else { continue }
            let resolved = recipe.resolved(at: sample.pts)
            let preview = try VideoStudio.renderPreview(rgba, source: source, recipe: resolved, renderer: renderer, lut: lut,
                                                        frame: sample, localGrade: local, maxEdge: frameEdge)
            graded.append(preview.graded)
            original.append(preview.original)
            colours += try pixels(of: preview.graded)
        }
        guard !graded.isEmpty else { throw VideoMediaError.read("The video's frames couldn't be read.") }
        return Tile(graded: graded, original: original, average: averageLab(colours), note: nil)
    }

    /// The RGBA floats of a small picture, read back from the picture itself.
    nonisolated private static func pixels(of image: CGImage) throws -> [Float] {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes.map { Float($0) / 255 }
    }

    /// The average colour of encoded sRGB pixels, in CIELAB (D65), averaged in linear light.
    nonisolated static func averageLab(_ rgba: [Float]) -> SIMD3<Double> {
        var sum = SIMD3<Double>.zero, count = 0.0
        var index = 0
        let step = max(1, rgba.count / 4 / 20_000) * 4
        while index + 3 < rgba.count {
            if rgba[index + 3] > 0.5 {
                sum += SIMD3(OverviewColour.linear(Double(rgba[index])), OverviewColour.linear(Double(rgba[index + 1])),
                             OverviewColour.linear(Double(rgba[index + 2])))
                count += 1
            }
            index += step
        }
        return OverviewColour.lab(count > 0 ? sum / count : SIMD3(repeating: 0.18))
    }
}

/// One photo's grade, ready to render at any size the way export renders it: recipe, LUT and areas.
struct PhotoGrade: Sendable {
    var recipe: RecipeV1
    let lut: CubeLUT?
    let plan: StillGradeFramePlan?

    nonisolated init(recipe: RecipeV1) {
        self.recipe = recipe
        lut = nil
        plan = nil
    }

    nonisolated init(_ clip: ClipRecord, library: Studio.SourceLibrary, recipe proposal: RecipeV1? = nil) throws {
        let state = library.coordinator
        recipe = try proposal ?? state.recipe(gradeID: clip.workingGradeID)
        lut = try recipe.globalLUT.map { try Studio.cube(digest: $0.sha256, in: state) }
        plan = recipe.hasSpatialEdits ? try StillGradeFramePlan.load(recipe: recipe, gradeID: clip.workingGradeID, state: state) : nil
    }

    nonisolated func render(_ image: StillImage, renderer: ColorRenderer, ops: OpsV1? = nil) throws -> [Float] {
        var recipe = recipe
        if let ops { recipe.globalOps = ops }
        return try StillGradeFramePlan.render(image, recipe: recipe, lut: lut, renderer: renderer, plan: plan).rgba
    }
}

/// Runs at most `width` jobs at once, in the order they were asked for.
actor TileQueue {
    private let width: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(width: Int) { self.width = width }

    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        if running >= width { await withCheckedContinuation { waiting.append($0) } }
        running += 1
        defer {
            running -= 1
            if !waiting.isEmpty { waiting.removeFirst().resume() }
        }
        try Task.checkCancellation()
        return try await Task.detached(priority: .utility) { try work() }.value
    }
}

/// Colour arithmetic for the Overview.
enum OverviewColour {
    static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    static func encoded(_ value: Double) -> Double {
        let v = min(1, max(0, value))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    private static let xyz = simd_double3x3(rows: [SIMD3(0.4124564, 0.3575761, 0.1804375), SIMD3(0.2126729, 0.7151522, 0.0721750),
                                                   SIMD3(0.0193339, 0.1191920, 0.9503041)])
    private static let white = SIMD3(0.95047, 1.0, 1.08883)

    static func lab(_ linear: SIMD3<Double>) -> SIMD3<Double> {
        let relative = (xyz * linear) / white
        func f(_ t: Double) -> Double { t > pow(6.0 / 29, 3) ? cbrt(t) : t / (3 * pow(6.0 / 29, 2)) + 4.0 / 29 }
        let fx = f(relative.x), fy = f(relative.y), fz = f(relative.z)
        return SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    /// Encoded sRGB of a CIELAB colour, for drawing a bar of the strip.
    static func rgb(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let fy = (lab.x + 16) / 116, fx = fy + lab.y / 500, fz = fy - lab.z / 200
        func g(_ t: Double) -> Double { t > 6.0 / 29 ? t * t * t : 3 * pow(6.0 / 29, 2) * (t - 4.0 / 29) }
        let linear = xyz.inverse * (SIMD3(g(fx), g(fy), g(fz)) * white)
        return SIMD3(encoded(linear.x), encoded(linear.y), encoded(linear.z))
    }
}

/// Scene groups and odd ones out, from the tiles' average colours (N24, N25).
enum OverviewGroups {
    /// Photos in media order join the group before them while their colour stays near its average.
    static let joinDistance = 14.0

    static func groups(_ order: [UUID], colours: [UUID: SIMD3<Double>]) -> [[UUID]] {
        var result: [[UUID]] = [], mean = SIMD3<Double>.zero
        for (index, id) in order.enumerated() {
            guard let colour = colours[id] else {
                if result.isEmpty { result.append([]) }
                result[result.count - 1].append(id)
                continue
            }
            // One or two photos that don't fit, followed by one that does, are odd ones in the group, not the start of a new one.
            let fitsAgain = order.dropFirst(index + 1).prefix(2).contains { colours[$0].map { simd_distance($0, mean) <= joinDistance } ?? false }
            if let last = result.last, !last.isEmpty, simd_distance(colour, mean) <= joinDistance || fitsAgain {
                result[result.count - 1].append(id)
                // The group's colour is the median of its last few, so an odd one doesn't pull it away and slow
                // changes of light, such as a sunset, stay together.
                mean = median(result[result.count - 1].suffix(15).compactMap { colours[$0] })
            } else {
                result.append([id])
                mean = colour
            }
        }
        return result
    }

    /// Neighbouring groups joined where a photo of one shows the same things as a photo of the next, so a photo whose
    /// light jumps stays with its scene; a new scene shares nothing with the last and stays apart.
    static func merged(_ groups: [[UUID]], links: Set<MatchedOddOnes.Link>) -> [[UUID]] {
        guard !links.isEmpty else { return groups }
        var result: [[UUID]] = []
        for group in groups {
            if let last = result.last, links.contains(where: { last.contains($0.first) && group.contains($0.second) }) {
                result[result.count - 1] += group
            } else {
                result.append(group)
            }
        }
        return result
    }

    /// Items whose colour is far from the rest of their group: farther than three times the group's usual distance, and
    /// at least 8 CIELAB units. Groups of fewer than four have no odd ones.
    static func oddOnes(_ groups: [[UUID]], colours: [UUID: SIMD3<Double>]) -> Set<UUID> {
        var odd = Set<UUID>()
        for group in groups {
            let known = group.compactMap { id in colours[id].map { (id, $0) } }
            guard known.count >= 4 else { continue }
            let centre = median(known.map(\.1))
            let distances = known.map { simd_distance($0.1, centre) }
            let usual = distances.sorted()[distances.count / 2]
            for ((id, _), distance) in zip(known, distances) where distance > max(8, 3 * usual) { odd.insert(id) }
        }
        return odd
    }

    static func median(_ colours: [SIMD3<Double>]) -> SIMD3<Double> {
        func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        return SIMD3(middle(colours.map(\.x)), middle(colours.map(\.y)), middle(colours.map(\.z)))
    }
}
