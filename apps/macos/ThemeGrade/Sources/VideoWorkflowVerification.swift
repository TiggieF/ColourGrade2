import AppKit
import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

@MainActor
enum VideoWorkflowVerification {
    static func run() -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                let root = URL(fileURLWithPath: arguments[2], isDirectory: true)
                let fixtureURLs = arguments.dropFirst(3).map { URL(fileURLWithPath: $0) }
                guard !fixtureURLs.isEmpty else { throw ContractError.invalid("Supply at least one video fixture.") }
                for url in fixtureURLs {
                    try await exercise(url: url, output: root.appendingPathComponent(url.deletingPathExtension().lastPathComponent))
                }
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Video verification failed: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Video verification run loop exited.")
    }

    private static func exercise(url: URL, output: URL) async throws {
        let readStart = ContinuousClock.now
        let source = try await VideoMedia.inspect(url)
        let indexTime = readStart.duration(to: .now)
        let app = Studio(root: output)
        guard let state = app.coordinator, let renderer = app.renderer, let worker = app.worker else {
            throw ContractError.invalid("Packaged video workflow dependencies are unavailable.")
        }
        app.createProject(url.lastPathComponent)
        guard let project = app.project else { throw ContractError.invalid("Video project was not created.") }
        let range = source.frameIndex.coverage
        let inputs = try VideoAssetInput(url: url, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(range.start), sourceEnd: RationalTime(range.end),
            frameIndex: CanonicalJSON.encode(source.frameIndex), codec: source.codec, bitDepth: source.bitDepth,
            orientation: source.orientation, expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        let original = RecipeV1(sourceAssetID: inputs.id, clipInstanceID: inputs.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: project.revision, asset: inputs, recipe: original)
        try app.refreshProject(choose: inputs.clipID)
        guard let clip = app.clip, let record = app.asset, let current = app.project,
              record.mediaKind == .video, let digest = record.frameIndexDigest, let time = record.sourceRange else {
            throw ContractError.invalid("Persisted video source metadata are incomplete.")
        }
        let scope = WorkerScope(projectID: project.id, revision: current.revision, sourceAssetID: record.id,
            sourceDigest: record.sha256, clipInstanceID: clip.id, mappingID: clip.mappingID,
            gradeID: clip.workingGradeID, themeID: project.themeID, themeVersionID: project.themeVersionID,
            sourceRange: time)
        let analysisStart = ContinuousClock.now
        let shotMap = try await VideoStudio.shotAnalysis(source: source, scope: scope, digest: digest, worker: worker)
        guard let shots = shotMap["shots"]?.arrayValue, !shots.isEmpty else {
            throw ContractError.invalid("Native shot analysis returned no exact shot partition.")
        }
        let analysisTime = analysisStart.duration(to: .now)
        try CanonicalJSON.encode(shotMap).write(to: output.appendingPathComponent("shots.json"))
        let samples = source.frameIndex.samples
        let start = samples[samples.count / 2]
        guard source.frameIndex.containing(start.time)?.sampleIndex == start.sampleIndex else {
            throw ContractError.invalid("Exact boundary selects the wrong sample.")
        }
        var ops = OpsV1.identity
        ops.exposureEV = 0.5
        let edited = try RationalRange(start: start.pts, end: RationalTime(range.end))
        let recipe = try original.replacing(edited, with: ops, sampleTimes: samples.map(\.pts))
        guard recipe.resolved(at: start.pts).globalOps == ops,
              recipe.resolved(at: samples[0].pts).globalOps == .identity else {
            throw ContractError.invalid("The scoped edit changes a frame outside its range.")
        }
        let edit = try state.commitManualGrade(projectID: project.id, expectedRevision: current.revision, clipID: clip.id,
                                               baseGradeID: clip.workingGradeID, recipe: recipe, label: "Scoped +0.5 EV")
        guard let grade = edit.gradeID, try state.recipe(gradeID: grade) == recipe else {
            throw ContractError.invalid("The animated grade did not persist.")
        }
        let renderStart = ContinuousClock.now
        let display = try await VideoMedia.openFrameSource(source, startingAt: start.time)
        guard let frame = try display.frame(), frame.pts == start.time else {
            throw ContractError.invalid("Native frame-step failed to decode the exact sample.")
        }
        let preview = try VideoStudio.renderPreview(frame.rgba, source: source, recipe: recipe.resolved(at: start.pts),
                                                    renderer: renderer, lut: nil)
        let edge = max(source.orientedWidth, source.orientedHeight)
        let scale = min(1, 1280.0 / Double(edge))
        let expectedWidth = max(1, Int((Double(source.orientedWidth) * scale).rounded()))
        let expectedHeight = max(1, Int((Double(source.orientedHeight) * scale).rounded()))
        guard preview.graded.width == expectedWidth, preview.graded.height == expectedHeight else {
            throw ContractError.invalid("Video preview orientation or dimensions are incorrect.")
        }
        let seekTime = renderStart.duration(to: .now)
        let inspection = try VideoStudio.renderPreview(frame.rgba, source: source, recipe: recipe.resolved(at: start.pts),
                                                       renderer: renderer, lut: nil, sourcePixels: true)
        guard inspection.sourcePixels, !preview.sourcePixels,
              inspection.graded.width == source.orientedWidth, inspection.original.width == source.orientedWidth,
              inspection.graded.height == source.orientedHeight, inspection.original.height == source.orientedHeight,
              inspection.proxy.width == expectedWidth, inspection.proxy.height == expectedHeight else {
            throw ContractError.invalid("Source inspection did not preserve the oriented frame and bounded reference proxy.")
        }

        let master = output.appendingPathComponent("master.mov")
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
        let opts = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: range, preset: .masterProRes422HQ,
            expectedFrameRateNumerator: Int32(source.nominalRate.rounded()), sourcePixelFormat: source.decoderPixelFormat)
        let exportStart = ContinuousClock.now
        let rendered = try VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: nil,
                                                    destination: master, options: opts, geometry: geometry)
        let exportTime = exportStart.duration(to: .now)
        guard rendered.frameCount == samples.count,
              zip(rendered.samples, samples).allSatisfy({ $0.duration == $1.length && $0.pts == $1.time - range.start }) else {
            throw ContractError.invalid("ProRes export changed source presentation intervals.")
        }
        let review = output.appendingPathComponent("review.mp4")
        let fitted = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: true)
        let cfr = VideoEncodeOptions(width: fitted.width, height: fitted.height, range: range, preset: .reviewH264,
            expectedFrameRateNumerator: 24, timing: .cfrSampleHold(numerator: 24, denominator: 1),
            sourcePixelFormat: source.decoderPixelFormat, contentWidth: fitted.contentWidth, contentHeight: fitted.contentHeight)
        let reviewReport = try VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: nil,
                                                        destination: review, options: cfr, geometry: fitted)
        guard reviewReport.samples.allSatisfy({ $0.duration == CMTime(value: 1, timescale: 24) }) else {
            throw ContractError.invalid("The review copy did not preserve explicit 24 fps output intervals.")
        }
        guard try VideoMedia.sourceIdentity(url).digest == source.sha256 else {
            throw ContractError.invalid("The video original changed.")
        }
        let reopened = try ProjectCoordinator(root: output)
        guard try reopened.recipe(gradeID: grade) == recipe else {
            throw ContractError.invalid("Video replay changed the persisted grade.")
        }
        if ProcessInfo.processInfo.environment["THEMEGRADE_VERIFY_OCCURRENCES"] == "1" {
            try verifyOccurrences(source: source, output: output, state: state, projectID: project.id,
                                  initialClip: clip, initialGrade: grade, master: rendered,
                                  renderer: renderer, options: opts, geometry: geometry)
        }
        print("Verified \(url.lastPathComponent) \(source.bitDepth)-bit, \(samples.count) source frames, \(shots.count) shots, \(reviewReport.frameCount) review CFR frames")
        print("PCM \(rendered.audio?.samplesAppended ?? 0) samples at \(rendered.audio?.sampleRate ?? 0) Hz; source \(source.sha256); master \(rendered.outputSHA256)")
        print("Index \(indexTime), analysis \(analysisTime), seek+preview \(seekTime), master \(exportTime); evidence \(output.path)")
    }
    private static func verifyOccurrences(
        source: VideoSource, output: URL, state: ProjectCoordinator, projectID: UUID,
        initialClip: ClipRecord, initialGrade: UUID, master: VideoEncodingResult,
        renderer: ColorRenderer, options: VideoEncodeOptions, geometry: VideoOutputGeometry
    ) throws {
        let project = try state.project(id: projectID)
        let receipt = try state.addVideoOccurrence(projectID: projectID, expectedRevision: project.revision, from: initialClip.id)
        guard let id = receipt.clipID, let gradeID = receipt.gradeID, gradeID != initialGrade,
              let repeated = try state.clips(projectID: projectID).first(where: { $0.id == id }),
              repeated.sourceAssetID == initialClip.sourceAssetID, repeated.mappingID != initialClip.mappingID else {
            throw ContractError.invalid("Repeated source did not retain distinct occurrences and grades.")
        }
        let original = try state.recipe(gradeID: gradeID)
        let name = "master-" + String(id.uuidString.suffix(8)) + ".mov"
        let alternate = try VideoStudio.encodeVideo(source: source, recipe: original, renderer: renderer, lut: nil,
                                                    destination: output.appendingPathComponent(name),
                                                    options: options, geometry: geometry)
        guard alternate.outputSHA256 != master.outputSHA256, alternate.frameCount == master.frameCount else {
            throw ContractError.invalid("Repeated occurrence did not produce its own rendered media.")
        }
        print("Verified M12 same source \(repeated.sourceAssetID), independent clip IDs and render digests")
    }

}
