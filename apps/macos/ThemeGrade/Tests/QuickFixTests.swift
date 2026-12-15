import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N10: the quick fixes from the 15 December UI review.
@MainActor
struct QuickFixTests {
    @Test func exportStaysQuietUntilThePhotoHasASavedGrade() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(!studio.exportIsProminent && studio.exportUnavailableReason == "Open a photo first.")
        studio.importStill(try photo("Source", red: 0.3, in: root))
        #expect(studio.canExportStill && !studio.hasSavedGrade && !studio.exportIsProminent)
        #expect(studio.exportUnavailableReason == nil)

        studio.edit { $0.exposureEV = 0.5 }
        #expect(!studio.canExportStill && !studio.exportIsProminent)
        #expect(studio.exportUnavailableReason?.contains("unsaved change") == true)
        studio.commitDraft()
        #expect(studio.hasSavedGrade && studio.exportIsProminent)

        studio.toggleBypass()
        #expect(!studio.exportIsProminent && studio.exportUnavailableReason?.contains("Show the grade again") == true)
        studio.toggleBypass()
        #expect(studio.exportIsProminent)
    }

    @Test func readoutStartsHiddenAndRemembersBeingShown() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: Preference.stillReadout)
        defer {
            if let saved { defaults.set(saved, forKey: Preference.stillReadout) }
            else { defaults.removeObject(forKey: Preference.stillReadout) }
        }
        defaults.removeObject(forKey: Preference.stillReadout)
        let first = WorkspaceUI()
        #expect(!first.stillScopes)
        first.stillScopes = true
        #expect(WorkspaceUI().stillScopes)
        first.stillScopes = false
        #expect(!WorkspaceUI().stillScopes)
    }

    @Test func libraryHidesInNarrowWindowsAndReturnsWhenWide() {
        let ui = WorkspaceUI()
        ui.fitLibrary(toWindowWidth: 1380)
        #expect(ui.showsLibrary && !ui.libraryAutoHidden)
        ui.fitLibrary(toWindowWidth: 1024)
        #expect(!ui.showsLibrary && ui.libraryAutoHidden)
        ui.fitLibrary(toWindowWidth: 1100)
        #expect(!ui.showsLibrary)
        ui.fitLibrary(toWindowWidth: 1300)
        #expect(ui.showsLibrary && !ui.libraryAutoHidden)

        // A library the user closed stays closed when the window widens.
        ui.showsLibrary = false
        ui.fitLibrary(toWindowWidth: 1024)
        ui.fitLibrary(toWindowWidth: 1400)
        #expect(!ui.showsLibrary)
        // Opening it by hand while narrow keeps it open.
        ui.fitLibrary(toWindowWidth: 1024)
        ui.showsLibrary = true
        ui.libraryAutoHidden = false
        ui.fitLibrary(toWindowWidth: 1050)
        #expect(ui.showsLibrary)
    }

    @Test func closenessScoreAndMatchStepWaitForAMatch() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Source", red: 0.3, in: root))
        studio.facets = [.exposure]
        studio.importStill(try photo("Target", red: 0.65, in: root), asReference: true)
        #expect(!studio.hasMatchedStill)
        studio.fitSelectedReference { _, _, _ in .object(["candidate_ops": try CanonicalJSON.value(OpsV1(exposureEV: 0.6))]) }
        while let task = studio.analysis?.task { await task.value }
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        #expect(studio.activeCandidate != nil && studio.hasMatchedStill)
    }

    @Test func themeFooterWaitsForAnExampleOrASecondTheme() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Source", red: 0.3, in: root))
        try #require(studio.themes.count == 1)
        #expect(studio.approvedOutcomes.isEmpty && !studio.showsThemeFooter)
        studio.createTheme("Holiday")
        #expect(studio.themes.count == 2 && studio.showsThemeFooter)
    }

    @Test func matchExplainsWhyItIsUnavailable() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(studio.matchUnavailableReason == "Open a photo first.")
        studio.importStill(try photo("Source", red: 0.3, in: root))
        #expect(studio.matchUnavailableReason == "Choose a reference photo first.")
        studio.importStill(try photo("Target", red: 0.65, in: root), asReference: true)
        #expect(studio.matchUnavailableReason == nil && studio.canFitStillReference)
        studio.edit { $0.saturation = 1.2 }
        #expect(!studio.canFitStillReference && studio.matchUnavailableReason?.contains("unsaved change") == true)
        studio.cancelDraft()
        #expect(studio.matchUnavailableReason == nil)
    }

    @Test func renamingAProjectKeepsItOpenAndItsRevision() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Source", red: 0.3, in: root))
        let before = try #require(studio.project)
        let clip = try #require(studio.clip)
        studio.renameProject(before, name: "Beach day")
        #expect(studio.error == nil)
        #expect(studio.project?.name == "Beach day" && studio.project?.revision == before.revision)
        #expect(studio.projects.first { $0.id == before.id }?.name == "Beach day")
        #expect(studio.clip == clip)
        studio.renameProject(before, name: "  ")
        #expect(studio.error != nil && studio.project?.name == "Beach day")
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func photo(_ title: String, red: Float, in root: URL) throws -> URL {
        let url = root.appending(path: title + ".png")
        let pixels: [Float] = (0..<256).flatMap { [red, Float($0) / 256, 0.4, 1] }
        try StillMedia.encode(pixels, width: 16, height: 16, preset: .png).write(to: url)
        return url
    }
}
