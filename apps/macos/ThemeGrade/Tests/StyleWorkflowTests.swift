import AppKit
import Foundation
import simd
import SwiftUI
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N17: styles in the app, from learning one to using it on many photos.
@MainActor
@Suite(.serialized) struct StyleWorkflowTests {
    // MARK: - Fixtures

    /// The project's sample photo, small, as plain pixels.
    private static let scene: StylePicture = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../Sample/sample-photo.jpg")
        // swiftlint:disable:next force_try
        return StylePicture(try! StillMedia.open(file.standardizedFileURL), maxEdge: 420)
    }()

    private static func changed(_ picture: StylePicture, _ change: (SIMD3<Double>) -> SIMD3<Double>) -> StylePicture {
        var rgba = picture.rgba
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let c = simd_clamp(change(SIMD3(Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2]))), .zero, .one)
            (rgba[i], rgba[i + 1], rgba[i + 2]) = (Float(c.x), Float(c.y), Float(c.z))
        }
        return StylePicture(rgba: rgba, width: picture.width, height: picture.height)
    }

    /// More contrast, warm light and blue shadows.
    private static func look(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let mixed = 0.45 * c + 0.55 * c * c * (3 - 2 * c)
        return mixed + SIMD3(0.07, 0.01, -0.06) * mixed + SIMD3(-0.02, 0, 0.05) * (1 - mixed)
    }

    private static func split(_ line: Double = 0.4) -> StylePicture {
        scene.replacing(PairLayout(kind: .split, sideBySide: true, line: line), first: false, from: changed(scene, look))
    }

    private func write(_ picture: StylePicture, _ title: String, in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        try StillMedia.encode(picture.rgba, width: picture.width, height: picture.height, preset: .png).write(to: url)
        return url
    }

    private func withStudio(_ body: @MainActor (Studio, URL) async throws -> Void) async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(Self.studio(root), root)
    }

    private static func studio(_ root: URL) -> Studio {
        Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
    }

    /// A style whose table is known exactly: it lifts red and lowers blue.
    private func addStyle(_ name: String = "Warm", to studio: Studio) throws -> StyleRecord {
        var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
        for b in 0...16 { for g in 0...16 { for r in 0...16 {
            text += "\(0.05 + 0.95 * Double(r) / 16) \(Double(g) / 16) \(0.9 * Double(b) / 16)\n"
        } } }
        let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
        let start = try #require(try Self.scene.measure())
        return try studio.addStyle(named: name, cube: cube, thumbnail: Self.scene.thumbnail(with: cube),
                                   details: .init(origin: "picture", start: start.values, startVersion: StyleAdapter.version,
                                                  differenceBefore: 12, differenceAfter: 2))
    }

    private func importing(_ picture: StylePicture, _ title: String, _ studio: Studio, _ root: URL) throws {
        studio.importStill(try write(picture, title, in: root))
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
    }

    private func pixels(_ studio: Studio, _ recipe: RecipeV1) throws -> [Float] {
        let photo = try #require(studio.photo)
        return try ColorRenderer(backend: .cpu).render(photo.rgba, width: photo.width, height: photo.height, recipe: recipe,
                                                       lut: studio.lut(for: recipe), viewProfile: .sRGB).rgba
    }

    private func dark(_ c: SIMD3<Double>) -> SIMD3<Double> { 0.5 * c * c + 0.3 * c }
    private func flat(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let grey = simd_dot(c, SIMD3(0.2126, 0.7152, 0.0722))
        return 0.28 + 0.42 * (0.4 * c + 0.6 * SIMD3(repeating: grey))
    }

    // MARK: - N17-T06

    @Test func aStyleIsPreviewedThenKeptOnceOrDiscarded() async throws {
        try await withStudio { studio, root in
            try importing(Self.changed(Self.scene, flat), "Flat", studio, root)
            let state = try #require(studio.coordinator)
            let clip = try #require(studio.clip), original = try #require(studio.recipe)
            let style = try addStyle(to: studio)
            let versions = try state.grades(clipID: clip.id).count

            await studio.useStyle(style)?.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let live = try #require(studio.liveStyle), move = try #require(live.move)
            // A flatter, greyer photo needs more contrast and colour before the style. These are ordinary slider values.
            #expect(move.contrast > 1.02 && move.saturation > 1.02, "\(move)")
            #expect(abs(live.recipe.globalOps.contrast - min(1.5, move.contrast)) < 1e-12)
            #expect(abs(live.recipe.globalOps.saturation - min(2, move.saturation)) < 1e-12)
            #expect(live.recipe.globalLUT?.sha256 == style.lutSHA256 && live.recipe.globalLUT?.strength == 1)
            #expect(try state.grades(clipID: clip.id).count == versions && studio.recipe == original)
            // Everything that reads the saved grade waits for the decision.
            #expect(!studio.canExportStill && !studio.canFitStillReference && !studio.canReviewStillGrade && !studio.canStartPhotoBatch)

            studio.discardStyle()
            #expect(studio.liveStyle == nil && studio.clip?.workingGradeID == clip.workingGradeID)
            #expect(try state.grades(clipID: clip.id).count == versions)

            await studio.useStyle(style)?.value
            studio.setStyleStrength(0.5)
            let half = try #require(studio.liveStyle?.recipe)
            #expect(abs(half.globalOps.contrast - min(1.5, 1 + 0.5 * (move.contrast - 1))) < 1e-12 && half.globalLUT?.strength == 0.5)
            // Trying another style keeps the strength, and turning adapting off leaves only the table.
            let other = try addStyle("Other", to: studio)
            await studio.useStyle(other)?.value
            #expect(studio.liveStyle?.style == other && studio.liveStyle?.strength == 0.5)
            studio.setStyleAdapts(false)
            #expect(studio.liveStyle?.recipe.globalOps == original.globalOps)
            await studio.useStyle(style)?.value
            studio.setStyleAdapts(true)

            studio.keepStyle()
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            #expect(studio.liveStyle == nil && studio.recipe == half)
            #expect(try state.grades(clipID: clip.id).count == versions + 1)
            #expect(studio.workingVersion?.label == "Style “Warm” 50%" && studio.hasMatchedStill)
            #expect(try state.feedback(projectID: try #require(studio.project).id).isEmpty)
            studio.history(redo: false)
            #expect(studio.recipe == original)
        }
    }

    /// N17-T09: a style learned from a faded picture has steep shadows. They must not turn a darker photo black.
    @Test func aSteepStyleKeepsTheDarksOfADarkPhotoAndLeavesItsOwnPictureAlone() async throws {
        try await withStudio { studio, root in
            let faded = Self.changed(Self.scene) { 0.22 + 0.6 * $0 }
            var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
            func steep(_ v: Int) -> Double { min(1, max(0, (Double(v) / 16 - 0.22) / 0.6)) }
            for b in 0...16 { for g in 0...16 { for r in 0...16 {
                text += [r, g, b].map { String(format: "%.6f", steep($0)) }.joined(separator: " ") + "\n"
            } } }
            let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
            let start = try #require(try faded.measure())
            let style = try studio.addStyle(named: "Steep", cube: cube, thumbnail: faded.thumbnail(with: cube), details: .init(
                origin: "picture", start: start.values, startVersion: StyleAdapter.version))

            try importing(Self.changed(Self.scene) { 0.6 * $0 }, "Dark", studio, root)
            await studio.useStyle(style)?.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let photo = try #require(studio.photo)
            let adapted = try StyleAdapter.blackened(from: photo.rgba, to: pixels(studio, try #require(studio.liveStyle?.recipe)))
            let curve = try #require(studio.liveStyle?.recipe.globalOps.curve)
            studio.setStyleAdapts(false)
            let pasted = try StyleAdapter.blackened(from: photo.rgba, to: pixels(studio, try #require(studio.liveStyle?.recipe)))
            #expect(pasted > 0.1 && adapted <= 0.04, "\(pasted) to \(adapted)")
            #expect(curve[0] > 0.05 && zip(curve, curve.dropFirst()).allSatisfy { $0 <= $1 }, "\(curve)")
            studio.discardStyle()

            try importing(faded, "Faded", studio, root)
            await studio.useStyle(style)?.value
            let own = try #require(studio.liveStyle?.move)
            #expect(own.lift < 0.03 && abs(own.black) < 0.01, "\(own)")
        }
    }

    @Test func movingASliderOrPressingEscapeClosesThePreviewAndZeroStrengthSavesNothing() async throws {
        try await withStudio { studio, root in
            try importing(Self.scene, "Plain", studio, root)
            let style = try addStyle(to: studio), original = try #require(studio.recipe)
            await studio.useStyle(style)?.value
            // The style's own picture needs no move.
            let move = try #require(studio.liveStyle?.move)
            #expect(abs(move.exposureEV) < 0.02 && abs(move.contrast - 1) < 0.02 && abs(move.saturation - 1) < 0.02, "\(move)")
            studio.cancelDraft()
            #expect(studio.liveStyle == nil)
            await studio.useStyle(style)?.value
            studio.edit { $0.warmth = 0.1 }
            #expect(studio.liveStyle == nil && studio.draft?.globalLUT == nil)
            #expect(studio.useStyle(style) == nil && studio.error != nil)
            studio.error = nil
            studio.cancelDraft()
            await studio.useStyle(style)?.value
            studio.setStyleStrength(0)
            studio.keepStyle()
            #expect(studio.liveStyle == nil && studio.recipe == original && !studio.hasSavedGrade)
        }
    }

    // MARK: - N17-T05

    @Test func aPhotoKeepsItsLookAfterItsStyleIsRemovedAndTheAppIsReopened() async throws {
        try await withStudio { studio, root in
            try importing(Self.changed(Self.scene, dark), "Dark", studio, root)
            let style = try addStyle(to: studio), kept = try addStyle("Kept", to: studio)
            studio.renameStyle(kept, to: "Kept, renamed")
            await studio.useStyle(style)?.value
            studio.keepStyle()
            let recipe = try #require(studio.recipe), before = try pixels(studio, recipe)
            studio.removeStyle(style)
            #expect(studio.styles.map(\.name) == ["Kept, renamed"])
            #expect(try pixels(studio, recipe) == before)

            let project = try #require(studio.project), clip = try #require(studio.clip)
            let reopened = Self.studio(root)
            reopened.selectProject(project.id)
            reopened.selectClip(clip.id)
            for _ in 0..<200 where reopened.photo == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(reopened.styles.map(\.name) == ["Kept, renamed"] && reopened.recipe == recipe)
            #expect(try pixels(reopened, recipe) == before)
            #expect(try reopened.styles.first.map(reopened.styleCube)?.digest == kept.lutSHA256)
        }
    }

    @Test func aGradeSavedAsAStyleGivesAnotherPhotoTheSameLook() async throws {
        try await withStudio { studio, root in
            try importing(Self.scene, "First", studio, root)
            #expect(studio.saveStyleUnavailableReason == "This photo has no grade yet.")
            studio.edit { $0.contrast = 1.2; $0.warmth = 0.15; $0.shadowRGB = [0, 0.01, 0.03] }
            studio.commitDraft()
            let wanted = try pixels(studio, try #require(studio.recipe))
            await studio.saveGradeAsStyle(named: "Mine")?.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let style = try #require(studio.styles.first)
            #expect(style.name == "Mine" && style.details.origin == "grade" && studio.unusedStyleName("mine") == "mine 2")

            try importing(Self.scene, "Second", studio, root)
            await studio.useStyle(style)?.value
            studio.setStyleAdapts(false)
            let made = try pixels(studio, try #require(studio.liveStyle?.recipe))
            let worst = zip(made, wanted).map { abs($0 - $1) }.max() ?? 1
            #expect(worst < 0.01, "\(worst)")
        }
    }

    // MARK: - N17-T07

    @Test func oneStyleAdaptsToEachPhotoInABatch() async throws {
        try await withStudio { studio, root in
            try importing(Self.scene, "Same", studio, root)
            try importing(Self.changed(Self.scene, flat), "Flat", studio, root)
            try importing(Self.changed(Self.scene, dark), "Dark", studio, root)
            try importing(Self.changed(Self.scene) { 0.9 * $0 }, "Missing", studio, root)
            let state = try #require(studio.coordinator), style = try addStyle(to: studio)
            let named = Dictionary(uniqueKeysWithValues: studio.clips.map { (studio.clipName($0), $0) })
            func clip(_ name: String) throws -> ClipRecord { try #require(named[name + ".png"]) }
            studio.selectClip(try clip("Dark").id)
            try studio.protectStillRegion(StillReferenceRectangle(100_000, 100_000, 500_000, 500_000))
            let locks = try #require(studio.recipe?.appearanceLocks)
            try #require(locks.count == 1)
            let before = try Dictionary(uniqueKeysWithValues: studio.clips.map { ($0.id, try state.grades(clipID: $0.id).count) })
            try FileManager.default.removeItem(at: root.appending(path: "Missing.png"))

            #expect(studio.applyToPhotos(Set(studio.clips.map(\.id)), mode: .useStyle) == nil && studio.error == "Choose a style first.")
            studio.error = nil
            let batch = try #require(studio.applyToPhotos(Set(studio.clips.map(\.id)), mode: .useStyle, strength: 0.8,
                                                          style: BatchStyle(style: style)), Comment(rawValue: studio.error ?? ""))
            await batch.finished()
            #expect(batch.doneCount == 3 && batch.failedCount == 1)
            func result(_ name: String) throws -> RecipeV1 { try state.recipe(gradeID: state.clip(id: try clip(name).id).workingGradeID) }
            let (same, flat, dark) = (try result("Same"), try result("Flat"), try result("Dark"))
            for name in ["Same", "Flat", "Dark"] {
                let recipe = try result(name), item = try clip(name)
                #expect(recipe.globalLUT?.sha256 == style.lutSHA256 && recipe.globalLUT?.strength == 0.8)
                #expect(try state.grades(clipID: item.id).count == (before[item.id] ?? 0) + 1)
                #expect(try state.grade(id: state.clip(id: item.id).workingGradeID).label == "Style “Warm” 80%")
            }
            #expect(abs(same.globalOps.contrast - 1) < 0.02 && flat.globalOps.contrast > 1.02)
            #expect(flat.globalOps != dark.globalOps && dark.appearanceLocks == locks)
            let missing = try clip("Missing")
            #expect(try state.grades(clipID: missing.id).count == before[missing.id])
            #expect(try result("Missing").globalLUT == nil)
        }
    }

    // MARK: - N17-T08

    @Test func aSplitPictureIsLearnedCheckedNamedAndUsed() async throws {
        try await withStudio { studio, root in
            try importing(Self.changed(Self.scene, flat), "Photo", studio, root)
            let lesson = StyleLesson()
            lesson.open([try write(Self.split(), "Sea before and after", in: root)]) { studio.unusedStyleName($0) }
            #expect(lesson.isWorking && !lesson.canSave)
            await lesson.task?.value
            try #require(lesson.problem == nil, Comment(rawValue: lesson.problem ?? ""))
            #expect(lesson.choices.layout.kind == .split && lesson.choices.layout.sideBySide)
            #expect(abs(lesson.choices.layout.line - 0.4) < 0.01 && lesson.choices.beforeFirst, "\(lesson.choices)")
            #expect(lesson.name == "Sea before and after" && lesson.learned != nil && studio.styles.isEmpty)

            // The line moves in small steps from the keyboard, and stays inside the picture.
            let line = lesson.choices.layout.line
            lesson.moveLine(by: 1)
            #expect(abs(lesson.choices.layout.line - line - StyleLesson.lineStep) < 1e-12 && lesson.isWorking && !lesson.canSave)
            lesson.setLine(0)
            #expect(lesson.choices.layout.line == StyleLesson.lineRange.lowerBound)
            lesson.setLine(line)
            await lesson.task?.value
            let learned = try #require(lesson.learned, Comment(rawValue: lesson.problem ?? ""))

            lesson.acceptsWeakResult = true
            lesson.name = "  "
            #expect(!lesson.canSave)
            lesson.name = "Sea"
            let style = try lesson.save(in: studio)
            #expect(studio.styles == [style] && style.name == "Sea" && style.details.origin == "picture")
            #expect(style.lutSHA256 == learned.cube.digest && style.start == learned.result.start)
            await studio.useStyle(style)?.value
            #expect(studio.liveStyle?.style == style && studio.liveStyle?.move != nil)
        }
    }

    @Test func twoSeparateFilesAreLearnedInTheRightOrder() async throws {
        try await withStudio { studio, root in
            let small = Self.scene.resized(width: 300, height: 300 * Self.scene.height / Self.scene.width)
            let graded = Self.changed(small) { c in
                let grey = simd_dot(c, SIMD3(0.2126, 0.7152, 0.0722))
                return Self.look(SIMD3(repeating: grey) + 1.3 * (c - SIMD3(repeating: grey)))
            }
            let lesson = StyleLesson()
            // The graded file comes first, so the app has to notice which one is the before.
            lesson.open([try write(graded, "A graded", in: root), try write(small, "B plain", in: root)])
            await lesson.task?.value
            let learned = try #require(lesson.learned, Comment(rawValue: lesson.problem ?? ""))
            #expect(lesson.usesTwoFiles && !lesson.choices.beforeFirst && !lesson.isWeak && lesson.canSave)
            #expect(learned.result.after < 0.35 * learned.result.before, "\(learned.result.before) to \(learned.result.after)")
            let made = try small.graded(with: learned.cube)
            func difference(_ a: StylePicture, _ b: StylePicture) -> Float {
                zip(a.rgba, b.rgba).reduce(0) { $0 + abs($1.0 - $1.1) } / Float(a.rgba.count)
            }
            #expect(difference(made, graded) < 0.3 * difference(small, graded))
            #expect(try lesson.save(in: studio).details.differenceAfter == learned.result.after)
        }
    }

    @Test func aWeakResultNeedsAnExtraStepAndBadFilesExplainThemselves() async throws {
        try await withStudio { studio, root in
            let lesson = StyleLesson()
            // An ordinary photo has no join, so nothing useful can be learned from it.
            lesson.open([try write(Self.scene, "Ordinary", in: root)])
            await lesson.task?.value
            #expect(lesson.learned == nil || (lesson.isWeak && !lesson.canSave))
            if lesson.isWeak {
                #expect(throws: (any Error).self) { try lesson.save(in: studio) }
                lesson.acceptsWeakResult = true
                #expect(lesson.canSave)
                // Any change asks again.
                lesson.swapSides()
                #expect(!lesson.acceptsWeakResult)
                await lesson.task?.value
            }
            #expect(studio.styles.isEmpty)
            let text = root.appending(path: "notes.txt")
            try Data("hello".utf8).write(to: text)
            lesson.open([text])
            #expect(lesson.problem?.contains("Choose one picture") == true)
            let broken = root.appending(path: "broken.png")
            try Data("not a picture".utf8).write(to: broken)
            lesson.open([broken])
            await lesson.task?.value
            #expect(lesson.problem?.isEmpty == false && !lesson.isWorking)
        }
    }

    /// Every control a screen reader would find, with the name it would read.
    private static func controls(in root: NSObject) -> [(role: String, name: String)] {
        func read(_ element: NSObject, _ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
        }
        let names: Set<NSAccessibility.Role> = [.button, .slider, .textField, .checkBox, .popUpButton, .menuButton, .radioButton]
        var found: [(role: String, name: String)] = []
        if let role = read(root, "accessibilityRole") as? String, names.contains(NSAccessibility.Role(rawValue: role)) {
            let texts = [read(root, "accessibilityLabel"), read(root, "accessibilityTitle"),
                         (read(root, "accessibilityTitleUIElement") as? NSObject).flatMap { read($0, "accessibilityLabel") ?? read($0, "accessibilityValue") }]
            found.append((role, texts.compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""))
        }
        return found + (read(root, "accessibilityChildren") as? [NSObject] ?? []).flatMap { controls(in: $0) }
    }

    /// Draws one view in a real window, which is the only way AppKit controls appear.
    private func draw(_ name: String, _ view: some View, _ ui: WorkspaceUI, width: CGFloat = 884) async throws {
        // SwiftUI builds its accessibility tree only when something asks for it, as VoiceOver does.
        let voiceOver = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if NSApplication.shared.responds(to: voiceOver) {
            NSApplication.shared.perform(voiceOver, with: NSNumber(value: true), with: "AXEnhancedUserInterface" as NSString)
        }
        let host = NSHostingView(rootView: view.environment(ui))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setContentSize(CGSize(width: width, height: host.fittingSize.height))
        for _ in 0..<6 { try await Task.sleep(for: .milliseconds(40)); host.layoutSubtreeIfNeeded() }
        window.setContentSize(CGSize(width: width, height: host.fittingSize.height))
        host.frame = CGRect(x: 0, y: 0, width: width, height: host.fittingSize.height)
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        #expect(host.bounds.height > 60, "\(name)")
        let controls = Self.controls(in: host)
        for control in controls where control.name.isEmpty { Issue.record("\(name): a \(control.role) has no name") }
        #expect(!controls.isEmpty, "\(name)")
        #expect(Set(controls.map(\.name)).count == controls.count, "\(name): two controls share a name: \(controls.map(\.name))")
        if let folder = ProcessInfo.processInfo.environment["STYLE_RENDER_DIR"] {
            let url = URL(fileURLWithPath: folder).appending(path: name + ".png")
            try #require(image.representation(using: .png, properties: [:])).write(to: url)
        }
        window.contentView = nil
        window.close()
    }

    /// Draws each state in a real window. Set STYLE_RENDER_DIR to keep the pictures.
    @Test func everySheetStateDraws() async throws {
        try await withStudio { studio, root in
            let ui = WorkspaceUI()
            let lesson = StyleLesson()
            try await draw("1-empty", LearnStyleSheet(lesson: lesson, studio: studio), ui)
            lesson.open([try write(Self.split(), "Sea", in: root)])
            await lesson.task?.value
            lesson.acceptsWeakResult = true
            try await draw("2-split", LearnStyleSheet(lesson: lesson, studio: studio), ui)
            lesson.open([try write(Self.scene, "Ordinary", in: root)])
            await lesson.task?.value
            try await draw("3-weak-or-unusable", LearnStyleSheet(lesson: lesson, studio: studio), ui)

            try importing(Self.changed(Self.scene, flat), "Photo", studio, root)
            try await draw("4-styles-none", StyleSection(studio: studio).padding(16).background(Desk.panel), ui, width: 332)
            let style = try addStyle(to: studio)
            _ = try addStyle("Faded film", to: studio)
            await studio.useStyle(style)?.value
            try await draw("5-styles-list", StyleSection(studio: studio).padding(16).background(Desk.panel), ui, width: 332)
            try await draw("6-tray", StyleTray(studio: studio, live: try #require(studio.liveStyle)), ui, width: 760)
            studio.discardStyle()
            ui.media.batchStyle = style.id
            try await draw("7-batch", PhotoBatchApplySheet(studio: studio, media: ui.media), ui, width: 500)
        }
    }
}
