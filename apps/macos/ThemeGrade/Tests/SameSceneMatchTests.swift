import AppKit
import Foundation
import simd
import SwiftUI
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

/// N20: Match to Reference copies the whole look of a same-scene reference by itself, and fits the sliders otherwise.
@MainActor
struct SameSceneMatchTests {
    private static let scene: StylePicture = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../Sample/sample-photo.jpg")
        // swiftlint:disable:next force_try
        return StylePicture(try! StillMedia.open(file.standardizedFileURL), maxEdge: 420)
    }()

    /// Warm light, blue shadows and more contrast: more than the sliders can do.
    private static func look(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let mixed = 0.45 * c + 0.55 * c * c * (3 - 2 * c)
        return mixed + SIMD3(0.07, 0.01, -0.06) * mixed + SIMD3(-0.02, 0, 0.05) * (1 - mixed)
    }

    private static func changed(_ change: (SIMD3<Double>, Int, Int) -> SIMD3<Double>) -> StylePicture {
        var rgba = scene.rgba
        for y in 0..<scene.height {
            for x in 0..<scene.width {
                let i = (y * scene.width + x) * 4
                let c = simd_clamp(change(SIMD3(Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2])), x, y), .zero, .one)
                (rgba[i], rgba[i + 1], rgba[i + 2]) = (Float(c.x), Float(c.y), Float(c.z))
            }
        }
        return StylePicture(rgba: rgba, width: scene.width, height: scene.height)
    }

    private static let finished = changed { c, _, _ in look(c) }

    private func write(_ picture: StylePicture, _ title: String, in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        try StillMedia.encode(picture.rgba, width: picture.width, height: picture.height, preset: .png).write(to: url)
        return url
    }

    private static func studio(_ root: URL) -> Studio {
        Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
    }

    private func withStudio(reference: StylePicture, _ body: @MainActor (Studio, URL, Runner) async throws -> Void) async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Self.studio(root)
        studio.importStill(try write(Self.scene, "Photo", in: root))
        studio.importStill(try write(reference, "Finished", in: root), asReference: true)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        try await body(studio, root, Runner())
    }

    /// Stands in for the worker, adds half a stop, and remembers what it was asked.
    private final class Runner: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [RecipeV1] = []
        var recipes: [RecipeV1] { lock.withLock { seen } }
        var run: AnalysisRunner {
            { _, payload, _ in
                let recipe = try CanonicalJSON.decode(RecipeV1.self, from: CanonicalJSON.encode(#require(payload["base_recipe"])))
                self.lock.withLock { self.seen.append(recipe) }
                var ops = recipe.globalOps
                ops.exposureEV += 0.5
                return try matchReply(ops)
            }
        }
    }

    private func match(_ studio: Studio, _ runner: Runner, adjustable: Bool = false) async throws {
        studio.fitSelectedReference(adjustable: adjustable, run: runner.run)
        while let task = studio.analysis?.task { await task.value }
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
    }

    /// The mean difference in encoded values between the photo with a recipe and a picture.
    private func distance(_ studio: Studio, _ recipe: RecipeV1, to picture: StylePicture, where counts: (Int, Int) -> Bool = { _, _ in true }) throws -> Double {
        let photo = try #require(studio.photo), clip = try #require(studio.clip)
        let shown = try StillGradeFramePlan.render(photo, recipe: recipe, lut: studio.lut(for: recipe),
                                                   renderer: ColorRenderer(backend: .cpu),
                                                   plan: studio.stillPreviewPlan(for: studio.recipe ?? recipe, gradeID: clip.workingGradeID)).rgba
        var total = 0.0, count = 0.0
        for y in 0..<picture.height {
            for x in 0..<picture.width where counts(x, y) {
                let i = (y * picture.width + x) * 4
                for c in 0..<3 { total += Double(abs(shown[i + c] - picture.rgba[i + c])) }
                count += 3
            }
        }
        return total / count
    }

    @Test func theSameSceneCopiesTheWholeLookAndKeepSavesOneVersion() async throws {
        try await withStudio(reference: Self.finished) { studio, root, runner in
            let state = try #require(studio.coordinator), original = try #require(studio.clip), base = try #require(studio.recipe)
            let revision = studio.project?.revision, count = try state.grades(clipID: original.id).count
            try await match(studio, runner)

            // The preview is the finished look itself, at full strength, and nothing is saved yet.
            let live = try #require(studio.liveLook)
            #expect(runner.recipes.isEmpty && studio.isPreviewingMatch && studio.isPreviewing && studio.shownStrength == 1)
            #expect(studio.matchNote == live.note && !live.gentle && studio.hasMatchedStill && studio.candidates.isEmpty)
            let before = try distance(studio, base, to: Self.finished), after = try distance(studio, live.recipe(at: 1), to: Self.finished)
            #expect(after < 0.006 && after < before * 0.15, "\(before) → \(after)")
            let during = try state.grades(clipID: original.id).count
            #expect(studio.project?.revision == revision && studio.recipe == base && during == count)
            #expect(studio.primaryReference?.strength == 0.7)
            #expect(throws: (any Error).self) { try state.artifact(digest: live.lut.sha256) }
            #expect(studio.exportUnavailableReason != nil && studio.styleUnavailableReason != nil && studio.photoBatchBlocker != nil)
            #expect(!studio.canReviewStillGrade && !studio.canExportStill)

            // Strength is live and never touches the strength saved for the ordinary match.
            studio.setMatchStrength(0.5)
            studio.finishStrengthChange()
            let half = try distance(studio, live.recipe(at: studio.shownStrength), to: Self.finished)
            #expect(after < half && half < before && studio.strength == 0.7 && studio.primaryReference?.strength == 0.7 && studio.project?.revision == revision)

            // At 0% nothing changes, so Keep Match saves nothing.
            studio.setMatchStrength(0)
            #expect(live.recipe(at: 0) == base)
            studio.keepMatch()
            let unchanged = try state.grades(clipID: original.id).count
            #expect(studio.liveLook == nil && studio.strength == 0.7 && studio.recipe == base && unchanged == count)

            // Discard also saves nothing.
            try await match(studio, runner)
            studio.discardMatch()
            #expect(studio.liveLook == nil && studio.strength == 0.7 && !studio.isPreviewing && studio.project?.revision == revision)

            // Keep saves exactly one version at the strength on screen, and approves nothing.
            try await match(studio, runner)
            studio.setMatchStrength(0.8)
            let chosen = try #require(studio.liveLook).recipe
            #expect(chosen.globalLUT?.strength == 0.8)
            studio.keepMatch()
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let kept = try #require(studio.workingVersion), saved = try state.grades(clipID: original.id).count
            #expect(studio.recipe == chosen && kept.label == "Full look match 80%" && saved == count + 1)
            #expect(studio.liveLook == nil && studio.strength == 0.7 && studio.clip?.acceptedGradeID != kept.id)
            #expect(studio.hasMatchedStill && studio.canReviewStillGrade)
            studio.history(redo: false)
            #expect(studio.recipe == base)
            studio.history(redo: true)
            #expect(studio.recipe == chosen)
            try state.verifyIntegrity()
            let reopened = Self.studio(root)
            let project = try #require(studio.project)
            #expect(try #require(reopened.coordinator).recipe(gradeID: kept.id) == chosen && reopened.projects.contains { $0.id == project.id })
        }
    }

    @Test func matchingAgainReplacesTheCopiedLook() async throws {
        try await withStudio(reference: Self.finished) { studio, _, runner in
            let base = try #require(studio.recipe)
            try await match(studio, runner)
            studio.keepMatch()
            let first = try #require(studio.recipe)

            // The same match again starts from the photo without the first one, so it learns the same table.
            try await match(studio, runner)
            let again = try #require(studio.liveLook)
            #expect(again.start == base && again.lut.sha256 == first.globalLUT?.sha256)

            // Adjustable Match, from the open preview, fits the sliders on the photo without the copied look.
            try await match(studio, runner, adjustable: true)
            #expect(studio.liveLook == nil && studio.isPreviewingLiveMatch && studio.strength == 0.7)
            #expect(runner.recipes == [base])
            studio.keepMatch()
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            #expect(studio.recipe?.globalLUT == nil && studio.recipe?.globalOps.exposureEV == 0.35)

            // And a copied look replaces the sliders that match set.
            try await match(studio, runner)
            #expect(studio.liveLook?.start == base)
            studio.keepMatch()
            #expect(studio.recipe == first)
            try #require(studio.coordinator).verifyIntegrity()
        }
    }

    @Test func handChangesAndProtectedPlacesStay() async throws {
        // The finished picture left the label alone, as a person would.
        let label = { (x: Int, _: Int) in x < Self.scene.width * 3 / 10 }
        let reference = Self.changed { c, x, y in label(x, y) ? c : Self.look(c) }
        try await withStudio(reference: reference) { studio, _, runner in
            try studio.protectStillRegion(StillReferenceRectangle(0, 0, 300_000, 1_000_000))
            studio.edit { $0.exposureEV = 0.4 }
            studio.commitDraft(label: "Exposure")
            let base = try #require(studio.recipe)
            try await match(studio, runner)
            let live = try #require(studio.liveLook), chosen = live.recipe(at: 1)
            #expect(chosen.globalOps == base.globalOps && chosen.appearanceLocks == base.appearanceLocks)
            let open = try distance(studio, chosen, to: reference) { x, _ in x > Self.scene.width * 32 / 100 }
            let protected = try distance(studio, chosen, to: reference) { x, _ in x < Self.scene.width * 28 / 100 }
            #expect(open < 0.008 && protected < 0.003, "\(open) \(protected)")
            studio.keepMatch()
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            #expect(studio.recipe == chosen)
        }
    }

    @Test func otherReferencesStillFitTheSliders() async throws {
        let other = StylePicture(rgba: (0..<(300 * 200)).flatMap { i -> [Float] in
            let (x, y) = (Float(i % 300), Float(i / 300))
            return [0.5 + 0.4 * sin(x / 17 + y / 31), 0.5 + 0.3 * sin(y / 13), 0.4 + 0.3 * cos(x / 23 - y / 9), 1]
        }, width: 300, height: 200)
        try await withStudio(reference: other) { studio, _, runner in
            try await match(studio, runner)
            #expect(studio.liveLook == nil && runner.recipes.count == 1 && studio.isPreviewingLiveMatch && studio.strength == 0.7)
        }
    }

    /// Half of the scene is lit differently, which one look can't follow.
    @Test func aReferenceThatAlsoChangesByPlaceGivesItsOverallLook() async throws {
        let dusk = Self.changed { c, x, _ in x > Self.scene.width / 2 ? c * 0.35 : c * SIMD3(1, 0.95, 0.8) }
        try await withStudio(reference: dusk) { studio, _, runner in
            let base = try #require(studio.recipe)
            try await match(studio, runner)
            let live = try #require(studio.liveLook), photo = try #require(studio.photo)
            let turned = try SameSceneLook.reversed(photo.rgba, width: photo.width, height: photo.height, by: live.cube)
            let before = try distance(studio, base, to: dusk), after = try distance(studio, live.recipe, to: dusk)
            #expect(live.gentle && studio.matchNote == live.note && live.note.contains("overall look") && runner.recipes.isEmpty)
            #expect(after < before * 0.7 && turned <= SameSceneLook.mostReversed, "\(before) → \(after), \(turned)")
        }
    }

    /// A moment later someone walked in and a light changed, so a tenth of the reference shows something else.
    @Test func thingsThatMovedDoNotStopTheWholeLook() async throws {
        let (width, height) = (Self.scene.width, Self.scene.height)
        let person = { (x: Int, y: Int) in abs(x - width / 3) < width / 12 && abs(y - height * 3 / 5) < height / 5 }
        let light = { (x: Int, y: Int) in (x - width * 3 / 4) * (x - width * 3 / 4) + (y - height / 3) * (y - height / 3) < width * width / 225 }
        let reference = Self.changed { c, x, y in
            person(x, y) ? SIMD3(0.04, 0.05, 0.06) : light(x, y) ? Self.look(SIMD3(0.95, 0.7, 0.2)) : Self.look(c)
        }
        try await withStudio(reference: reference) { studio, _, runner in
            try await match(studio, runner)
            let live = try #require(studio.liveLook)
            let still = try distance(studio, live.recipe, to: reference) { !person($0, $1) && !light($0, $1) }
            #expect(runner.recipes.isEmpty && still < 0.01, "\(still)")
        }
    }

    /// The limit that refuses a look: it must not turn the photo's own light and dark around.
    @Test func turnedAroundDetailIsMeasured() throws {
        func cube(_ change: (Double) -> Double) throws -> CubeLUT {
            var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
            for b in 0...16 { for g in 0...16 { for r in 0...16 {
                text += [r, g, b].map { "\(change(Double($0) / 16))" }.joined(separator: " ") + "\n"
            } } }
            return try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
        }
        func reversed(_ change: (Double) -> Double) throws -> Double {
            try SameSceneLook.reversed(Self.scene.rgba, width: Self.scene.width, height: Self.scene.height, by: cube(change))
        }
        #expect(try reversed { $0 } == 0)
        #expect(try reversed { $0 * $0 * (3 - 2 * $0) } == 0)
        #expect(try reversed { 1 - $0 } > 0.2)
        #expect(try reversed { $0 < 0.5 ? $0 : 1 - $0 } > SameSceneLook.mostReversed)
    }

    @Test func choicesThePersonMadeKeepTheOrdinaryMatch() async throws {
        try await withStudio(reference: Self.finished) { studio, _, runner in
            // Only some aspects.
            studio.toggleFacet(.palette)
            try await match(studio, runner)
            #expect(studio.liveLook == nil && runner.recipes.count == 1)
            studio.discardMatch()
            studio.toggleFacet(.palette)

            // A table the person chose stays, and the match works with it.
            var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
            for b in 0...16 { for g in 0...16 { for r in 0...16 { text += "\(Double(r) / 16) \(Double(g) / 16) \(0.9 * Double(b) / 16)\n" } } }
            let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
            try studio.storeLUT(cube, in: try #require(studio.coordinator))
            var own = try #require(studio.recipe)
            own.globalLUT = try cube.reference()
            studio.commit(own, label: "Import 3D LUT")
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            try await match(studio, runner)
            #expect(studio.liveLook == nil && runner.recipes.last?.globalLUT == own.globalLUT)
            studio.keepMatch()
            #expect(studio.recipe?.globalLUT == own.globalLUT)
        }
    }

    @Test func anythingElseClosesThePreview() async throws {
        try await withStudio(reference: Self.finished) { studio, root, runner in
            let base = try #require(studio.recipe)
            let closing: [(String, () throws -> Void)] = [
                ("edit", { studio.edit { $0.exposureEV = 0.2 }; studio.cancelDraft() }),
                ("escape", { studio.cancelDraft() }),
                ("version", { studio.previewVersion(try #require(studio.clip).workingGradeID); studio.cancelDraft() }),
                ("reference", { studio.importStill(try self.write(Self.scene, "Other", in: root), asReference: true) })
            ]
            for (name, close) in closing {
                try await match(studio, runner)
                try #require(studio.liveLook != nil, Comment(rawValue: name))
                try close()
                #expect(studio.liveLook == nil && studio.shownStrength == 0.7 && studio.recipe == base, "\(name)")
            }
        }
    }

    /// Draws the photo workspace with the preview open. Set SAME_SCENE_RENDER_DIR to keep the picture.
    @Test func thePreviewDrawsWithItsChoices() async throws {
        try await withStudio(reference: Self.finished) { studio, _, runner in
            try await match(studio, runner)
            while studio.preparingStillPreview { try await Task.sleep(for: .milliseconds(20)) }
            let ui = WorkspaceUI()
            ui.stillPage = .match
            let host = NSHostingView(rootView: StillWorkspace(studio: studio, video: VideoStudio(studio: studio)).environment(ui))
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 780), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            for _ in 0..<8 { try await Task.sleep(for: .milliseconds(40)); host.layoutSubtreeIfNeeded() }
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            if let folder = ProcessInfo.processInfo.environment["SAME_SCENE_RENDER_DIR"] {
                try #require(image.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: folder).appending(path: "same-scene-preview.png"))
            }
            window.contentView = nil
            window.close()
        }
    }
}
