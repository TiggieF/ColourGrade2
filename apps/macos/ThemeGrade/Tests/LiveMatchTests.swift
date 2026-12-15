import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

/// N11: live strength, one Keep or Discard per match, and a History of what was used.
@MainActor
struct LiveMatchTests {
    @Test func blendMatchesTheWorkerFormulaForEveryControl() {
        let base = OpsV1(exposureEV: 0.25, warmth: -0.1, tint: 0.05, contrast: 1.1,
                         curve: [0, 0.2, 0.5, 0.8, 1], shadowRGB: [0.01, 0, -0.02], highlightRGB: [0, 0.01, 0],
                         saturation: 0.9)
        let full = OpsV1(exposureEV: 1.0, warmth: 0.3, tint: -0.05, contrast: 1.3,
                         curve: [0, 0.25, 0.5, 0.7, 1], shadowRGB: [0.05, 0.02, -0.04], highlightRGB: [0, 0.01, 0],
                         saturation: 1.2)
        #expect(LiveMatch.blend(base: base, full: full, strength: 0) == base)
        #expect(LiveMatch.blend(base: base, full: full, strength: 1) == full)
        let half = LiveMatch.blend(base: base, full: full, strength: 0.4)
        #expect(half.exposureEV == 0.25 + 0.4 * (1.0 - 0.25))
        #expect(half.warmth == -0.1 + 0.4 * (0.3 - -0.1) && half.tint == 0.05 + 0.4 * (-0.05 - 0.05))
        #expect(half.contrast == 1.1 + 0.4 * (1.3 - 1.1) && half.saturation == 0.9 + 0.4 * (1.2 - 0.9))
        #expect(half.curve[1] == 0.2 + 0.4 * (0.25 - 0.2) && half.curve[3] == 0.8 + 0.4 * (0.7 - 0.8))
        #expect(half.shadowRGB[0] == 0.01 + 0.4 * (0.05 - 0.01) && half.highlightRGB == base.highlightRGB)
        #expect(LiveMatch.label("Reference match", strength: 0.7) == "Reference match 70%")
    }

    @Test func strengthIsLiveAndKeepSavesOneVersionAtTheShownStrength() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        studio.importStill(try photo("Source", red: 0.3, in: root))
        studio.facets = [.exposure]
        studio.importStill(try photo("Target", red: 0.65, in: root), asReference: true)
        // N11-T03: Balanced is the default for a new reference.
        #expect(studio.strength == 0.7 && studio.primaryReference?.strength == 0.7)
        let original = try #require(studio.clip)

        let calls = CallCount()
        let runner: AnalysisRunner = { _, payload, _ in
            calls.add()
            #expect(payload["options"]?["strength"] == .number(1))
            return .object(["candidate_ops": try CanonicalJSON.value(OpsV1(exposureEV: 1))])
        }
        studio.fitSelectedReference(run: runner)
        while let task = studio.analysis?.task { await task.value }
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let stored = try #require(studio.liveMatchGradeID)
        #expect(calls.value == 1 && studio.isPreviewingLiveMatch)
        #expect(try state.recipe(gradeID: stored).globalOps.exposureEV == 0.7)
        #expect(studio.candidates.map(\.label) == ["Reference match 70%"])

        // N11-T02: moving Strength changes the preview without another fit or any save.
        let revision = studio.project?.revision
        studio.setMatchStrength(0.4)
        studio.finishStrengthChange()
        #expect(calls.value == 1 && studio.isPreviewingLiveMatch)
        #expect(studio.liveMatch?.recipe(at: studio.strength).globalOps.exposureEV == 0.4)
        #expect(studio.project?.revision == revision && studio.primaryReference?.strength == 0.7)
        #expect(studio.clip?.workingGradeID == original.workingGradeID)

        // N11-T04: Keep saves exactly one current version at the strength on screen, and approves nothing.
        let before = try state.grades(clipID: original.id).count
        studio.keepMatch()
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let kept = try #require(studio.workingVersion)
        #expect(studio.recipe?.globalOps.exposureEV == 0.4)
        #expect(kept.parentID == original.workingGradeID && kept.label == "Reference match 40%")
        #expect(kept.provenance == ReferenceFitVersion.baseline.rawValue && kept.referenceFacets == [.exposure])
        let afterKeep = try state.grades(clipID: original.id).count
        #expect(afterKeep == before + 1 && studio.clip?.acceptedGradeID != kept.id)
        #expect(try state.approvedExamples(projectID: try #require(studio.project).id).isEmpty)
        #expect(studio.primaryReference?.strength == 0.4 && studio.liveMatch == nil && studio.candidates.isEmpty)
        // N11-T06: the preview at 70% was never current, so History lists it under Tried.
        #expect(studio.triedVersionIDs == [stored])
        #expect(studio.keptVersions.map(\.id) == [kept.id, original.workingGradeID])

        // N11-T05: Discard saves nothing and puts the strength back.
        studio.fitSelectedReference(run: runner)
        while let task = studio.analysis?.task { await task.value }
        let discarded = try #require(studio.liveMatchGradeID)
        studio.setMatchStrength(0.9)
        let keptRevision = studio.project?.revision
        studio.discardMatch()
        #expect(studio.clip?.workingGradeID == kept.id && studio.project?.revision == keptRevision)
        #expect(studio.strength == 0.4 && studio.candidates.isEmpty && !studio.isPreviewingLiveMatch)
        try studio.refreshProject()
        #expect(studio.triedVersionIDs == [stored, discarded])

        // Keeping at the stored strength uses the stored preview instead of saving another.
        studio.fitSelectedReference(run: runner)
        while let task = studio.analysis?.task { await task.value }
        let third = try #require(studio.liveMatchGradeID)
        let count = try state.grades(clipID: original.id).count
        studio.keepMatch()
        let afterThird = try state.grades(clipID: original.id).count
        #expect(studio.clip?.workingGradeID == third && afterThird == count)
        #expect(calls.value == 3)
        try state.verifyIntegrity()
    }

    @Test func historyFoldsSliderSavesAndApproveWaitsForAChange() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Source", red: 0.3, in: root))
        // N11-T08: Approve is plain on the original.
        #expect(studio.canReviewStillGrade && !studio.approveIsProminent)
        for value in [0.1, 0.2, 0.3] {
            studio.edit { $0.exposureEV = value }
            studio.commitDraft()
        }
        studio.edit { $0.saturation = 1.2 }
        studio.commitDraft(label: "Saturation")
        #expect(studio.approveIsProminent)
        let groups = VersionGroup.group(studio.keptVersions)
        // Saturation is a manual save too, made from the last exposure save, so all four fold into one row.
        #expect(groups.count == 2 && groups[0].versions.count == 4 && groups[1].versions.count == 1)
        #expect(groups[0].latest.id == studio.clip?.workingGradeID && groups[1].latest.parentID == nil)
        #expect(studio.versions.allSatisfy { studio.versionThumbnail($0.id) != nil })
        #expect(studio.versions.allSatisfy { $0.savedAt != nil })

        // Undo then a new edit starts a new branch: the run breaks where a save was not made from the one before it.
        studio.history(redo: false)
        studio.history(redo: false)
        studio.edit { $0.contrast = 1.2 }
        studio.commitDraft()
        let branched = VersionGroup.group(studio.keptVersions)
        #expect(branched.first?.versions.count == 1)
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

/// Counts worker calls from the runner, which may run off the main actor.
private final class CallCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
