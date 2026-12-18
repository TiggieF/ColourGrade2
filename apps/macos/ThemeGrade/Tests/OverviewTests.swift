import CoreGraphics
import Foundation
import ImageIO
import simd
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N24: the whole project at once.
@MainActor
struct OverviewTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// A photo with light, dark and colour, different for each number.
    private func photo(_ number: Int, width: Int, height: Int, warm: Float = 0, in root: URL) throws -> URL {
        let url = root.appending(path: "Photo \(number).jpg")
        let phase = Float(number) * 0.7
        let pixels: [Float] = (0..<(width * height)).flatMap { i -> [Float] in
            let x = Float(i % width) / Float(width), y = Float(i / width) / Float(height)
            let light = 0.1 + 0.75 * (0.5 + 0.5 * sin(4 * x + 3 * y + phase))
            return [min(1, light * (1 + 0.3 * warm)), light * (0.9 + 0.1 * cos(5 * y)), max(0, light * (1 - 0.4 * warm)), 1]
        }
        try StillMedia.encode(pixels, width: width, height: height, preset: .jpeg).write(to: url)
        return url
    }

    private func waitUntil(_ what: Comment, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(600)
        while !condition() {
            try #require(Date() < deadline, what)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func studio(_ root: URL, photos: Int, width: Int = 640, height: Int = 480) async throws -> Studio {
        _ = try await NativeCapabilities.current()
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStills(try (0..<photos).map { try photo($0, width: width, height: height, in: root) })
        try await waitUntil("the import") { !studio.isImporting && studio.clips.count == photos }
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        return studio
    }

    /// RGBA floats of a picture.
    private func pixels(_ image: CGImage) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes.map { Float($0) / 255 }
    }

    private func lab(_ rgba: [Float], _ index: Int) -> SIMD3<Double> {
        OverviewColour.lab(SIMD3((0..<3).map { OverviewColour.linear(Double(rgba[4 * index + $0])) }))
    }

    /// N24-T04: a tile looks like the export made smaller.
    @Test func tilesShowWhatExportWrites() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = try await studio(root, photos: 3, width: 1800, height: 1200)
        let library = try #require(studio.coordinator.map(Studio.SourceLibrary.init))
        studio.selectClip(studio.clips[0].id)
        studio.edit { $0.exposureEV = 0.6; $0.warmth = 0.3; $0.saturation = 1.3 }
        studio.commitDraft()
        studio.selectClip(studio.clips[1].id)
        studio.edit { $0.contrast = 1.3; $0.tint = -0.2; $0.curve = [0, 0.3, 0.5, 0.7, 1] }
        studio.commitDraft()
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        #expect(studio.ungradedClipIDs == [studio.clips[2].id])
        let renderer = try ColorRenderer(backend: .cpu)
        for clip in studio.clips {
            let asset = try #require(studio.mediaLibrary[clip.sourceAssetID])
            let tile = try GradedTiles.photo(clip, asset, library: library, edge: GradedTiles.gridEdge)
            let shown = pixels(try #require(tile.graded.first))
            let full = try library.readStill(asset), recipe = try library.coordinator.recipe(gradeID: clip.workingGradeID)
            let exported = try StillGradeFramePlan.render(full, recipe: recipe, lut: nil, renderer: renderer, plan: nil)
            let written = try StillMedia.encode(exported.rgba, width: full.width, height: full.height, preset: .png)
            let small = try StillMedia.open(written, declareSRGB: true).preview(maxEdge: GradedTiles.gridEdge)
            let width = try #require(tile.graded.first).width, height = try #require(tile.graded.first).height
            #expect(small.width == width && small.height == height)
            let count = width * height
            let distance = (0..<count).reduce(0.0) { $0 + ciede2000(lab(shown, $1), lab(small.rgba, $1)) } / Double(count)
            print("N24-T04 \(asset.name): \(distance) CIEDE2000 on average")
            #expect(distance < 1, "\(asset.name): \(distance)")
        }
    }

    /// Groups follow the light in media order; an odd one is marked only against its own group.
    @Test func groupsAndOddOnes() {
        let ids = (0..<12).map { _ in UUID() }
        var colours: [UUID: SIMD3<Double>] = [:]
        for (n, id) in ids.enumerated() {
            // Six cool photos, then six warm ones. The fourth cool one is far too warm for its group.
            let base = n < 6 ? SIMD3(55.0, -4, -14) : SIMD3(62.0, 12, 30)
            colours[id] = base + SIMD3(Double(n % 3), 0.5 * Double(n % 2), -0.5 * Double(n % 2))
        }
        colours[ids[3]] = SIMD3(56.0, 6, -2)
        let groups = OverviewGroups.groups(ids, colours: colours)
        #expect(groups == [Array(ids[0..<6]), Array(ids[6...])])
        #expect(OverviewGroups.oddOnes(groups, colours: colours) == [ids[3]])
        // Two odd ones in a row stay in their group too.
        var two = colours
        two[ids[4]] = SIMD3(57.0, 7, -1)
        let twoGroups = OverviewGroups.groups(ids, colours: two)
        #expect(twoGroups == [Array(ids[0..<6]), Array(ids[6...])])
        #expect(OverviewGroups.oddOnes(twoGroups, colours: two) == [ids[3], ids[4]])
        // A real change between groups is not odd, and three photos are too few to judge.
        #expect(OverviewGroups.oddOnes([Array(ids[0..<3])], colours: colours).isEmpty)
        let strip = OverviewColour.rgb(OverviewColour.lab(SIMD3(0.2, 0.1, 0.05)))
        #expect(simd_distance(strip, SIMD3(OverviewColour.encoded(0.2), OverviewColour.encoded(0.1), OverviewColour.encoded(0.05))) < 1e-6)
    }

    /// N24-T01: 100 photos show within 2 s, and again within 0.3 s, in a release build:
    /// `THEMEGRADE_N24_TILES=100 swift test -c release -Xswiftc -enable-testing --filter OverviewTests`.
    /// Without the variable it checks the same with 6 photos and no timing. Changing one photo makes only its tile again.
    @Test func tilesAppearQuickly() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = Int(ProcessInfo.processInfo.environment["THEMEGRADE_N24_TILES"] ?? "") ?? 6
        let studio = try await studio(root, photos: photos, width: photos > 6 ? 6000 : 1600, height: photos > 6 ? 4000 : 1200)
        let tiles = GradedTiles(), library = studio.coordinator.map(Studio.SourceLibrary.init)
        let items = studio.clips.compactMap { clip in studio.mediaLibrary[clip.sourceAssetID].map { (clip, $0) } }
        func showAll() async -> Duration {
            let start = ContinuousClock.now
            await withDiscardingTaskGroup { group in
                for (clip, asset) in items {
                    group.addTask { await tiles.load(clip, asset, from: library) }
                }
            }
            return ContinuousClock.now - start
        }
        let first = await showAll()
        #expect(items.allSatisfy { tiles.tile(for: $0.0, $0.1) != nil })
        let again = await showAll()
        print("N24-T01 \(photos) photos: first \(first), again \(again), \(tiles.byteCount / 1_048_576) MB")
        if photos > 6 { #expect(first < .seconds(2 * Double(photos) / 100) && again < .milliseconds(300)) }

        studio.selectClip(items[2].0.id)
        studio.edit { $0.exposureEV = 0.4 }
        studio.commitDraft()
        let changed = try #require(studio.clips.first { $0.id == items[2].0.id })
        #expect(tiles.tile(for: changed, items[2].1) == nil && tiles.tile(for: items[3].0, items[3].1) != nil)
        await tiles.load(changed, items[2].1, from: library)
        #expect(tiles.tile(for: changed, items[2].1) != nil)
        tiles.clear()
        #expect(tiles.byteCount == 0 && tiles.tile(for: items[3].0, items[3].1) == nil)
    }

    /// N24-T03: sliders acting on many photos redraw every tile quickly, and Keep saves one version per photo.
    /// THEMEGRADE_N24_TOGETHER=30 times 30 photos of 6000 by 4000 pixels; run it in a release build.
    @Test func adjustingManyTogether() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let count = Int(ProcessInfo.processInfo.environment["THEMEGRADE_N24_TOGETHER"] ?? "") ?? 4
        let studio = try await studio(root, photos: count, width: count > 4 ? 6000 : 640, height: count > 4 ? 4000 : 480)
        studio.selectClip(studio.clips[1].id)
        studio.edit { $0.exposureEV = 0.5; $0.contrast = 1.4 }
        studio.commitDraft()
        let tiles = GradedTiles(), library = studio.coordinator.map(Studio.SourceLibrary.init)
        func items() -> [(ClipRecord, AssetRecord)] { studio.clips.compactMap { clip in studio.mediaLibrary[clip.sourceAssetID].map { (clip, $0) } } }
        func showAll() async -> Double {
            let start = Date()
            await withDiscardingTaskGroup { group in
                for (clip, asset) in items() { group.addTask { await tiles.load(clip, asset, from: library) } }
            }
            return Date().timeIntervalSince(start)
        }
        _ = await showAll()
        var session = studio.startTogether(Set(studio.clips.map(\.id)))
        #expect(session.recipes.count == count && session.skipped.isEmpty)
        var steps: [Double] = []
        for step in 1...8 {
            session.change.exposure = 0.05 * Double(step)
            session.change.warmth = 0.02 * Double(step)
            tiles.proposals = session.proposals
            steps.append(await showAll())
            #expect(items().allSatisfy { tiles.tile(for: $0.0, $0.1) != nil })
        }
        let median = steps.sorted()[steps.count / 2]
        print("N24-T03 \(count) photos: a slider step redraws them all in \(median) s (median of 8), worst \(steps.max() ?? 0) s")
        if count > 4 { #expect(median < 0.1) }
        // Holding \\ shows each photo as it is now, not the proposal and not the bare original.
        let (clip, asset) = items()[1]
        let now = try #require(tiles.before(for: clip, asset)?.first)
        #expect(now !== tiles.tile(for: clip, asset)?.graded.first && now !== tiles.tile(for: clip, asset)?.original.first)

        // Contrast goes past its end on the photo that already had 1.4, and stops at 1.5.
        session.change.contrast = 0.3
        let kept = studio.keepTogether(session)
        #expect(kept.kept == count && kept.changed.isEmpty)
        let recipe = try studio.coordinator!.recipe(gradeID: studio.clips[1].workingGradeID)
        #expect(abs(recipe.globalOps.exposureEV - 0.9) < 1e-9 && recipe.globalOps.contrast == 1.5 && abs(recipe.globalOps.warmth - 0.16) < 1e-9)
        #expect(try studio.coordinator!.grades(clipID: studio.clips[0].id).first?.label == "Adjusted Together")
        #expect(studio.keepTogether(session).changed.count == count)
    }

    /// The sheet holds every tile; a missing original is named, not hidden.
    @Test func theSheetAndAMissingOriginal() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = try await studio(root, photos: 7)
        let tiles = GradedTiles(), library = studio.coordinator.map(Studio.SourceLibrary.init)
        var drawn: [(name: String, image: CGImage)] = []
        for clip in studio.clips {
            let asset = try #require(studio.mediaLibrary[clip.sourceAssetID])
            await tiles.load(clip, asset, from: library)
            drawn.append((asset.name, try #require(tiles.tile(for: clip, asset)?.graded.first)))
        }
        let sheet = root.appending(path: "Sheet.jpg")
        try ContactSheet.write(drawn, to: sheet)
        let source = try #require(CGImageSourceCreateWithURL(sheet as CFURL, nil))
        let picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(picture.width == 6 * (320 + 12) + 12 && picture.height == 2 * (320 + 26 + 12) + 12)

        // Photos stay where they are, so moving one away leaves its tile without a picture and says why.
        let last = try #require(studio.clips.last), asset = try #require(studio.mediaLibrary[last.sourceAssetID])
        try FileManager.default.moveItem(at: root.appending(path: asset.name), to: root.appending(path: "Moved.jpg"))
        tiles.clear()
        await tiles.load(last, asset, from: library)
        #expect(tiles.tile(for: last, asset) == nil && tiles.failure(for: last, asset) == "Original not found")
    }

    /// A tile that moves while it is being made, as when groups change, still gets its picture.
    @Test func aTileThatMovesStillAppears() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = try await studio(root, photos: 3, width: 1600, height: 1067)
        let library = studio.coordinator.map(Studio.SourceLibrary.init)
        for clip in studio.clips {
            let tiles = GradedTiles(), asset = try #require(studio.mediaLibrary[clip.sourceAssetID])
            let first = Task { await tiles.load(clip, asset, from: library) }
            await Task.yield()
            let second = Task { await tiles.load(clip, asset, from: library) }
            await Task.yield()
            first.cancel()
            await second.value
            #expect(tiles.tile(for: clip, asset) != nil)
        }
    }

    /// A nearly square photo comes out exactly square at tile size. Its tile is still drawn, not called missing.
    @Test func nearlySquarePhotosHaveTiles() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        for (number, size) in [(1001, 1000), (1000, 1001), (1825, 1824), (1824, 1825)].enumerated() {
            studio.importStill(try photo(number, width: size.0, height: size.1, in: root))
        }
        try #require(studio.clips.count == 4, Comment(rawValue: studio.error ?? ""))
        let tiles = GradedTiles(), library = studio.coordinator.map(Studio.SourceLibrary.init)
        for clip in studio.clips {
            let asset = try #require(studio.mediaLibrary[clip.sourceAssetID])
            await tiles.load(clip, asset, from: library)
            #expect(tiles.tile(for: clip, asset) != nil, "\(asset.width) × \(asset.height): \(tiles.failure(for: clip, asset) ?? "")")
        }
        #expect(GradedTiles.reason(ContractError.invalid("The source file has changed.")) == "Can’t show this")
        #expect(GradedTiles.reason(PersistenceError.missing("Can’t find the original of A.jpg")) == "Original not found")
    }

    /// N24-T05: saving a slider stays quick in a project of 2,000 items. Set THEMEGRADE_TEST_LARGE_PROJECT to run it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LARGE_PROJECT"] != nil))
    func savingStaysQuickInABigProject() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let count = Int(ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LARGE_PROJECT"] ?? "") ?? 2000
        let studio = try await studio(root, photos: count, width: 32, height: 24)
        var times: [Duration] = []
        for step in 0..<10 {
            studio.edit { $0.exposureEV = 0.1 * Double(step + 1) }
            times.append(ContinuousClock().measure { studio.commitDraft() })
        }
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let middle = times.sorted()[times.count / 2]
        print("N24-T05 \(count) items: saving a slider takes \(middle) (median of 10)")
        #expect(middle < .milliseconds(50))
    }
}

/// Makes a library to look at the Overview in, from a folder of photos. Set THEMEGRADE_DEMO_LIBRARY to the library
/// folder and THEMEGRADE_DEMO_PHOTOS to the photos. Every photo gets a gentle grade; two get a much warmer one.
@MainActor
struct OverviewDemoLibrary {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_DEMO_LIBRARY"] != nil))
    func makeDemoLibrary() async throws {
        let environment = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: try #require(environment["THEMEGRADE_DEMO_LIBRARY"]))
        let folder = URL(fileURLWithPath: try #require(environment["THEMEGRADE_DEMO_PHOTOS"]))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.prefix(24)
        _ = try await NativeCapabilities.current()
        let studio = Studio(root: root, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStills(Array(files))
        let deadline = Date().addingTimeInterval(900)
        while studio.isImporting || studio.clips.count < files.count {
            try #require(Date() < deadline && studio.error == nil, Comment(rawValue: studio.error ?? "import"))
            try await Task.sleep(for: .milliseconds(20))
        }
        for (number, clip) in studio.clips.enumerated() where number % 6 != 5 {
            studio.selectClip(clip.id)
            studio.edit { $0.contrast = 1.1; $0.warmth = number == 3 || number == 14 ? 0.8 : 0.1 }
            studio.commitDraft()
        }
        #expect(studio.error == nil)
    }
}
