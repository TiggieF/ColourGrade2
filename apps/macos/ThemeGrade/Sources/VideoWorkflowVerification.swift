import AppKit
import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

@MainActor
enum VideoWorkflowVerification {
    enum Mode { case workflow, preview, sceneMatching }

    static func run(mode: Mode = .workflow) -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                guard arguments.count >= 4 else { throw ContractError.invalid("Supply an output folder and at least one video fixture.") }
                let root = URL(fileURLWithPath: arguments[2], isDirectory: true)
                let fixtureURLs = arguments.dropFirst(3).map { URL(fileURLWithPath: $0) }
                guard !fixtureURLs.isEmpty else { throw ContractError.invalid("Supply at least one video fixture.") }
                for url in fixtureURLs {
                    try await exercise(url: url, output: root.appendingPathComponent(url.deletingPathExtension().lastPathComponent),
                                       mode: mode)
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

    private static func exercise(url: URL, output: URL, mode: Mode) async throws {
        let readStart = ContinuousClock.now
        let source = try await VideoMedia.inspect(url)
        let indexTime = readStart.duration(to: .now)
        let app = Studio(root: output)
        guard let state = app.coordinator, let renderer = app.renderer else {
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
        if mode == .preview {
            try await measureViewer(app, source: source)
            return
        }
        if mode == .sceneMatching {
            try await verifySceneMatching(source, recipe: original, project: project)
            return
        }
        guard let clip = app.clip, let record = app.asset, let current = app.project,
              record.mediaKind == .video, let digest = record.frameIndexDigest, let time = record.sourceRange else {
            throw ContractError.invalid("Persisted video source metadata are incomplete.")
        }
        if ProcessInfo.processInfo.environment["THEMEGRADE_VERIFY_INGENUITY_REGION"] == "1" {
            try await verifyIngenuityRegion(app: app, state: state, source: source, record: record, clip: clip, output: output)
            return
        }
        if ProcessInfo.processInfo.environment["THEMEGRADE_VERIFY_LOCAL_GRADES"] == "1" {
            try await verifyLocalGrade(app: app, state: state, source: source, record: record, clip: clip, output: output)
            return
        }
        guard let worker = app.worker else { throw ContractError.invalid("The shot-analysis worker is unavailable.") }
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
    /// Intended for a neutral grey SDR fixture of at least three presentation samples.
    private static func verifyLocalGrade(
        app: Studio, state: ProjectCoordinator, source: VideoSource, record: AssetRecord, clip: ClipRecord, output: URL
    ) async throws {
        let samples = source.frameIndex.samples
        guard samples.count >= 3, let indexDigest = record.frameIndexDigest else {
            throw ContractError.invalid("Local grade verification needs three indexed source frames.")
        }
        let video = VideoStudio(studio: app)
        defer { video.close() }
        video.reopenSelected()
        try await waitForPreview(video)
        video.seek(1)
        try await waitForPreview(video)
        let originalPreview = try previewDigest(video.image)
        guard let frame = video.manualMaskFrame else { throw ContractError.invalid("The indexed mask frame is unavailable.") }
        let rectangle = try ManualMaskEdit(operation: .add, shape: .box(
            from: MaskPoint(x: 0.125, y: 0.125), to: MaskPoint(x: 0.5, y: 0.5)))
        let viewport = MaskViewRect(x: 0, y: 0, width: 320, height: 240)
        _ = try state.saveManualMask(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
            frame: frame, label: "Verification region", edits: [rectangle], viewport: viewport, previewSourceURL: source.url)
        guard let proposed = try state.manualMasks(projectID: clip.projectID, frame: frame).first else {
            throw ContractError.invalid("The saved local mask could not be loaded.")
        }
        _ = try state.reviewMaskRevision(projectID: clip.projectID, expectedRevision: state.project(id: clip.projectID).revision,
            frame: frame, regionID: proposed.id, priorManifestDigest: proposed.manifestDigest,
            sourceRange: proposed.sourceRange, previewSourceURL: source.url)
        guard let approved = try state.manualMasks(projectID: clip.projectID, frame: frame).first,
              approved.reviewState == .approved else {
            throw ContractError.invalid("Local mask review was not recorded.")
        }
        try app.refreshProject(choose: clip.id)
        let manifest = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))
        var brighter = OpsV1.identity
        brighter.exposureEV = 1
        let layer = LocalLayerV1(id: UUIDv7.make(), maskTrackID: manifest.maskTrackID,
            maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange, opacity: 1, ops: .identity,
            keyframes: [.init(sourceTime: frame.pts, ops: brighter, interpolation: .hold)])
        try video.saveLocalGrade([layer], label: "Verify an exact local grade")
        try await waitForPreview(video)
        guard try previewDigest(video.image) != originalPreview else {
            throw ContractError.invalid("The working local grade did not change the viewer.")
        }

        guard let savedClip = app.clip, let project = app.project else {
            throw ContractError.invalid("The working local grade is unavailable.")
        }
        let reopened = try ProjectCoordinator(root: output)
        let recipe = try reopened.recipe(gradeID: savedClip.workingGradeID)
        let original = try reopened.recipe(gradeID: clip.workingGradeID)
        let previewPlan = try reopened.previewLocalGrade(gradeID: savedClip.workingGradeID)
        try previewPlan.validatePreview(recipe: recipe, sourceDigest: source.sha256, frameIndexDigest: indexDigest)
        let cpu = try ColorRenderer()
        let metal = try ColorRenderer(backend: .metal)
        let width = source.orientedWidth
        let height = source.orientedHeight
        let inside = ((height * 5 / 16) * width + width * 5 / 16) * 4
        let outside = ((height * 3 / 4) * width + width * 3 / 4) * 4
        for offset in [2, 0, 1] {
            let sample = samples[offset]
            let reader = try await VideoMedia.openFrameSource(source, startingAt: sample.time)
            guard let pixels = try reader.frame(), pixels.pts == sample.time else {
                throw ContractError.invalid("Exact local verification frame was unavailable.")
            }
            let baseline = try cpu.render(pixels.rgba, width: width, height: height, recipe: original,
                                          finalWorkingLinear: true).rgba
            let localCPU = try VideoStudio.renderGradedVideoFrame(pixels.rgba, width: width, height: height,
                recipe: recipe.resolved(at: sample.pts), renderer: cpu, lut: nil, frame: sample,
                localGrade: previewPlan, finalWorkingLinear: true).rgba
            let localMetal = try VideoStudio.renderGradedVideoFrame(pixels.rgba, width: width, height: height,
                recipe: recipe.resolved(at: sample.pts), renderer: metal, lut: nil, frame: sample,
                localGrade: previewPlan, finalWorkingLinear: true).rgba
            guard zip(localCPU, localMetal).allSatisfy({ abs($0 - $1) < 0.0001 }) else {
                throw ContractError.invalid("CPU and Metal local renders diverged.")
            }
            if offset == 1 {
                guard baseline[inside] > 0.02, baseline[inside] < 0.45,
                      abs(localCPU[inside] - baseline[inside] * 2) < 0.00001,
                      localCPU[outside] == baseline[outside] else {
                    throw ContractError.invalid("The local layer changed the wrong source pixels.")
                }
            } else if localCPU != baseline {
                throw ContractError.invalid("The local keyframe affected a frame outside its range.")
            }
        }

        let end = samples.count > 3 ? samples[3].time : source.frameIndex.coverage.end
        let exportRange = try RationalRange(start: samples[0].pts, end: RationalTime(end))
        let geometry = try VideoOutputGeometry(sourceWidth: width, sourceHeight: height, review: false)
        let rate = VideoStudio.exactEncoderRate(source)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height,
            range: CMTimeRange(start: samples[0].time, end: end), preset: .masterProRes422HQ, preserveAudio: false,
            expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1, sourcePixelFormat: source.decoderPixelFormat)
        let videoSettings = JSONValue.object([
            "codec": .string("prores422hq"), "bit_depth": .number(10), "chroma_subsampling": .string("422"),
            "average_bitrate_bps": .null, "gop_frames": .number(1),
            "expected_frame_rate": .object(["numerator": .number(Double(rate.0)), "denominator": .number(Double(rate.1))])
        ])
        let binding = OutputBinding(preset: options.preset.rawValue, outputProfile: .rec709, mediaKind: "video",
            container: "mov", contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight,
            encodedWidth: geometry.width, encodedHeight: geometry.height, alphaPolicy: "opaque", background: nil,
            imageQuality: nil, video: videoSettings, audio: .null, frameRate: .null,
            platform: .object(["pixel_format": .number(Double(options.preset.outputPixelFormat)), "colour_tags": .string("BT.709")]),
            sourceRange: exportRange)
        _ = try await NativeCapabilities.current()
        let token = UUIDv7.make()
        let frozen = try NativeExportSnapshot.prepare(state: reopened, project: project, clip: savedClip, asset: record,
            recipe: recipe, output: binding, destinationToken: token)
        let master = output.appendingPathComponent("local-master.mov")
        let job = try reopened.beginVideoExport(projectID: project.id, expectedRevision: project.revision,
            snapshot: frozen.snapshot, destination: master, destinationToken: token)
        try reopened.failVideoExport(job, reason: "Verification restarts the frozen attempt")
        _ = try reopened.commitManualGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
            baseGradeID: savedClip.workingGradeID, recipe: original, label: "Change the working grade after export froze")
        let retry = try FrozenVideoRetry(state: reopened, ticket: job)
        let plan = try retry.localPlan(state: reopened, recipe: recipe)
        guard let plan, plan.dependencyDigests == frozen.localGrade?.dependencyDigests,
              plan.dependencyDigests.contains(approved.manifestDigest) else {
            throw ContractError.invalid("Frozen export did not retain the local review dependencies.")
        }
        let rebuilt = try retry.rebuild(source)
        let next = try reopened.retryVideoExport(job)
        let stage = try reopened.reserveVideoStage(next)
        let encoded = try VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: metal, lut: nil,
            destination: stage.output, options: rebuilt.options, geometry: rebuilt.geometry, localGrade: plan)
        let receipt = try CanonicalJSON.encode(["output_sha256": encoded.outputSHA256])
        try reopened.completeVideoExport(next, outputSHA256: encoded.outputSHA256, receipt: receipt)
        try? reopened.discardVideoStage(next)

        let exported = try await VideoMedia.inspect(master)
        var decoded: [(inside: Float, outside: Float)] = []
        do {
            let reader = try await VideoMedia.openFrameSource(exported)
            while let sample = try reader.frame() { decoded.append((sample.rgba[inside], sample.rgba[outside])) }
        }
        guard decoded.count == 3, encoded.frameCount == 3,
              decoded[1].inside - decoded[0].inside > 0.05,
              abs(decoded[0].inside - decoded[2].inside) < 0.01,
              abs(decoded[0].outside - decoded[1].outside) < 0.01 else {
            throw ContractError.invalid("The reopened ProRes master did not retain the exact masked frame.")
        }
        print("Verified saved local grade in native viewer, shuffled CPU/Metal frames and three-frame ProRes export retry after a later edit.")
        print("Frozen mask \(approved.manifestDigest); master \(encoded.outputSHA256); evidence \(output.path)")
        if ProcessInfo.processInfo.environment["THEMEGRADE_VERIFY_APPEARANCE_LOCKS"] == "1" {
            try await AppearanceLockVerification.run(state: reopened, projectID: project.id, clipID: clip.id,
                baselineID: savedClip.workingGradeID, maskTrackID: manifest.maskTrackID, mask: approved, source: source,
                asset: record, exportRange: exportRange, options: options, geometry: geometry, output: binding,
                destination: output.appendingPathComponent("lock-master.mov"), inside: inside, outside: outside)
        }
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

    private static func measureViewer(_ app: Studio, source: VideoSource) async throws {
        let video = VideoStudio(studio: app)
        defer { video.close() }
        video.reopenSelected()
        try await waitForPreview(video)
        let basePixels = try previewDigest(video.image)
        let baseGrade = app.clip?.workingGradeID
        video.previewDraft(exposure: 1)
        try await waitForPreview(video)
        guard video.hasDraftControls, try previewDigest(video.image) != basePixels,
              app.clip?.workingGradeID == baseGrade else {
            throw ContractError.invalid("A draft adjustment did not change the preview independently of the saved grade.")
        }
        video.seek(video.sample)
        try await waitForPreview(video)
        guard !video.hasDraftControls, try previewDigest(video.image) == basePixels else {
            throw ContractError.invalid("Discarding the draft did not restore the saved pixels.")
        }

        var draftTimings: [Double] = []
        for index in 0..<120 {
            let started = ContinuousClock.now
            video.previewDraft(exposure: index.isMultiple(of: 2) ? -0.75 : 0.75)
            try await waitForPreview(video)
            if index >= 20 { draftTimings.append(elapsedMilliseconds(since: started)) }
        }
        guard app.clip?.workingGradeID == baseGrade else {
            throw ContractError.invalid("Preview timing unexpectedly persisted a draft grade.")
        }
        video.applyGrade()
        try await waitForPreview(video)
        guard !video.hasDraftControls, app.clip?.workingGradeID != baseGrade,
              video.recipe?.resolved(at: source.frameIndex.samples[video.sample].pts).globalOps.exposureEV == 0.75 else {
            throw ContractError.invalid("The scoped save did not persist the final draft.")
        }
        printTiming("Warm draft to viewer image", draftTimings)

        guard video.frameCount >= 2 else { return }
        var seekTimings: [Double] = []
        for index in 1...120 {
            let frame = index % video.frameCount
            let started = ContinuousClock.now
            video.seek(frame)
            try await waitForPreview(video)
            guard video.sample == frame else { throw ContractError.invalid("The benchmark requested the wrong frame.") }
            if index > 20 { seekTimings.append(elapsedMilliseconds(since: started)) }
        }
        printTiming("Uncached seek to viewer image", seekTimings)
        print("Source \(source.sha256), \(source.orientedWidth)×\(source.orientedHeight), \(video.frameCount) frames")
    }

    private static func verifySceneMatching(_ source: VideoSource, recipe: RecipeV1, project: ProjectRecord) async throws {
        let times = source.frameIndex.samples.map(\.pts)
        guard times.count == 18 else { throw ContractError.invalid("Use the 18-frame three-shot exposure fixture.") }
        let selected = SceneMatchSelection(clipID: recipe.clipInstanceID, projectID: project.id, revision: project.revision,
            shotRanges: [0..<6, 6..<12, 12..<18], representatives: [3, 9, 15], included: [0, 1], reference: 0)
        var authored = recipe
        var brighter = OpsV1.identity
        brighter.exposureEV = 0.5
        authored.globalKeyframes = [
            .init(sourceTime: times[0], ops: .identity, interpolation: .linear),
            .init(sourceTime: times[5], ops: brighter, interpolation: .hold),
            .init(sourceTime: times[6], ops: .identity, interpolation: .hold),
            .init(sourceTime: times[12], ops: brighter, interpolation: .hold),
        ]

        let result = try await VideoStudio.fitSceneExposure(source: source, recipe: authored, match: selected)
        var adjusted = OpsV1.identity
        adjusted.exposureEV = -0.75
        for index in times.indices {
            let expected = (6..<12).contains(index) ? adjusted : authored.resolved(at: times[index]).globalOps
            guard result.recipe.resolved(at: times[index]).globalOps == expected else {
                throw ContractError.invalid("Scene matching changed unexpected controls at frame \(index + 1).")
            }
        }

        authored.globalKeyframes[2] = .init(sourceTime: times[6], ops: .identity, interpolation: .linear)
        do {
            _ = try await VideoStudio.fitSceneExposure(source: source, recipe: authored, match: selected)
            throw ContractError.invalid("Scene matching accepted a member with animated adjustments.")
        } catch ContractError.invalid(let message) where message.contains("has animated adjustments") {}
        print("Verified scene match: selected flat shot adjusted −0.75 EV, reference animation and excluded shot preserved, animated target rejected.")
    }

    static func waitForPreview(_ video: VideoStudio) async throws {
        let limit = ContinuousClock.now + .seconds(10)
        while video.image == nil || video.preparingPreview || video.showingPreviousPreview {
            if let issue = video.issue { throw ContractError.invalid(issue) }
            guard ContinuousClock.now < limit else { throw ContractError.invalid("The viewer did not resolve the requested preview.") }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    static func previewDigest(_ image: CGImage?) throws -> String {
        guard let data = image?.dataProvider?.data else { throw ContractError.invalid("The viewer image has no pixels.") }
        return ContentDigest.sha256(data as Data)
    }

    private static func elapsedMilliseconds(since started: ContinuousClock.Instant) -> Double {
        let elapsed = started.duration(to: .now).components
        return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
    }

    private static func printTiming(_ label: String, _ timings: [Double]) {
        let sorted = timings.sorted()
        let median = (sorted[49] + sorted[50]) / 2
        print("\(label): \(sorted.count) measured requests, median \(median) ms, p95 \(sorted[94]) ms, p99 \(sorted[98]) ms")
    }
}
