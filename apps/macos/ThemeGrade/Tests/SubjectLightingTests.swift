import AVFoundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
@testable import ThemeGrade

@MainActor
struct SubjectLightingTests {
    private static let environment = ProcessInfo.processInfo.environment

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_TRACKING_RESOURCES"] != nil &&
                   ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LIGHTING_MOV"] != nil,
                   "Needs the worker resources and a prepared lighting clip."), arguments: [false, true])
    func reviewedTrackCorrectsTheCardAndLeavesItsSurroundingsAlone(withLook: Bool) async throws {
        let resources = try #require(Self.environment["THEMEGRADE_TEST_TRACKING_RESOURCES"])
        let fixture = try #require(Self.environment["THEMEGRADE_TEST_LIGHTING_MOV"])
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let worker = WorkerClient(root: folder.appending(path: "Staging"), resources: URL(filePath: resources))
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        _ = try await NativeCapabilities.current()
        video.open(URL(filePath: fixture))
        await video.operation?.value
        let source = try #require(video.source, Comment(rawValue: video.issue ?? "Missing imported chart"))
        let clip = try #require(studio.clip)
        let project = try #require(studio.project)
        let grid = source.frameIndex.samples
        let selected = 48..<72
        let initial = grid[selected.lowerBound]
        let frame = ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: clip.sourceAssetID,
            sourceMediaDigest: source.sha256, frameIndexDigest: try #require(studio.asset?.frameIndexDigest),
            orientation: source.orientation, orientedWidth: source.orientedWidth, orientedHeight: source.orientedHeight,
            sampleIndex: initial.sampleIndex, pts: initial.pts)
        let range = try RationalRange(start: initial.pts, end: grid[selected.upperBound].pts)
        func revision() throws -> Int64 { try state.project(id: project.id).revision }
        _ = try state.saveManualMask(projectID: project.id, expectedRevision: revision(), frame: frame, label: "Card",
            edits: [ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0.35, y: 0.25),
                                                                to: MaskPoint(x: 0.65, y: 0.75)))],
            viewport: MaskViewRect(x: 0, y: 0, width: 192, height: 108))
        let manual = try state.manualMasks(projectID: project.id, frame: frame)
        let seed = try #require(manual.first)
        _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: revision(), frame: frame,
            regionID: seed.id, priorManifestDigest: seed.manifestDigest, sourceRange: seed.sourceRange)
        let masks = try state.manualMasks(projectID: project.id, frame: frame)
        let approved = try #require(masks.first)
        let request = VideoMaskTracking.Request(projectID: project.id, expectedRevision: try revision(), clip: clip,
            anchor: frame, regionID: seed.id, priorManifestDigest: approved.manifestDigest,
            sourceRange: range, revisionID: UUIDv7.make())
        let chunks = try await VideoMaskTracking.run(request, state: state, worker: worker)
        let chunk = try #require(chunks.first)
        let receipt = try state.reviewMaskRevision(projectID: project.id, expectedRevision: revision(), frame: frame,
            regionID: seed.id, priorManifestDigest: chunk.manifestDigest, sourceRange: range, previewSourceURL: source.url)
        let tracks = try state.trackedMasks(projectID: project.id, frame: frame)
        let track = try #require(tracks.first { $0.id == receipt.maskRevisionID })
        let mask = VideoLocalGradeMask(label: "Card", manifestDigest: track.manifestDigest, sourceRange: range)
        try studio.refreshProject(choose: clip.id)
        video.seek(selected.lowerBound)
        await video.frameTask?.value
        let settings = LightingSettings(exposure: true, subjectOnly: true, anchors: [selected.lowerBound])
        if withLook {
            try await checkTrackedCalibration(video, mask: mask, frames: selected, folder: folder)
            return
        }
        try await checkIndependentMeters(video, mask: mask, anchor: selected.lowerBound)
        var pending: LightingReview?
        try video.prepareLighting(settings: settings, patch: nil, mask: mask) { pending = $0 }
        await video.operation?.value
        let review = try #require(pending, Comment(rawValue: video.issue ?? "No proposal"))
        let offset = 14
        var tolerance = settings
        tolerance.subjectTolerance = 0.25
        let withinTolerance = try review.editing(tolerance)
        #expect(withinTolerance.proposal.recipe == withinTolerance.proposal.analysis.base)
        let pair = try await video.compareLighting(review, offset: offset, mask: mask)
        try video.applyLighting(review, comparison: pair, mask: mask)
        let grade = try #require(studio.clip?.workingGradeID)
        let replay = try ProjectCoordinator(root: studio.root).recipe(gradeID: grade)
        #expect(replay.globalKeyframes.isEmpty && replay.localLayers.count == 1)
        #expect(replay.localLayers.first?.maskRevisionDigest == track.manifestDigest)
        #expect(replay.localLayers.first?.placement == .beforeGrade)
        let output = folder.appending(path: "Card.mov")
        video.preserveAudio = true
        video.exportVideo(.masterProRes422HQ, to: output)
        await video.operation?.value
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        let result = try await VideoMedia.inspect(output)
        #expect(result.frameIndex.samples.map(\.pts) == grid.map(\.pts) && result.audio?.channels == 2)
        // Read each file in turn. Another test or a running export may hold the second decoder.
        func readings(_ movie: VideoSource) async throws -> [(centre: Double, outside: Double)] {
            let reader = try await VideoMedia.openFrameSource(movie)
            var result: [(Double, Double)] = []
            while let frame = try reader.frame() {
                result.append((Double(frame.rgba[4 * (54 * 192 + 96)]), Double(frame.rgba[4 * (54 * 192 + 52)])))
            }
            return result
        }
        let original = try await readings(source)
        let graded = try await readings(result)
        try #require(original.count == grid.count && graded.count == grid.count)
        var centreError = 0.0, outsideError = 0.0
        for i in grid.indices {
            let before = original[i], after = graded[i]
            outsideError = max(outsideError, abs(before.outside - after.outside))
            if !selected.contains(i) {
                outsideError = max(outsideError, abs(before.centre - after.centre))
            } else if i == selected.lowerBound + offset {
                centreError = abs(log2(pow(after.centre, 2.4) / 0.18))
                #expect(centreError < 0.03)
                #expect(abs(log2(pow(before.centre, 2.4) / 0.18)) > 0.10)
            }
        }
        #expect(outsideError < 0.01)
        print("Reviewed track at sample 62, centre residual EV and maximum outside RGB code difference", centreError, outsideError)

        // Pin the saved subject result. A second, global correction should now
        // change the surrounding card while the protected centre stays put.
        try video.pinAppearance(mask)
        video.seek(selected.lowerBound)
        await video.frameTask?.value
        var wholeFrame = settings
        wholeFrame.subjectOnly = false
        pending = nil
        try video.prepareLighting(settings: wholeFrame, patch: nil, mask: mask) { pending = $0 }
        await video.operation?.value
        let pinned = try #require(pending, Comment(rawValue: video.issue ?? "No pinned proposal"))
        #expect(pinned.proposal.recipe.appearanceLocks.first?.baselineGradeVersionID == grade)
        #expect(pinned.proposal.recipe.appearanceLocks == pinned.proposal.analysis.base.appearanceLocks)
        #expect(pinned.proposal.recipe.localLayers == replay.localLayers)
        #expect(throws: ContractError.self) { try pinned.editing(settings) }
        let comparison = try await video.compareLighting(pinned, offset: offset, mask: mask)
        try video.applyLighting(pinned, comparison: comparison, mask: mask)
        let lockedOutput = folder.appending(path: "Pinned.mov")
        video.exportVideo(.masterProRes422HQ, to: lockedOutput)
        await video.operation?.value
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        let lockedMovie = try await VideoMedia.inspect(lockedOutput)
        let locked = try await readings(lockedMovie)
        try #require(locked.count == grid.count)
        let maximumPinError = selected.map { abs(locked[$0].centre - graded[$0].centre) }.max() ?? .infinity
        #expect(maximumPinError < 0.01)
        let selectedProbe = selected.lowerBound + offset
        #expect(abs(locked[selectedProbe].outside - graded[selectedProbe].outside) > 0.01)
        #expect(abs(log2(pow(locked[selectedProbe].outside, 2.4) / 0.18)) < 0.03)
        print("Pinned adaptive subject, maximum centre RGB code difference across reviewed range", maximumPinError)
    }

    private func checkTrackedCalibration(_ video: VideoStudio, mask: VideoLocalGradeMask,
                                         frames: Range<Int>, folder: URL) async throws {
        let studio = video.studio
        let state = try #require(studio.coordinator)
        let source = try #require(video.source)
        let renderer = try ColorRenderer(backend: .cpu)
        var target: [Float] = []
        for i in 0..<4096 {
            let tone = Float(i % 64) / 100 + 0.16
            target += [tone - 0.10, tone, tone + 0.06, 1]
        }
        let ref = folder.appending(path: "Reference.png")
        try StillMedia.encode(target, width: 64, height: 64, preset: .png).write(to: ref)
        studio.importStill(ref, asReference: true)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        video.synchronizeGrade()
        video.seek(frames.lowerBound)
        await video.frameTask?.value
        let session = try MultiFrameCalibration.capture(video, subject: mask)
        #expect(session.scope.range == frames)
        let probe = frames.lowerBound + 14
        var selected = MultiFrameCalibration.Settings(frames: [frames.lowerBound, probe, frames.upperBound - 1],
                                                       paletteOnly: true)
        selected.look.detailMode = .manual
        selected.look.manualDetail = LocalContrast(shadows: 0.1, midtones: 0.15, highlights: 0)
        let reviewed = try await session.analyse(selected)
        let proposed = try #require(reviewed.recipe.localLayers.first)
        #expect(proposed.placement == .beforeGrade)
        #expect(proposed.maskRevisionDigest == mask.manifestDigest)
        #expect(reviewed.recipe.globalKeyframes.isEmpty)
        #expect(abs(reviewed.frames[1].correction.changes.x) > 0.1)
        #expect(reviewed.cube.localContrast == selected.look.manualDetail)
        try session.apply(reviewed, settings: selected, checked: selected.frames, video: video)
        await video.frameTask?.value
        let clip = try #require(studio.clip)
        let recipe = try state.recipe(gradeID: clip.workingGradeID)
        let plan = try state.previewLocalGrade(gradeID: clip.workingGradeID)
        #expect(recipe == reviewed.recipe)
        let samples = source.frameIndex.samples
        let frame = samples[probe]
        let active = try plan.samples(at: frame.pts, sampleIndex: probe)
        #expect(active.first?.placement == .beforeGrade)
        #expect(try plan.samples(at: samples[frames.upperBound].pts, sampleIndex: frames.upperBound).isEmpty)
        let reader = try await VideoMedia.openFrameSource(source, startingAt: frame.time)
        var raw = try #require(try reader.frame())
        while raw.pts < frame.time { raw = try #require(try reader.frame()) }
        #expect(raw.pts == frame.time)
        let proxy = VideoMedia.preview(raw.rgba, source: source, maxEdge: 640)
        let input = try LookCalibration.lutInput(proxy, recipe: recipe, time: frame.pts, sampleIndex: probe,
                                                plan: plan, renderer: renderer)
        let middle = (proxy.height / 2 * proxy.width + proxy.width / 2) * 4
        let expected = 1.055 * pow(0.18, 1 / 2.4) - 0.055
        #expect(abs(Double(input[middle]) - expected) < 0.012)
        let replay = try VideoStudio.renderPreview(proxy: proxy, recipe: recipe.resolved(at: frame.pts),
            renderer: renderer, lut: reviewed.cube, frame: frame, localGrade: plan, lockedSource: nil)
        let savedPixels = try #require(replay.graded.dataProvider?.data) as Data
        let checkedPixels = try #require(reviewed.frames[1].graded.dataProvider?.data) as Data
        #expect(savedPixels == checkedPixels)
        let bundle = folder.appending(path: "Lighting.themegrade")
        _ = try state.exportProjectBundle(projectID: session.scope.project.id, to: bundle, mediaPolicy: .includeSources)
        let recipient = try ProjectCoordinator(root: folder.appending(path: "Recipient"))
        _ = try recipient.importBundle(from: bundle)
        #expect(try recipient.recipe(gradeID: clip.workingGradeID) == recipe)
        try recipient.verifyIntegrity()
    }
}
