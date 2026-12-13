import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct StillLookCalibrationTests {
    @Test func calibratedPhotoKeepsPinsAndReplaysAfterPortableImport() async throws {
        _ = try await NativeCapabilities.current()
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let size = 192
        var seed = UInt64(5009)
        var source = [Float](), target = [Float]()
        for _ in 0..<(size * size) {
            seed = 6364136223846793005 &* seed &+ 1
            let level = 0.2 + Float(seed >> 48) / 100000
            source += [level, level, level, 1]
            target += [level - 0.14, level, level + 0.08, 1]
        }
        let url = root.appending(path: "Neutral.png")
        let ref = root.appending(path: "Teal.png")
        try StillMedia.encode(source, width: size, height: size, preset: .png).write(to: url)
        try StillMedia.encode(target, width: size, height: size, preset: .png).write(to: ref)
        studio.importStill(url)
        studio.importStill(ref, asReference: true)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        try studio.protectStillRegion(StillReferenceRectangle(0, 0, 350_000, 1_000_000))
        let request = try LookCalibration.capture(studio)
        let fit = try await request.fit()
        guard case let .aligned(dx, dy, _, before, after) = fit.method else {
            Issue.record("The identical composition was not recognised.")
            return
        }
        #expect(dx == 0 && dy == 0 && after < before * 0.2)
        let original = try await request.review(fit, settings: .init())
        #expect(original.cube.localContrast == nil)
        var settings = LookCalibration.Settings()
        settings.detailMode = .manual
        settings.manualDetail = .init(shadows: 0.12, midtones: 0.15, highlights: 0.08)
        let review = try await request.review(fit, settings: settings)
        #expect(review.cube.localContrast == settings.manualDetail)
        #expect(review.cube.digest != original.cube.digest)
        #expect(throws: ContractError.self) { try request.apply(original, settings: settings, studio: studio) }
        #expect(studio.recipe == request.base)
        #expect(request.base.appearanceLocks.count == 1)
        #expect(review.recipe.appearanceLocks == request.base.appearanceLocks)
        var softer = LookCalibration.Settings()
        softer.strength = 0.5
        #expect(throws: ContractError.self) { try request.apply(review, settings: softer, studio: studio) }
        #expect(try state.project(id: request.project.id).revision == request.project.revision)
        try request.apply(review, settings: settings, studio: studio)
        #expect(studio.recipe == review.recipe)
        let saved = root.appending(path: "Saved.png")
        studio.exportStill(.png, to: saved)
        await studio.nativeExport?.task.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let beforeImage = try StillMedia.open(url)
        let graded = try StillMedia.open(saved)
        let protected = (size * 80 + 26) * 4
        let outside = (size * 80 + 95) * 4
        for c in 0...2 { #expect(abs(graded.rgba[protected+c] - beforeImage.rgba[protected+c]) < 0.0001) }
        #expect(graded.rgba[outside] < beforeImage.rgba[outside] - 0.1)
        #expect(graded.rgba[outside + 2] > beforeImage.rgba[outside + 2] + 0.06)
        let bundle = root.appending(path: "Saved.themegrade")
        _ = try state.exportProjectBundle(projectID: request.project.id, to: bundle, mediaPolicy: .includeSources)
        let destination = root.appending(path: "Recipient")
        let recipient = try ProjectCoordinator(root: destination)
        let result = try recipient.importBundle(from: bundle)
        #expect(result.linkedAssetIDs.isEmpty)
        let reopened = Studio(root: destination, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(reopened.recipe == review.recipe)
        let replay = root.appending(path: "Replay.png")
        reopened.exportStill(.png, to: replay)
        await reopened.nativeExport?.task.value
        try #require(reopened.error == nil, Comment(rawValue: reopened.error ?? ""))
        #expect(try Data(contentsOf: replay) == Data(contentsOf: saved))
        try recipient.verifyIntegrity()

        let stale = try LookCalibration.capture(studio)
        let alternative = try await stale.fit(paletteOnly: true)
        let suggestion = try await stale.review(alternative, settings: softer)
        studio.removeReference()
        #expect(throws: ContractError.self) { try stale.apply(suggestion, settings: softer, studio: studio) }
        #expect(studio.recipe == review.recipe)
    }
}
