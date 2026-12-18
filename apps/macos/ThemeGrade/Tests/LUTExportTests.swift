import Foundation
import os
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N22: one .cube file from a photo, a video, a style or a before-and-after picture.
@MainActor
@Suite(.serialized) struct LUTExportTests {
    private static let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../Sample/sample-photo.jpg").standardizedFileURL

    private func withStudio(_ body: (Studio, URL) async throws -> Void) async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) }), root)
    }

    /// The share of pixels that the file gets within `levels` of 255 of the grade.
    private func share(_ file: LUTFile, _ recipe: RecipeV1, lut: CubeLUT?, within levels: Double) throws -> Double {
        let photo = StylePicture(try StillMedia.open(Self.sample), maxEdge: 420), renderer = try ColorRenderer(backend: .cpu)
        var graded = recipe, through = recipe
        graded.globalKeyframes = []
        (graded.localLayers, graded.appearanceLocks, graded.detail) = ([], [], nil)
        let table = try CubeLUT.parse(file.cube, inputProfile: recipe.inputProfileID, outputProfile: recipe.outputProfileID)
        through = graded
        (through.globalOps, through.globalLUT) = (.identity, try table.reference())
        let wanted = try renderer.render(photo.rgba, width: photo.width, height: photo.height, recipe: graded, lut: lut).rgba
        let shown = try renderer.render(photo.rgba, width: photo.width, height: photo.height, recipe: through, lut: table).rgba
        let off = stride(from: 0, to: wanted.count, by: 4).map { i in (0..<3).map { abs(wanted[i + $0] - shown[i + $0]) }.max() ?? 0 }
        return Double(off.count { Double($0) * 255 <= levels }) / Double(off.count)
    }

    @Test func aPhotoGivesOneFileWithItsColours() async throws {
        try await withStudio { studio, root in
            studio.importStill(Self.sample)
            #expect { try studio.lutFile()() } throws: { $0.localizedDescription == "There is no grade to save yet." }
            var recipe = try #require(studio.recipe)
            recipe.globalOps = OpsV1(exposureEV: 0.25, warmth: 0.2, contrast: 1.15, saturation: 1.25)
            studio.commit(recipe, label: "By hand")
            studio.addArea(.line)
            studio.edit { $0.exposureEV = -1 }
            studio.commitDraft(label: "Exposure")
            try #require(studio.error == nil && studio.recipe?.localLayers.count == 1, Comment(rawValue: studio.error ?? ""))
            let file = try studio.lutFile()()
            #expect(file.name == "sample-photo look" && file.leavesOut == ["the areas"])
            #expect(file.message == "A LUT carries only colour. This one leaves out the areas. Very close to how it looks in ThemeGrade.")
            #expect(try share(file, recipe, lut: nil, within: 2) > 0.999)

            let url = root.appending(path: "My look.cube")
            try studio.write(file, to: url)
            // Saving again under the same name replaces it, as the save panel promises.
            try studio.write(file, to: url)
            #expect(try Data(contentsOf: url) == file.cube && studio.status.hasPrefix("Saved “My look.cube”. A LUT carries only colour."))
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["Library", "My look.cube"])
        }
    }

    @Test func aStyleAndABeforeAndAfterGiveTheirOwnTables() async throws {
        try await withStudio { studio, root in
            let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB,
                                  globalOps: OpsV1(exposureEV: 0.2, warmth: 0.3, contrast: 1.2))
            let before = StylePicture(try StillMedia.open(Self.sample), maxEdge: 420)
            let after = try ColorRenderer(backend: .cpu).render(before.rgba, width: before.width, height: before.height, recipe: recipe).rgba
            var files: [URL] = []
            for (name, pixels) in [("Before", before.rgba), ("After", after)] {
                let url = root.appending(path: name + ".png")
                try StillMedia.encode(pixels, width: before.width, height: before.height, preset: .png).write(to: url)
                files.append(url)
            }
            let lesson = StyleLesson()
            lesson.open(files) { $0 }
            let clock = ContinuousClock.now
            while lesson.isWorking, ContinuousClock.now - clock < .seconds(60) { try await Task.sleep(for: .milliseconds(20)) }
            let learned = try #require(lesson.learned)
            let style = try lesson.save(in: studio)
            for file in [LUTFile.make(learned.cube, name: "Learned"), LUTFile.make(try studio.styleCube(style), name: style.name)] {
                let back = try CubeLUT.parse(file.cube, inputProfile: .sRGB, outputProfile: .sRGB)
                #expect(back.canonicalVertices == learned.cube.canonicalVertices && file.closeness == .looksTheSame)
            }
        }
    }

    @Test func aVideoGivesTheColoursOfTheFrameOnScreen() async throws {
        try await withStudio { studio, _ in
            let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov", subdirectory: "Fixtures"))
            let video = VideoStudio(studio: studio)
            defer { video.close() }
            video.open(movie)
            await video.operation?.value
            await video.frameTask?.value
            video.seek(1)
            await video.frameTask?.value
            video.setRangeStart()
            video.previewDraft(exposure: 0.5, saturation: 1.3)
            await video.frameTask?.value
            video.applyGrade()
            await video.operation?.value
            await video.frameTask?.value
            let recipe = try #require(video.recipe)
            try #require(!recipe.globalKeyframes.isEmpty && video.issue == nil)
            let file = try video.lutFile()()
            var shown = recipe
            (shown.globalKeyframes, shown.globalOps) = ([], OpsV1(exposureEV: 0.5, saturation: 1.3))
            #expect(recipe.inputProfileID == .rec709 && file.notes.first?.contains("the frame on screen") == true)
            #expect(String(decoding: file.cube.prefix(200), as: UTF8.self).contains("Rec. 709 video"))
            #expect(try share(file, shown, lut: nil, within: 2) > 0.995)
        }
    }

    // MARK: - Every pass mark on real photos, for tools/evaluation/lut_files.py

    private struct Row: Encodable { let grade: String; let size: Int; let closeness: String; let error, worst, seconds: Double }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_EVAL_LUT"] != nil,
                   "Needs the photos that tools/evaluation/lut_files.py prepares."))
    func measureOnPhotos() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["THEMEGRADE_EVAL_LUT"] ?? "")
        let photos = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }.map { try StillMedia.open($0, declareSRGB: true) }
        let renderer = try ColorRenderer(backend: .cpu)
        let grades = try JSONDecoder().decode([String: [Double]].self, from: Data(contentsOf: folder.appending(path: "grades.json")))
        var rows: [Row] = []
        for (name, v) in grades.sorted(by: { $0.key < $1.key }) {
            var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB, globalOps:
                OpsV1(exposureEV: v[0], warmth: v[1], tint: v[2], contrast: v[3], curve: Array(v[4..<9]), shadowRGB: Array(v[9..<12]),
                      highlightRGB: Array(v[12..<15]), saturation: v[15]))
            let start = ContinuousClock.now
            let file = try renderer.exportCube(recipe: recipe)
            let seconds = (ContinuousClock.now - start) / .seconds(1)
            let table = try CubeLUT.parse(file.cube, inputProfile: .sRGB, outputProfile: .sRGB)
            let graded = recipe
            (recipe.globalOps, recipe.globalLUT) = (.identity, try table.reference())
            let through = recipe, worsts = OSAllocatedUnfairLock(initialState: [Double]())
            DispatchQueue.concurrentPerform(iterations: photos.count) { index in
                let photo = photos[index]
                guard let renderer = try? ColorRenderer(backend: .cpu),
                      let right = try? renderer.render(photo.rgba, width: photo.width, height: photo.height, recipe: graded).rgba,
                      let shown = try? renderer.render(photo.rgba, width: photo.width, height: photo.height, recipe: through, lut: table).rgba
                else { return }
                // Pixels by how far off they are, in hundredths of a level.
                var counts = [Int](repeating: 0, count: 25_501)
                for i in stride(from: 0, to: right.count, by: 4) {
                    let off = max(abs(right[i] - shown[i]), abs(right[i + 1] - shown[i + 1]), abs(right[i + 2] - shown[i + 2]))
                    counts[Int((off * 25_500).rounded(.up))] += 1
                }
                var left = right.count / 4 - Int(0.999 * Double(right.count / 4 - 1)), level = counts.count - 1
                while left > counts[level] { left -= counts[level]; level -= 1 }
                let worst = Double(level) / 100
                worsts.withLock { $0.append(worst) }
            }
            let found = worsts.withLock { $0 }
            try #require(found.count == photos.count)
            let worst = found.max() ?? 0
            rows.append(Row(grade: name, size: file.size, closeness: "\(file.closeness)", error: file.error * 255,
                            worst: worst, seconds: seconds))
        }
        try JSONEncoder().encode(rows).write(to: folder.appending(path: "answers.json"))
    }
}
