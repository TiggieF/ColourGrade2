import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// Opt-in engineering experiment. Use tools/evaluation/native_lighting_motion.py to prepare
/// the two controlled ProRes sources and the packaged app to fit the reference at sample 0.
@MainActor
struct ArchivedLightingTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LIGHTING_MOTION"] != nil,
                   "Needs an archived lighting clip."))
    func restoreReferenceGradeAdaptAndExportArchivedMotion() async throws {
        let location = try #require(ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LIGHTING_MOTION"])
        let trial = URL(filePath: location)
        let fitted = trial.appending(path: "shifted/enhanced")
        let run = trial.appending(path: "adaptive")
        let library = run.appending(path: "Library")
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: fitted.appending(path: "Library"), to: library)
        let base = try CanonicalJSON.decode(RecipeV1.self, from: Data(contentsOf: fitted.appending(path: "recipe.json")))
        let control = try CanonicalJSON.decode(RecipeV1.self, from: Data(contentsOf:
            trial.appending(path: "control/enhanced/recipe.json")))
        try #require(base.globalKeyframes == control.globalKeyframes && base.globalOps == control.globalOps)
        try #require(base.globalKeyframes.count == 1 && base.globalKeyframes[0].ops != .identity)
        let studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        try #require(studio.recipe == base)
        let reference = try #require(studio.primaryReference)
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        _ = try await NativeCapabilities.current()
        video.reopenSelected()
        await video.operation?.value
        await video.frameTask?.value
        let source = try #require(video.source, Comment(rawValue: video.issue ?? "Missing source"))
        let sourceHash = try VideoMedia.sourceIdentity(trial.appending(path: "shifted.mov")).digest
        let samples = source.frameIndex.samples
        try #require(samples.count == 66 && source.sha256 == sourceHash && video.cuts.isEmpty)
        let settings = LightingSettings(exposure: true, balance: true, anchors: [0])
        let patch = StillReferenceRectangle(200_000, 150_000, 250_000, 200_000)
        var pending: LightingReview?
        try video.prepareLighting(settings: settings, patch: patch, mask: nil) { pending = $0 }
        await video.operation?.value
        let review = try #require(pending, Comment(rawValue: video.issue ?? "No proposal"))
        let corrections = review.proposal.corrections
        try #require(corrections.count == samples.count && video.recipe == base)
        let measured = corrections.enumerated().map { index, result in
            JSONValue.object(["index": .number(Double(index)), "ev": .number(result.changes.x),
                "warmth": .number(result.changes.y), "tint": .number(result.changes.z),
                "limited": .bool(result.limited), "skipped": result.skipped.map { .string($0.rawValue) } ?? .null,
                "possible_flicker": .bool(result.possibleFlicker)])
        }
        try CanonicalJSON.encode(JSONValue.array(measured)).write(to: run.appending(path: "corrections.json"))
        try #require(corrections.allSatisfy { $0.skipped == nil })
        let preview = try await video.compareLighting(review, offset: 20, mask: nil)
        try #require(preview.before.width == preview.after.width && preview.before.height == preview.after.height)
        try video.applyLighting(review, comparison: preview, mask: nil)
        await video.frameTask?.value
        let saved = try #require(studio.clip?.workingGradeID)
        let project = try #require(studio.project)
        let state = try ProjectCoordinator(root: library)
        let replay = try state.recipe(gradeID: saved)
        try #require(replay == review.proposal.recipe && replay != base)
        #expect(try state.referenceSelection(projectID: project.id).first == reference)
        #expect(try state.approvedExamples(projectID: project.id).isEmpty)
        for frame in samples.reversed() {
            let savedOps = replay.resolved(at: frame.pts).globalOps
            let expected = try corrections[frame.sampleIndex].applying(to: base.resolved(at: frame.pts).globalOps)
            #expect(savedOps == expected)
        }
        try CanonicalJSON.encode(replay).write(to: run.appending(path: "recipe.json"))

        let reopened = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let exporting = VideoStudio(studio: reopened)
        defer { exporting.close() }
        exporting.reopenSelected()
        await exporting.operation?.value
        await exporting.frameTask?.value
        try #require(exporting.recipe == replay && reopened.primaryReference == reference)
        let output = run.appending(path: "matched.mov")
        exporting.preserveAudio = false
        exporting.exportVideo(.masterProRes422HQ, to: output)
        let job = try #require(exporting.operationJob, Comment(rawValue: exporting.issue ?? "No export"))
        await exporting.operation?.value
        let status = try state.jobState(job)
        try #require(status == .succeeded, Comment(rawValue: exporting.issue ?? "Export failed"))
        let receipt = try #require(try state.jobOutput(job))
        try receipt.write(to: run.appending(path: "receipt.json"))
        let movie = try await VideoMedia.inspect(output)
        #expect(movie.frameIndex.samples.map(\.pts) == samples.map(\.pts))
        #expect(movie.frameIndex.samples.map(\.duration) == samples.map(\.duration))
        #expect(movie.audio == nil && movie.bitDepth == 10)
        print("Archived motion with controlled lighting. Reopened and replayed \(samples.count) samples and \(replay.globalKeyframes.count) keys.")
    }
}
