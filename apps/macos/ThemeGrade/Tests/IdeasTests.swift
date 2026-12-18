import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import ThemeGrade
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// N27: the ideas tried small.
@MainActor
@Suite(.serialized)
struct IdeasTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private var samplePhoto: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../Sample/sample-photo.jpg").standardizedFileURL
    }

    /// A photo-like picture: soft gradients with some edges and colour.
    private func photo(_ name: String, width: Int, height: Int, seed: Int, in folder: URL) throws -> URL {
        var pixels = [Float](repeating: 1, count: width * height * 4)
        let s = Float(seed)
        for y in 0..<height {
            for x in 0..<width {
                let i = 4 * (y * width + x), u = Float(x) / Float(width), v = Float(y) / Float(height)
                let edge: Float = ((x + seed * 37) / 97 + (y + seed * 11) / 71) % 3 == 0 ? 0.12 : 0
                pixels[i] = 0.25 + 0.4 * u + 0.1 * sin(6 * v + s) + edge
                pixels[i + 1] = 0.3 + 0.25 * v + 0.08 * cos(5 * u + s) + edge
                pixels[i + 2] = 0.35 + 0.2 * (1 - u) * v + edge * 0.5
            }
        }
        let url = folder.appending(path: name)
        try StillMedia.encode(pixels, width: width, height: height, preset: .png).write(to: url)
        return url
    }

    private func rgba(_ image: CGImage, width: Int? = nil, height: Int? = nil) -> [UInt8] {
        let w = width ?? image.width, h = height ?? image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return bytes
    }

    private func meanLevels(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var sum = 0, count = 0
        for i in stride(from: 0, to: min(a.count, b.count), by: 4) {
            for c in 0..<3 { sum += abs(Int(a[i + c]) - Int(b[i + c])) }
            count += 3
        }
        return Double(sum) / Double(max(1, count))
    }

    private func crop(_ image: CGImage, x: Int, width: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: x, y: 0, width: width, height: height))!
    }

    /// N27-T02: a card shows the original and the export side by side, and Learn Style reads it back.
    @Test func aCardIsReadBackAsTwoCopies() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let file = root.appending(path: "Harbour.jpg")
        try FileManager.default.copyItem(at: samplePhoto, to: file)
        studio.importStill(file)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        studio.change { recipe in
            recipe.globalOps.warmth = 0.5
            recipe.globalOps.contrast = 1.35
            recipe.globalOps.saturation = 1.5
            recipe.globalOps.exposureEV = 0.4
        }
        studio.commitDraft(label: "Warm")
        let recipe = try #require(studio.recipe), sample = try #require(studio.preview), renderer = try #require(studio.renderer)

        let card = try studio.beforeAfterCard()
        let (half, band) = BeforeAfterCard.layout(width: sample.width, height: sample.height)
        #expect(card.width == half.width * 2 && card.height == half.height + band)
        // Each half matches the original and the export drawn at that size.
        let graded = try StillMedia.displayImage(
            StillGradeFramePlan.render(sample, recipe: recipe, lut: nil, renderer: renderer,
                                       plan: studio.stillPreviewPlan(for: recipe, gradeID: try #require(studio.clip).workingGradeID)).rgba,
            width: sample.width, height: sample.height)
        let original = try StillMedia.displayImage(
            renderer.render(sample.rgba, width: sample.width, height: sample.height,
                            recipe: RecipeV1(sourceAssetID: recipe.sourceAssetID, clipInstanceID: recipe.clipInstanceID,
                                             inputProfileID: recipe.inputProfileID), viewProfile: .sRGB).rgba,
            width: sample.width, height: sample.height)
        let left = meanLevels(rgba(crop(card, x: 0, width: half.width, height: half.height)), rgba(original, width: half.width, height: half.height))
        let right = meanLevels(rgba(crop(card, x: half.width, width: half.width, height: half.height)), rgba(graded, width: half.width, height: half.height))
        print("N27-T02 halves: before \(left) levels, after \(right) levels from the pictures drawn at \(half.width) × \(half.height)")
        #expect(left <= 2 && right <= 2)

        // The photo's name, the brightest text in the band, sits under the graded half and ends before the edge.
        let strip = rgba(try #require(card.cropping(to: CGRect(x: 0, y: half.height, width: card.width, height: band))))
        let bright = stride(from: 0, to: strip.count, by: 4).filter { strip[$0] > 220 }.map { ($0 / 4) % card.width }
        #expect(!bright.isEmpty && bright.allSatisfy { $0 > half.width + half.width / 4 && $0 < card.width - band / 3 })

        // Saved as JPEG and opened again, Learn Style reads two copies side by side and learns the grade.
        let saved = root.appending(path: "Card.jpg")
        try BeforeAfterCard.jpeg(card).write(to: saved)
        let picture = StylePicture(try StillMedia.open(saved), maxEdge: 1600)
        let guess = try PairLayout.find(picture.rgba, width: picture.width, height: picture.height)
        print("N27-T02 read as \(guess.layout.kind) \(guess.layout.sideBySide ? "side by side" : "stacked") at \(guess.layout.line), sure: \(guess.isSure)")
        #expect(guess.layout.kind == .copies && guess.layout.sideBySide && guess.isSure && abs(guess.layout.line - 0.5) < 0.01)
        let first = try StyleLearning.beforeComesFirst(picture.rgba, width: picture.width, height: picture.height, layout: guess.layout)
        #expect(first)
        let learned = try StyleLearning.learn(picture.rgba, width: picture.width, height: picture.height, layout: guess.layout, beforeFirst: first)
        print("N27-T02 learned: ΔE76 \(learned.before) before the style, \(learned.after) after")
        #expect(learned.after <= 3 && learned.before >= 4)
    }

    /// N27-T01: a style tried in the Overview shows on every photo tile as Use a style without adapting would, and
    /// saves nothing.
    @Test func aStyleShowsOnEveryTile() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let many = ProcessInfo.processInfo.environment["THEMEGRADE_N27_TILES"] == "1"
        let count = many ? 50 : 4
        let files = try (0..<count).map { try photo("Photo \($0).png", width: many ? 1600 : 400, height: many ? 1067 : 267, seed: $0, in: root) }
        for file in files { studio.importStill(file) }
        try #require(studio.clips.count == count, Comment(rawValue: studio.error ?? ""))
        let cube = try CubeLUT.parse(Data("LUT_3D_SIZE 2\n0.1 0 0\n1 0 0\n0.1 1 0\n1 1 0\n0.1 0 0.9\n1 0 0.9\n0.1 1 0.9\n1 1 0.9\n".utf8),
                                     inputProfile: .sRGB, outputProfile: .sRGB)
        let style = try studio.addStyle(named: "Warm", cube: cube, thumbnail: Data([0xFF, 0xD8, 0xFF, 0xD9]),
                                        details: .init(origin: "grade", start: [], startVersion: ""))
        let state = try #require(studio.coordinator), library = Studio.SourceLibrary(state)
        let before = try state.clips(projectID: try #require(studio.project).id).map(\.workingGradeID)

        let tiles = GradedTiles()
        tiles.proposals = try studio.styleProposals(style, for: studio.clips)
        #expect(tiles.proposals.count == count)
        let started = ContinuousClock.now
        await withTaskGroup(of: Void.self) { group in
            for clip in studio.clips {
                let asset = studio.mediaLibrary[clip.sourceAssetID]!
                group.addTask { await tiles.load(clip, asset, from: library) }
            }
        }
        let took = ContinuousClock.now - started
        print("N27-T01 \(count) tiles with the style in \(took)")
        if many && !_isDebugAssertConfiguration() { #expect(took < .seconds(5)) }
        // Nothing was saved.
        #expect(try state.clips(projectID: try #require(studio.project).id).map(\.workingGradeID) == before)

        // Using the style without adapting gives the same tiles.
        let shown = studio.clips.prefix(4).map { clip in tiles.tile(for: clip, studio.mediaLibrary[clip.sourceAssetID]!)! }
        let batch = try #require(studio.applyToPhotos(Set(studio.clips.prefix(4).map(\.id)), mode: .useStyle, strength: 1,
                                                      style: BatchStyle(style: style, adapts: false)), Comment(rawValue: studio.error ?? ""))
        await batch.finished()
        for (index, clip) in try state.clips(projectID: try #require(studio.project).id).prefix(4).enumerated() {
            let asset = try state.asset(id: clip.sourceAssetID)
            let used = try GradedTiles.photo(clip, asset, library: library, edge: GradedTiles.gridEdge)
            let difference = meanLevels(rgba(shown[index].graded[0]), rgba(used.graded[0]))
            print("N27-T01 tile \(index + 1): \(difference) levels from the tile after Use a style")
            #expect(difference <= 2, "tile \(index) is \(difference) levels from the style used")
        }
    }

    /// N27-T03 in the app: the colour-blind view changes only the picture on screen.
    @Test func colourBlindViewChangesOnlyTheScreen() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Field.png", width: 300, height: 200, seed: 3, in: root))
        let shown = try #require(studio.resultImage)
        let seen = ColourVisionImages.shared.image(shown, .deuteranopia)
        #expect(seen !== shown && seen.width == shown.width && seen.height == shown.height)
        #expect(ColourVisionImages.shared.image(shown, .deuteranopia) === seen)
        #expect(ColourVisionImages.shared.image(shown, .typical) === shown)
        #expect(studio.resultImage === shown)
        #expect(meanLevels(rgba(seen), rgba(shown)) > 1)
    }

    /// N27-T04: ⌘K finds the right command first, runs its menu action, and greys what can't run.
    @Test func searchFindsTheRightCommand() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        let ui = WorkspaceUI()
        let empty = CommandCatalogue(studio: studio, video: video, ui: ui, photoFormat: .jpeg)
        // Nothing open: photo commands are listed but greyed.
        #expect(!empty["copyGrade"].enabled && !empty["warmer"].enabled && !empty["overview"].enabled)
        #expect(Set(empty.all.map(\.id)).count == empty.all.count)

        studio.importStill(try photo("Field.png", width: 300, height: 200, seed: 1, in: root))
        ui.capabilities = try await NativeCapabilities.current()
        let catalogue = CommandCatalogue(studio: studio, video: video, ui: ui, photoFormat: .jpeg, openWindow: { _ in })
        let wanted = ["warmer": "warmer", "export": "export", "crop": "crop", "scopes": "scopes", "undo": "undo",
                      "overview": "overview", "noise": "noise", "colour blind": "vision-protanopia", "sharpen": "makeClearer"]
        for (query, id) in wanted {
            let first = CommandCatalogue.search(query, in: catalogue.all).first
            #expect(first?.id == id, "“\(query)” found \(first?.id ?? "nothing") first")
        }
        #expect(CommandCatalogue.search("zzqx", in: catalogue.all).isEmpty)

        // A result runs the same action as its menu item.
        let before = try #require(studio.recipe).globalOps.warmth
        catalogue["warmer"].run()
        #expect(abs(try #require(studio.recipe).globalOps.warmth - before - 0.05) < 1e-9)
        #expect(studio.workingVersion?.label == "Warmer")
        catalogue["undo"].run()
        #expect(abs(try #require(studio.recipe).globalOps.warmth - before) < 1e-9)
        #expect(!ui.showsOverview)
        catalogue["overview"].run()
        #expect(ui.showsOverview)
        let scopes = ui.stillScopes
        catalogue["scopes"].run()
        #expect(ui.stillScopes != scopes)
        ui.stillScopes = scopes
        catalogue["vision-deuteranopia"].run()
        #expect(ui.colourVision == .deuteranopia)
        ui.colourVision = .typical

        // A new style is offered the photo's name without its extension.
        #expect(studio.suggestedStyleName == "Field")

        // The Overview's own actions are found too: Tidy Up, and each style to try on every tile.
        #expect(CommandCatalogue.search("blurred", in: catalogue.all).first?.id == "tidyUp")
        ui.showsOverview = false
        catalogue["tidyUp"].run()
        #expect(ui.showsOverview && ui.tidyTask != nil)
        await ui.tidyTask?.value
        #expect(ui.tidy?.looked == 1 && ui.tidy?.marked.isEmpty == true)
        let cube = try CubeLUT.parse(Data("LUT_3D_SIZE 2\n0.1 0 0\n1 0 0\n0.1 1 0\n1 1 0\n0.1 0 0.9\n1 0 0.9\n0.1 1 0.9\n1 1 0.9\n".utf8),
                                     inputProfile: .sRGB, outputProfile: .sRGB)
        let style = try studio.addStyle(named: "Warm", cube: cube, thumbnail: Data([0xFF, 0xD8, 0xFF, 0xD9]),
                                        details: .init(origin: "grade", start: [], startVersion: ""))
        let withStyle = CommandCatalogue(studio: studio, video: video, ui: ui, photoFormat: .jpeg)
        let tried = try #require(CommandCatalogue.search("try warm", in: withStyle.all).first)
        #expect(tried.title == "Try \u{201C}Warm\u{201D} on Everything" && tried.enabled)
        tried.run()
        #expect(ui.triedStyle?.id == style.id && ui.tiles.proposals.count == studio.clips.count)
        ui.stopTryingStyle()
        #expect(ui.triedStyle == nil && ui.tiles.proposals.isEmpty)
    }

    /// N27-T06 in the app: a mix is saved as an ordinary style that can be renamed and removed.
    @Test func aMixIsAnOrdinaryStyle() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Field.png", width: 300, height: 200, seed: 2, in: root))
        let warm = try CubeLUT.parse(Data("LUT_3D_SIZE 2\n0.1 0 0\n1 0 0\n0.1 1 0\n1 1 0\n0.1 0 0.9\n1 0 0.9\n0.1 1 0.9\n1 1 0.9\n".utf8),
                                     inputProfile: .sRGB, outputProfile: .sRGB)
        let a = try studio.addStyle(named: "Warm", cube: warm, thumbnail: Data([0xFF, 0xD8, 0xFF, 0xD9]),
                                    details: .init(origin: "grade", start: [], startVersion: ""))
        let mix = try StyleMix.mix([try studio.styleCube(a), nil, nil, nil], weights: StyleMix.weights(x: 0.5, y: 0.5))
        let picture = try #require(StyleMixerSheet.picture(studio.resultImage))
        let saved = try studio.addStyle(named: "Mix", cube: mix, thumbnail: picture.thumbnail(with: mix),
                                        details: .init(origin: "mix", start: [], startVersion: ""))
        #expect(studio.styles.contains { $0.id == saved.id })
        // A quarter of the warm table and three quarters of no change.
        let points = StyleMix.points(try studio.styleCube(saved)), warmPoints = StyleMix.points(try studio.styleCube(a))
        let identity = StyleMix.points(try StyleMix.identity(size: mix.size))
        #expect(zip(points, zip(warmPoints, identity)).allSatisfy { abs($0 - (0.25 * $1.0 + 0.75 * $1.1)) < 1e-5 })
        studio.renameStyle(saved, to: "Soft Warm")
        #expect(studio.styles.first { $0.id == saved.id }?.name == "Soft Warm")
        studio.removeStyle(try #require(studio.styles.first { $0.id == saved.id }))
        #expect(!studio.styles.contains { $0.id == saved.id })
    }

    /// Discs of different sizes and brightness on a gradient whose direction depends on the seed.
    private func distinctPhoto(_ name: String, seed: UInt64, in folder: URL) throws -> URL {
        let width = 800, height = 533
        var state = seed &* 0x9E37_79B9_7F4A_7C15
        func random() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 10_000) / 10_000
        }
        let angle = random() * 2 * .pi
        let discs = (0..<14).map { _ in (x: random() * Double(width), y: random() * Double(height), r: 20 + random() * 120,
                                         c: SIMD3(random(), random(), random())) }
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let t = 0.5 + 0.5 * (cos(angle) * (Double(x) / Double(width) - 0.5) + sin(angle) * (Double(y) / Double(height) - 0.5))
                var colour = SIMD3(0.2 + 0.5 * t, 0.25 + 0.3 * t, 0.3 + 0.2 * (1 - t))
                for disc in discs where (Double(x) - disc.x) * (Double(x) - disc.x) + (Double(y) - disc.y) * (Double(y) - disc.y) < disc.r * disc.r {
                    colour = disc.c
                }
                let i = 4 * (y * width + x)
                (pixels[i], pixels[i + 1], pixels[i + 2]) = (Float(colour.x), Float(colour.y), Float(colour.z))
            }
        }
        let url = folder.appending(path: name)
        try StillMedia.encode(pixels, width: width, height: height, preset: .png).write(to: url)
        return url
    }

    /// N27-T05 in the app: Tidy Up marks a blurred photo and a near copy, and changes nothing.
    @Test func tidyUpMarksAndChangesNothing() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        var files = try (0..<4).map { try distinctPhoto("Photo \($0).png", seed: UInt64($0 + 1), in: root) }
        // A soft copy of the first and a brighter, cropped copy of the second.
        let first = try StillMedia.open(files[0]), second = try StillMedia.open(files[1])
        let soft = root.appending(path: "Soft.png")
        try StillMedia.encode(TidyBlur.gaussian(first.rgba, first.width, first.height, sigma: 3), width: first.width, height: first.height,
                              preset: .png).write(to: soft)
        let w = second.width * 95 / 100, h = second.height * 95 / 100
        var cropped = [Float](repeating: 1, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { for c in 0..<3 {
            cropped[4 * (y * w + x) + c] = min(1, second.rgba[4 * (y * second.width + x) + c] * 1.15)
        } } }
        let copy = root.appending(path: "Copy.png")
        try StillMedia.encode(cropped, width: w, height: h, preset: .png).write(to: copy)
        // The copies come first in the list, as when a second shot is imported before the first: the sharp, full-size
        // originals are still the ones kept.
        for file in [soft, copy] + files { studio.importStill(file) }
        try #require(studio.clips.count == 6, Comment(rawValue: studio.error ?? ""))
        let state = try #require(studio.coordinator)
        let before = studio.clips.map(\.workingGradeID)
        let items = studio.clips.map { (clip: $0, asset: studio.mediaLibrary[$0.sourceAssetID]!) }
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.asset.name, $0.clip.id) })
        let result = try await TidyMeasure.look(items, library: Studio.SourceLibrary(state)) { _ in }
        print("N27-T05 app: \(TidyMeasure.summary(result))")
        #expect(result.blurred == [byName["Soft.png"]!])
        // The soft photo is also a near copy of the one it was made from.
        #expect(result.copies == [byName["Copy.png"]!: byName["Photo 1.png"]!, byName["Soft.png"]!: byName["Photo 0.png"]!])
        #expect(studio.clips.map(\.workingGradeID) == before && studio.clips.count == 6)
    }
}

/// Pictures of the N27 screens drawn offscreen, for a look at their layout. Runs when THEMEGRADE_SNAPSHOTS names
/// a folder for them and THEMEGRADE_FREE_PHOTOS the free photos.
@MainActor
@Suite(.serialized)
struct IdeasSnapshots {
    private let env = ProcessInfo.processInfo.environment

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_SNAPSHOTS"] != nil
                   && ProcessInfo.processInfo.environment["THEMEGRADE_FREE_PHOTOS"] != nil))
    func drawTheScreens() async throws {
        let out = URL(fileURLWithPath: env["THEMEGRADE_SNAPSHOTS"]!), photos = URL(fileURLWithPath: env["THEMEGRADE_FREE_PHOTOS"]!)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .metal) })
        let files = try FileManager.default.contentsOfDirectory(at: photos, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in stride(from: 0, to: min(files.count, 60), by: 10).map({ files[$0] }) { studio.importStill(file) }
        // A soft copy of the first, so Tidy Up has something to mark.
        let first = try #require(files.lazy.compactMap { try? StillMedia.open($0) }.first)
        let soft = root.appending(path: "Soft copy.png")
        try StillMedia.encode(TidyBlur.gaussian(first.rgba, first.width, first.height, sigma: 4), width: first.width,
                              height: first.height, preset: .png).write(to: soft)
        studio.importStill(soft)
        try #require(studio.clips.count >= 6, Comment(rawValue: studio.error ?? ""))
        let video = VideoStudio(studio: studio), ui = WorkspaceUI()
        ui.capabilities = try await NativeCapabilities.current()

        func save<V: View>(_ view: V, _ name: String, width: CGFloat, height: CGFloat? = nil) throws {
            let framed = view.frame(width: width, height: height).background(Desk.base)
                .environment(ui).environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: framed)
            renderer.scale = 2
            let image = try #require(renderer.cgImage, "\(name) did not draw")
            let destination = try #require(CGImageDestinationCreateWithURL(out.appending(path: name + ".png") as CFURL,
                                                                            "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        }

        // Four Choices on the open photo, once its four pictures are drawn.
        let session = try #require(studio.startFourChoices(), Comment(rawValue: studio.error ?? ""))
        for _ in 0..<200 where session.working || session.pictures.count < 4 { try await Task.sleep(for: .milliseconds(50)) }
        try save(FourChoicesSheet(studio: studio, session: session), "four-choices", width: 760)

        try save(CommandSearchSheet(catalogue: CommandCatalogue(studio: studio, video: video, ui: ui, photoFormat: .jpeg)),
                 "command-search", width: 520)

        let warm = try CubeLUT.parse(Data("LUT_3D_SIZE 2\n0.1 0 0\n1 0 0\n0.1 1 0\n1 1 0\n0.1 0 0.9\n1 0 0.9\n0.1 1 0.9\n1 1 0.9\n".utf8),
                                     inputProfile: .sRGB, outputProfile: .sRGB)
        _ = try studio.addStyle(named: "Warm", cube: warm, thumbnail: Data([0xFF, 0xD8, 0xFF, 0xD9]),
                                details: .init(origin: "grade", start: [], startVersion: ""))
        try save(StyleMixerSheet(studio: studio), "style-mixer", width: 760)

        let items = studio.clips.map { (clip: $0, asset: studio.mediaLibrary[$0.sourceAssetID]!) }
        ui.tidy = try await TidyMeasure.look(items, library: Studio.SourceLibrary(try #require(studio.coordinator))) { _ in }
        ui.showsOverview = true
        // The widest window, a 1,280-point window beside the sidebar, and the smallest window beside it.
        for width: CGFloat in [1500, 1054, 798] {
            try save(OverviewView(studio: studio, video: video), "overview-\(Int(width))", width: width, height: 300)
        }
        print("N27 snapshots written to the folder in THEMEGRADE_SNAPSHOTS; Tidy Up: \(TidyMeasure.summary(ui.tidy!))")
    }
}

/// A Gaussian blur for making soft test photos.
enum TidyBlur {
    static func gaussian(_ rgba: [Float], _ width: Int, _ height: Int, sigma: Double) -> [Float] {
        let radius = Int((3 * sigma).rounded(.up))
        let weights = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let total = weights.reduce(0, +), kernel = weights.map { Float($0 / total) }
        var across = rgba, out = rgba
        for y in 0..<height { for x in 0..<width { for c in 0..<3 {
            var sum: Float = 0
            for k in -radius...radius { sum += kernel[k + radius] * rgba[4 * (y * width + min(width - 1, max(0, x + k))) + c] }
            across[4 * (y * width + x) + c] = sum
        } } }
        for y in 0..<height { for x in 0..<width { for c in 0..<3 {
            var sum: Float = 0
            for k in -radius...radius { sum += kernel[k + radius] * across[4 * (min(height - 1, max(0, y + k)) * width + x) + c] }
            out[4 * (y * width + x) + c] = sum
        } } }
        return out
    }
}
