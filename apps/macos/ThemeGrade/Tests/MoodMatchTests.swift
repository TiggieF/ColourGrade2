import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

/// N29: Copy the Mood previews first, saves one version, and works on a group.
@MainActor
struct MoodMatchTests {
    private func picture(_ phase: Float, warm: Float) -> [Float] {
        (0..<(240 * 160)).flatMap { i -> [Float] in
            let x = Float(i % 240) / 239, y = Float(i / 240) / 159
            let light = 0.08 + 0.8 * (0.5 + 0.5 * sin(5 * x + 3 * y + phase)), tint = 0.05 * cos(11 * y - 7 * x)
            return [min(1, light * (1 + 0.25 * warm) + tint), light, max(0, light * (1 - 0.45 * warm) - tint), 1]
        }
    }

    private func withStudio(_ photos: Int, _ body: @MainActor (Studio) async throws -> Void) async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // No worker: copying a mood doesn't need one.
        let studio = Studio(root: root.appending(path: "Library"))
        func write(_ name: String, _ rgba: [Float]) throws -> URL {
            let url = root.appending(path: name + ".png")
            try StillMedia.encode(rgba, width: 240, height: 160, preset: .png).write(to: url)
            return url
        }
        for n in 0..<photos { studio.importStill(try write("Photo \(n)", picture(Float(n), warm: 0))) }
        studio.importStill(try write("Golden", picture(2.5, warm: 1)), asReference: true)
        try ok(studio)
        try await body(studio)
    }

    private func ok(_ studio: Studio) throws { try #require(studio.error == nil, Comment(rawValue: studio.error ?? "")) }

    /// How much warmer than blue the photo is with a recipe.
    private func warmth(_ studio: Studio, _ recipe: RecipeV1) throws -> Double {
        let photo = try #require(studio.photo)
        let shown = try ColorRenderer(backend: .cpu).render(photo.rgba, width: photo.width, height: photo.height, recipe: recipe,
                                                            lut: studio.lut(for: recipe), viewProfile: .sRGB).rgba
        return stride(from: 0, to: shown.count, by: 4).reduce(0.0) { $0 + Double(shown[$1] - shown[$1 + 2]) } / Double(shown.count / 4)
    }

    @Test func theMoodIsPreviewedThenKeptAsOneVersion() async throws {
        try await withStudio(1) { studio in
            let state = try #require(studio.coordinator), clip = try #require(studio.clip), base = try #require(studio.recipe)
            let count = try state.grades(clipID: clip.id).count
            await studio.copyMood()?.value
            try ok(studio)
            let live = try #require(studio.liveLook)
            #expect(live.isMood && !live.gentle && live.title == "Mood match 100%" && studio.matchNote == live.note)
            #expect(studio.isPreviewingMatch && studio.recipe == base && studio.photoBatchBlocker != nil)
            let before = try warmth(studio, base), full = try warmth(studio, live.recipe)
            #expect(full > before + 0.05, "\(before) → \(full)")
            studio.setMatchStrength(0.5)
            let half = try warmth(studio, #require(studio.liveLook).recipe)
            #expect(before < half && half < full)
            studio.discardMatch()
            let unchanged = try state.grades(clipID: clip.id).count
            #expect(studio.liveLook == nil && studio.recipe == base && unchanged == count)

            await studio.copyMood()?.value
            studio.keepMatch()
            try ok(studio)
            let kept = try #require(studio.workingVersion), saved = try state.grades(clipID: clip.id).count
            #expect(kept.label == "Mood match 100%" && saved == count + 1 && studio.clip?.acceptedGradeID != kept.id && studio.hasMatchedStill)
            let first = try #require(studio.recipe)

            // Copying it again starts from the photo without the first one, so it adds nothing.
            await studio.copyMood()?.value
            let again = try #require(studio.liveLook)
            #expect(again.start == base && again.recipe == first && again.kind == .mood(replacesTable: false))
            studio.discardMatch()
            studio.history(redo: false)
            #expect(studio.recipe == base)
            try state.verifyIntegrity()
        }
    }

    /// N31: a copied mood's colour can be weaker than its light, and Keep Match saves the table made for both.
    @Test func theMoodsColourHasItsOwnStrength() async throws {
        try await withStudio(1) { studio in
            let state = try #require(studio.coordinator), base = try #require(studio.recipe)
            await studio.copyMood()?.value
            try ok(studio)
            #expect(studio.hasColourStrength && studio.shownColour == 1)
            let full = try warmth(studio, #require(studio.liveLook).recipe), before = try warmth(studio, base)
            studio.setColourStrength(0)
            #expect(studio.liveLook?.isCurrent == false)
            await studio.moodTask?.value
            let live = try #require(studio.liveLook)
            #expect(live.isCurrent && live.recipe.globalLUT?.strength == 1 && live.title == "Mood match, light 100%, colour 0%")
            let noColour = try warmth(studio, live.recipe)
            #expect(abs(noColour - before) < 0.25 * abs(full - before), "\(before) → \(noColour), full \(full)")
            studio.keepMatch()
            try ok(studio)
            let kept = try #require(studio.workingVersion)
            #expect(kept.label == "Mood match, light 100%, colour 0%" && studio.recipe?.globalLUT?.sha256 == live.lut.sha256)
            #expect(studio.liveLook == nil && studio.colourStrength == nil)
            try state.verifyIntegrity()
        }
    }

    @Test func slidersStayAndATableThePersonChoseIsReplacedOnlyWithWarning() async throws {
        try await withStudio(1) { studio in
            studio.edit { $0.exposureEV = 0.3 }
            studio.commitDraft(label: "Exposure")
            var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
            for b in 0...16 { for g in 0...16 { for r in 0...16 { text += "\(Double(r) / 16) \(Double(g) / 16) \(0.05 * Double(b))\n" } } }
            let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
            try studio.storeLUT(cube, in: try #require(studio.coordinator))
            var own = try #require(studio.recipe)
            own.globalLUT = try cube.reference()
            studio.commit(own, label: "Import 3D LUT")
            try ok(studio)
            await studio.copyMood()?.value
            try ok(studio)
            let live = try #require(studio.liveLook)
            #expect(live.kind == .mood(replacesTable: true) && live.note.contains("replaces the LUT") && live.recipe.globalOps == own.globalOps)
            studio.discardMatch()
            #expect(studio.recipe == own)
        }
    }

    @Test func aGroupTakesTheMoodAndEachPhotoCanGoBack() async throws {
        try await withStudio(3) { studio in
            let state = try #require(studio.coordinator), before = Dictionary(uniqueKeysWithValues: studio.clips.map { ($0.id, $0.workingGradeID) })
            for round in 0..<2 {
                let batch = try #require(studio.applyToPhotos(Set(studio.clips.map(\.id)), mode: .copyMood, strength: 0.8), Comment(rawValue: studio.error ?? ""))
                await batch.finished()
                #expect(batch.doneCount == 3 && batch.failedCount == 0)
                if round == 1 { #expect(batch.items.allSatisfy { $0.status == .done("Already has this mood") }) }
            }
            var tables = Set<String>()
            for clip in studio.clips {
                let grade = try state.grade(id: clip.workingGradeID), recipe = try state.recipe(gradeID: grade.id)
                #expect(grade.label == "Mood match 80%" && grade.parentID == before[clip.id] && clip.acceptedGradeID != grade.id)
                #expect(recipe.globalLUT?.strength == 0.8 && recipe.globalOps == .identity)
                tables.insert(try #require(recipe.globalLUT).sha256)
            }
            // Each photo starts somewhere else, so each gets its own table.
            #expect(tables.count == 3)
            try state.verifyIntegrity()
        }
    }

    @Test func withoutAReferenceItSaysWhy() async throws {
        let studio = Studio(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(studio.moodUnavailableReason != nil && studio.copyMood() == nil && studio.error != nil)
    }
}
