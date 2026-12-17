import Foundation
import Testing
import ThemeGradeContracts
@testable import ThemeGradePersistence

/// N28: where a video's colour format is kept, and that older libraries read as before.
struct VideoColorFormatStorageTests {
    private func library(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func clip(_ root: URL, format: String? = nil, codec: String = "h264", bitDepth: Int = 8) throws -> (VideoAssetInput, RecipeV1) {
        let source = root.appending(path: "\(UUID()).mov")
        let bytes = Data("Colour format storage \(UUID())".utf8)
        try bytes.write(to: source)
        let index = Data("""
            {"schema_version":"1.0.0","samples":[
                {"sample_index":0,"pts":{"ticks":"0","timescale":25},"duration":{"ticks":"1","timescale":25},
                 "decode_sample_reference":0,"is_sync_sample":true}]}
            """.utf8)
        var input = try VideoAssetInput(url: source, width: 320, height: 240, sourceStart: RationalTime(ticks: 0, timescale: 25),
            sourceEnd: RationalTime(ticks: 1, timescale: 25), frameIndex: index, codec: codec, bitDepth: bitDepth,
            expectedSourceDigest: ContentDigest.sha256(bytes))
        if let format { input.colorFormat = format }
        return (input, RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709))
    }

    @Test func theRecognisedFormatIsKeptAndOrdinaryVideoAddsNothing() throws {
        try library { root in
            let state = try ProjectCoordinator(root: root.appending(path: "Library"))
            let project = try state.createProject(name: "Formats", themeID: state.createTheme(name: "Theme").id)
            let (plain, plainRecipe) = try clip(root)
            _ = try state.importVideo(projectID: project.id, expectedRevision: 1, asset: plain, recipe: plainRecipe)
            let (log, logRecipe) = try clip(root, format: "s-log3-s-gamut3-cine", codec: "prores4444", bitDepth: 12)
            _ = try state.importVideo(projectID: project.id, expectedRevision: 2, asset: log, recipe: logRecipe)

            // A clip from before N28 has no entry either, so it reads exactly like this one.
            let ordinary = try state.asset(id: plain.id)
            #expect(ordinary.colorFormat == "rec709" && !ordinary.hasChosenColorFormat)
            let manifest = try CanonicalJSON.decode(WireValue.self, from: state.artifact(digest: ordinary.probeDigest))
            #expect(try #require(manifest.objectValue)["color_format"] == nil)
            let restored = try state.asset(id: log.id)
            #expect(restored.colorFormat == "s-log3-s-gamut3-cine" && restored.recognisedColorFormat == restored.colorFormat)
            #expect(!restored.hasChosenColorFormat)

            for wrong in ["", "S-Log3", "a b", "../x", String(repeating: "a", count: 41)] {
                let (bad, badRecipe) = try clip(root, format: wrong)
                #expect(throws: PersistenceError.self) {
                    try state.importVideo(projectID: project.id, expectedRevision: 3, asset: bad, recipe: badRecipe)
                }
            }
            try state.verifyIntegrity()
        }
    }

    @Test func aChoiceIsKeptTravelsWithTheProjectAndLeavesTheGradeAlone() throws {
        try library { root in
            let home = root.appending(path: "Library")
            let state = try ProjectCoordinator(root: home)
            let project = try state.createProject(name: "Formats", themeID: state.createTheme(name: "Theme").id)
            let (input, recipe) = try clip(root)
            _ = try state.importVideo(projectID: project.id, expectedRevision: 1, asset: input, recipe: recipe)
            let grade = try state.clip(id: input.clipID).workingGradeID

            let first = try state.setVideoColorFormat(projectID: project.id, expectedRevision: 2, clipID: input.clipID, format: "v-log-v-gamut")
            #expect(first.afterRevision == 3)
            _ = try state.setVideoColorFormat(projectID: project.id, expectedRevision: 3, clipID: input.clipID, format: "pq")
            #expect(throws: PersistenceError.self) {
                try state.setVideoColorFormat(projectID: project.id, expectedRevision: 2, clipID: input.clipID, format: "hlg")
            }
            let chosen = try state.asset(id: input.id)
            #expect(chosen.colorFormat == "pq" && chosen.recognisedColorFormat == "rec709" && chosen.hasChosenColorFormat)
            #expect(try state.clip(id: input.clipID).workingGradeID == grade && state.recipe(gradeID: grade) == recipe)

            // Choosing the same format again changes nothing. Keeping a clip as it is still counts as a choice.
            let again = try state.setVideoColorFormat(projectID: project.id, expectedRevision: 4, clipID: input.clipID, format: "pq")
            #expect(again.afterRevision == 4)
            let (kept, keptRecipe) = try clip(root)
            _ = try state.importVideo(projectID: project.id, expectedRevision: 4, asset: kept, recipe: keptRecipe)
            _ = try state.setVideoColorFormat(projectID: project.id, expectedRevision: 5, clipID: kept.clipID, format: "rec709")
            #expect(try state.asset(id: kept.id).hasChosenColorFormat)

            let reopened = try ProjectCoordinator(root: home)
            #expect(try reopened.asset(id: input.id).colorFormat == "pq")
            let bundle = root.appending(path: "Formats.themegrade")
            _ = try reopened.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)
            let other = try ProjectCoordinator(root: root.appending(path: "Other"))
            _ = try other.importBundle(from: bundle)
            let received = try other.asset(id: input.id)
            #expect(received.colorFormat == "pq" && received.hasChosenColorFormat)
            try other.verifyIntegrity()
            try reopened.verifyIntegrity()
        }
    }
}
