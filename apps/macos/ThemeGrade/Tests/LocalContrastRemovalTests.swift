import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct LocalContrastRemovalTests {
    @Test func stillRemovalIsUndoableAndKeepsTheProtectedColourGrade() async throws {
        _ = try await NativeCapabilities.current()
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Source", red: 0.65, in: root))
        studio.importStill(try photo("Reference", red: 0.35, in: root), asReference: true)
        try #require(studio.error == nil && studio.primaryReference != nil)
        try studio.protectStillRegion(StillReferenceRectangle(0, 0, 350_000, 1_000_000))
        let initial = try applyDetail(in: studio)
        try #require(studio.canRemoveLocalContrast() && initial.appearanceLocks.count == 1)
        let detail = try #require(try studio.lut(for: initial))
        let revision = studio.project?.revision

        studio.fitSelectedReference(alternatives: true)
        #expect(studio.analysis == nil && studio.error == LocalContrastRestriction.selectiveMatch.localizedDescription)
        studio.error = nil
        studio.suggestExamples(previewClosest: true)
        #expect(studio.analysis == nil && studio.error == LocalContrastRestriction.selectiveMatch.localizedDescription)
        studio.error = nil
        studio.exportLUT(to: root.appending(path: "Blocked"))
        #expect(studio.nativeExport == nil && studio.error == LocalContrastRestriction.cubeExport.localizedDescription)
        studio.error = nil
        studio.setLUTStrength(0.25)
        studio.removeLocalContrast()
        #expect(studio.project?.revision == revision && studio.recipe == initial && studio.draft != nil)
        studio.cancelDraft()
        studio.removeLocalContrast()
        var expected = initial
        expected.globalLUT = try detail.withLocalContrast(nil).reference(strength: 0.7)
        try #require(studio.error == nil && studio.recipe == expected && !studio.hasLocalContrast)
        let plain = try #require(try studio.lut(for: expected))
        #expect(plain.localContrast == nil && plain.canonicalVertices == detail.canonicalVertices)
        studio.history(redo: false)
        #expect(studio.hasLocalContrast && studio.recipe == initial)
        studio.history(redo: true)
        #expect(!studio.hasLocalContrast && studio.recipe == expected)
        try #require(studio.coordinator).verifyIntegrity()
    }

    @Test func videoRemovalRetainsKeyframesAndBlocksUnsupportedShotFitsBeforeLaunch() async throws {
        _ = try await NativeCapabilities.current()
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        let movie = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                   subdirectory: "Fixtures"))
        video.open(movie)
        await video.operation?.value
        await video.frameTask?.value
        let samples = try #require(video.source?.frameIndex.samples)
        studio.importStill(try photo("Reference", red: 0.35, in: root), asReference: true)
        let target = try #require(studio.reference)
        let reference = try #require(studio.primaryReference)
        let key = GradeKeyframe(sourceTime: samples[4].pts, ops: OpsV1(exposureEV: 0.25), interpolation: .hold)
        let initial = try applyDetail(in: studio, keys: [key])
        video.synchronizeGrade()
        await video.frameTask?.value
        video.cuts = [4]
        try #require(video.canFitCurrentFrame && studio.canRemoveLocalContrast(video: video))
        let selection = try #require(video.prepareOfflineShotMatch())
        #expect(throws: LocalContrastRestriction.selectiveMatch) {
            try video.fitOfflineReference(target, referenceID: reference.id, label: "Blocked") { _ in Issue.record("Unexpected fit") }
        }
        #expect(throws: LocalContrastRestriction.selectiveMatch) {
            try video.fitOfflineShots(selection) { _ in Issue.record("Unexpected fit") }
        }
        #expect(video.operationJob == nil && video.operation == nil)
        studio.removeLocalContrast(video: video)
        await video.frameTask?.value
        var expected = initial
        let detail = try #require(try studio.lut(for: initial))
        expected.globalLUT = try detail.withLocalContrast(nil).reference(strength: 0.7)
        #expect(video.recipe == expected && studio.recipe == expected && !studio.hasLocalContrast)
        try #require(studio.coordinator).verifyIntegrity()
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func photo(_ name: String, red: Float, in root: URL) throws -> URL {
        let url = root.appending(path: name + ".png")
        var pixels = [Float]()
        for i in 0..<(64 * 64) { pixels += [red, Float(i % 64) / 64, 0.4, 1] }
        try StillMedia.encode(pixels, width: 64, height: 64, preset: .png).write(to: url)
        return url
    }

    private func applyDetail(in studio: Studio, keys: [GradeKeyframe] = []) throws -> RecipeV1 {
        var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 { text += "\(Double(r) / 32) \(Double(g) / 16) \(Double(b) / 16)\n" }
            }
        }
        let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
            .withLocalContrast(.init(shadows: 0.25, midtones: 0.1, highlights: -0.1))
        let state = try #require(studio.coordinator)
        try studio.storeLUT(cube, in: state)
        var next = try #require(studio.recipe)
        next.globalLUT = try cube.reference(strength: 0.7)
        next.globalKeyframes = keys
        studio.commit(next, label: "Colour and local contrast")
        try #require(studio.recipe == next, Comment(rawValue: studio.error ?? "Grade was not applied"))
        return next
    }
}
