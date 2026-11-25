import AppKit
import AVFoundation
import Foundation
import Observation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

@MainActor
@Observable
final class VideoStudio {
    let studio: Studio
    var source: VideoSource?
    var clip: ClipRecord?
    var recipe: RecipeV1?
    var sample = 0
    var image: CGImage?
    var sourcePreview: StillImage?
    var sourceFrameImage: CGImage?
    var issue: String?
    var status = ""
    var diagnostics = ""
    var playing = false
    var showOriginal = false
    var playTask: Task<Void, Never>?
    var frameTask: Task<Void, Never>?
    var operation: Task<Void, Never>?
    var cuts: Set<Int> = []
    var shotMapDigest: String?
    var exposure = 0.0
    var saturation = 1.0
    var preserveAudio = true
    var reviewCFR = false
    var scope = VideoEditScope.shot
    var rangeStart = 0
    var rangeEnd: Int?
    var operationJob: JobTicket?
    var focusGeneration = UUID()

    enum VideoEditScope: String, CaseIterable { case shot = "This Shot", project = "This Clip" }

    init(studio: Studio) { self.studio = studio }

    var project: ProjectRecord? { studio.project }
    var previewing: CGImage? { showOriginal ? sourceFrameImage : image }
    var frameCount: Int { source?.frameIndex.samples.count ?? 0 }
    var currentTimeLabel: String {
        guard let source, source.frameIndex.samples.indices.contains(sample) else { return "—" }
        let frame = source.frameIndex.samples[sample]
        return String(format: "%.3f s", CMTimeGetSeconds(frame.time))
    }

    func pick() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let chosen = picker.url else { return }
        open(chosen)
    }

    func open(_ url: URL) {
        stop()
        cancel()
        operation = Task { [weak self] in
            guard let self else { return }
            self.status = "Reading video samples…"
            defer { self.operation = nil }
            do {
                let imported = try await Task.detached(priority: .userInitiated) { try await VideoMedia.inspect(url) }.value
                try Task.checkCancellation()
                if self.studio.project == nil {
                    self.studio.createProject(url.deletingPathExtension().lastPathComponent)
                }
                guard let coordinator = self.studio.coordinator, let project = self.studio.project else { return }
                let range = imported.frameIndex.coverage
                let input = try VideoAssetInput(url: url, width: imported.orientedWidth, height: imported.orientedHeight,
                    sourceStart: RationalTime(range.start), sourceEnd: RationalTime(range.end),
                    frameIndex: CanonicalJSON.encode(imported.frameIndex), codec: imported.codec, bitDepth: imported.bitDepth,
                    orientation: imported.orientation, expectedSourceDigest: imported.sha256, expectedByteLength: imported.byteLength)
                let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
                _ = try coordinator.importVideo(projectID: project.id, expectedRevision: project.revision, asset: input, recipe: identity)
                try self.studio.refreshProject(choose: input.clipID)
                try self.activate(imported)
            } catch { self.issue = error.localizedDescription }
        }
    }

    func reopenSelected() {
        guard let item = studio.clip, let asset = studio.asset, asset.mediaKind == .video,
              let coordinator = studio.coordinator else { return }
        stop()
        cancel()
        operation = Task { [weak self] in
            guard let self else { return }
            defer { self.operation = nil }
            do {
                let url = try coordinator.sourceURL(assetID: item.sourceAssetID)
                let inspected = try await Task.detached { try await VideoMedia.inspect(url) }.value
                guard inspected.sha256 == asset.sha256, self.studio.clip?.id == item.id,
                      ContentDigest.sha256(try CanonicalJSON.encode(inspected.frameIndex)) == asset.frameIndexDigest else {
                    throw VideoMediaError.read("The saved source or exact frame index cannot be verified.")
                }
                try self.activate(inspected)
            } catch { self.issue = error.localizedDescription }
        }
    }

    private func activate(_ inspected: VideoSource) throws {
        source = inspected
        clip = studio.clip
        recipe = studio.recipe
        if let project, let clip, let saved = try studio.coordinator?.currentShotMap(projectID: project.id, clipID: clip.id) {
            cuts = Set(saved.cutSamples)
            shotMapDigest = saved.digest
        } else {
            cuts = []
            shotMapDigest = nil
        }
        rangeStart = 0
        rangeEnd = nil
        status = "\(inspected.codec.uppercased()) · \(inspected.bitDepth)-bit · \(inspected.frameIndex.isVariableFrameRate ? "VFR" : "CFR")"
        seek(0)
    }

    func seek(_ target: Int) {
        guard let source, let recipe, let renderer = studio.renderer, source.frameIndex.samples.indices.contains(target) else { return }
        stop()
        frameTask?.cancel()
        let frozen = source.frameIndex.samples[target]
        let generation = UUID()
        focusGeneration = generation
        sample = target
        updateControls(frozen)
        let lookup = try? studio.lut(for: recipe)
        let work = Task.detached(priority: .userInitiated) {
            let frames = try await VideoMedia.openFrameSource(source, startingAt: frozen.time)
            while let frame = try frames.frame() {
                if frame.pts < frozen.time { continue }
                guard frame.pts == frozen.time else { throw VideoMediaError.read("The exact requested sample was not decoded.") }
                return try Self.renderPreview(frame.rgba, source: source, recipe: recipe.resolved(at: frozen.pts),
                                              renderer: renderer, lut: lookup)
            }
            throw VideoMediaError.read("The selected presentation sample is missing.")
        }
        frameTask = Task { [weak self] in
            do {
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard let self, !Task.isCancelled, generation == self.focusGeneration else { return }
                self.image = result.graded
                self.sourceFrameImage = result.original
                self.sourcePreview = result.proxy
                self.diagnostics = Self.stats(result.diagnostics)
            } catch is CancellationError {
            } catch { self?.issue = error.localizedDescription }
        }
    }

    func play() {
        if playing { stop(); return }
        guard let source, let recipe, let renderer = studio.renderer else { return }
        frameTask?.cancel()
        let from = source.frameIndex.samples[sample]
        let lut = try? studio.lut(for: recipe)
        playing = true
        playTask = Task { [weak self] in
            guard let self else { return }
            defer { self.playing = false }
            do {
                let frames = try await VideoMedia.openFrameSource(source, startingAt: from.time)
                let start = ContinuousClock.now
                while !Task.isCancelled, let frame = try frames.frame() {
                    guard let entry = source.frameIndex.containing(frame.pts), entry.time == frame.pts else {
                        throw VideoMediaError.read("Playback decode differs from the presentation index.")
                    }
                    let render = Task.detached(priority: .userInitiated) {
                        try Self.renderPreview(frame.rgba, source: source, recipe: recipe.resolved(at: entry.pts),
                                               renderer: renderer, lut: lut)
                    }
                    let result = try await render.value
                    try Task.checkCancellation()
                    let position = CMTimeGetSeconds(CMTimeSubtract(entry.time, from.time))
                    try await ContinuousClock().sleep(until: start + .milliseconds(Int(position * 1000)))
                    self.sample = entry.sampleIndex
                    self.image = result.graded
                    self.sourceFrameImage = result.original
                    self.sourcePreview = result.proxy
                self.diagnostics = Self.stats(result.diagnostics)
                    self.updateControls(entry)
                }
            } catch is CancellationError {
            } catch { self.issue = error.localizedDescription }
        }
    }

    func stop() {
        playTask?.cancel()
        playTask = nil
        playing = false
    }

    func setCut() {
        guard sample > 0, let project, let clip, let state = studio.coordinator else { return }
        var next = cuts
        if next.contains(sample) { next.remove(sample) } else { next.insert(sample) }
        do {
            _ = try state.setShotMap(projectID: project.id, expectedRevision: project.revision,
                                    clipID: clip.id, cutSamples: next.sorted())
            cuts = next
            shotMapDigest = try state.currentShotMap(projectID: project.id, clipID: clip.id)?.digest
            try studio.refreshProject(choose: clip.id)
        } catch { issue = error.localizedDescription }
    }

    func setRangeStart() { rangeStart = sample; if let rangeEnd, rangeEnd <= sample { self.rangeEnd = nil } }
    func setRangeEnd() { if sample >= rangeStart { rangeEnd = sample + 1 } }

    func applyGrade() {
        guard let source, let recipe, let clip, let project, let state = studio.coordinator else { return }
        stop()
        do {
            let samples = source.frameIndex.samples
            let partition = [0] + cuts.sorted() + [samples.count]
            let left = scope == .shot ? (partition.last(where: { $0 <= sample }) ?? 0) : rangeStart
            let right = scope == .shot ? (partition.first(where: { $0 > sample }) ?? samples.count) : (rangeEnd ?? samples.count)
            guard left < right, samples.indices.contains(left), right <= samples.count else {
                throw VideoMediaError.read("Select a nonempty grade interval.")
            }
            var ops = recipe.resolved(at: samples[sample].pts).globalOps
            ops.exposureEV = exposure
            ops.saturation = saturation
            let end = try right == samples.count ? RationalTime(source.frameIndex.coverage.end) : samples[right].pts
            let range = try RationalRange(start: samples[left].pts, end: end)
            let next = try recipe.replacing(range, with: ops, sampleTimes: samples.map(\.pts))
            _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
                                           clipID: clip.id, baseGradeID: clip.workingGradeID,
                                           recipe: next, label: scope.rawValue + " grade")
            try studio.refreshProject(choose: clip.id)
            self.clip = studio.clip
            self.recipe = studio.recipe
            status = "Saved \(scope.rawValue.lowercased()) grade"
            seek(sample)
        } catch { issue = error.localizedDescription }
    }

    func analyze() {
        guard let source, let clip, let project, let state = studio.coordinator, let worker = studio.worker else { return }
        stop()
        cancel()
        do {
            let bytes = try CanonicalJSON.encode(source.frameIndex)
            let digest = ContentDigest.sha256(bytes)
            let range = try RationalRange(start: RationalTime(source.frameIndex.coverage.start),
                                          end: RationalTime(source.frameIndex.coverage.end))
            let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision,
                                            method: "analysis.shots", input: bytes)
            let input = WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID,
                projectID: project.id, revision: project.revision, sourceAssetID: clip.sourceAssetID,
                sourceDigest: source.sha256, clipInstanceID: clip.id, mappingID: clip.mappingID,
                gradeID: clip.workingGradeID, themeID: project.themeID, themeVersionID: project.themeVersionID,
                sourceRange: range)
            status = "Analyzing shot boundaries…"
            operationJob = ticket
            let run = Task.detached(priority: .userInitiated) {
                try await Self.shotAnalysis(source: source, scope: input, digest: digest, worker: worker)
            }
            operation = Task { [weak self] in
                guard let self else { return }
                defer { self.operation = nil; self.operationJob = nil }
                do {
                    let result = try await withTaskCancellationHandler { try await run.value } onCancel: { run.cancel() }
                    guard !Task.isCancelled, try state.finishJob(ticket, output: CanonicalJSON.encode(result)) == .succeeded else {
                        return
                    }
                    self.cuts = Set(result["cuts"]?.arrayValue?.compactMap {
                        guard case let .number(index) = $0["sample_index"] else { return nil }
                        return Int(exactly: index)
                    } ?? [])
                    _ = try state.setShotMap(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                             cutSamples: self.cuts.sorted(), analysisManifest: CanonicalJSON.encode(result))
                    self.shotMapDigest = try state.currentShotMap(projectID: project.id, clipID: clip.id)?.digest
                    try self.studio.refreshProject(choose: clip.id)
                    self.status = "\(self.cuts.count + 1) proposed shots · review cuts"
                } catch {
                    _ = try? state.finishJob(ticket, error: error.localizedDescription)
                    if !(error is CancellationError) { self.issue = error.localizedDescription }
                }
            }
        } catch { issue = error.localizedDescription }
    }

    func cancel() {
        if let operationJob { _ = try? studio.coordinator?.cancelJob(operationJob) }
        operation?.cancel()
        operation = nil
        operationJob = nil
    }

    private func updateControls(_ frame: VideoFrameSample) {
        guard let recipe else { return }
        let ops = recipe.resolved(at: frame.pts).globalOps
        exposure = ops.exposureEV
        saturation = ops.saturation
    }

    struct RenderedPreview: Sendable {
        let proxy: StillImage
        let original: CGImage
        let graded: CGImage
        let diagnostics: RenderDiagnostics
    }

    nonisolated static func renderPreview(
        _ rgba: [Float], source: VideoSource, recipe: RecipeV1, renderer: ColorRenderer, lut: CubeLUT?
    ) throws -> RenderedPreview {
        let proxy = VideoMedia.preview(rgba, source: source)
        var ungraded = recipe
        ungraded.globalOps = .identity
        ungraded.globalLUT = nil
        let old = try renderer.render(proxy.rgba, width: proxy.width, height: proxy.height, recipe: ungraded, viewProfile: .sRGB)
        let new = try renderer.render(proxy.rgba, width: proxy.width, height: proxy.height, recipe: recipe,
                                      lut: lut, viewProfile: .sRGB)
        return try RenderedPreview(proxy: proxy,
                                   original: StillMedia.displayImage(old.rgba, width: proxy.width, height: proxy.height),
                                   graded: StillMedia.displayImage(new.rgba, width: proxy.width, height: proxy.height),
                                   diagnostics: new.diagnostics)
    }

    nonisolated static func stats(_ diagnostics: RenderDiagnostics) -> String {
        let percent = (diagnostics.clippedFraction * 100).formatted(.number.precision(.fractionLength(2)))
        return "Grade clipped pixels \(percent)% · source-range channels \(diagnostics.inputRangeClipped)"
    }

    nonisolated static func shotAnalysis(source: VideoSource, scope: WorkerScope, digest: String, worker: WorkerClient) async throws -> JSONValue {
        let session = try await VideoMedia.openFrameSource(source)
        var histogramInputs: [WorkerInput] = []
        var sequence = 0
        while sequence < source.frameIndex.samples.count {
            try Task.checkCancellation()
            var inputs: [WorkerInput] = []
            var frames: [JSONValue] = []
            let stop = min(sequence + 120, source.frameIndex.samples.count)
            for index in sequence..<stop {
                guard let buffer = try session.frame(), buffer.pts == source.frameIndex.samples[index].time else {
                    throw VideoMediaError.read("Decoded analysis sample does not match its exact presentation time.")
                }
                let sample = source.frameIndex.samples[index]
                let proxy = VideoMedia.preview(buffer.rgba, source: source, maxEdge: 160)
                let input = WorkerInput(filename: "frame-\(index).rgba", bytes: proxy.floatData,
                    mediaType: "application/x-themegrade-rgbaf32le", role: "source")
                inputs.append(input)
                frames.append(.object(["sample_index": .number(Double(index)), "pts": try CanonicalJSON.value(sample.pts),
                    "duration": try CanonicalJSON.value(sample.duration),
                    "image": input.image(width: proxy.width, height: proxy.height, profile: .rec709)]))
            }
            let payload = JSONValue.object(["frame_index_digest": .string(digest), "frames": .array(frames)])
            if sequence == 0, stop == source.frameIndex.samples.count {
                return try worker.run(method: "analysis.shots", scope: scope, payload: payload, inputs: inputs)
            }
            let result = try worker.run(method: "analysis.shot_histograms", scope: scope, payload: payload, inputs: inputs)
            histogramInputs.append(WorkerInput(filename: "hist-\(sequence).json", bytes: try CanonicalJSON.encode(result),
                                               mediaType: "application/json", role: "descriptor"))
            sequence = stop
        }
        return try worker.run(method: "analysis.shots", scope: scope, payload: .object([
            "frame_index_digest": .string(digest), "histogram_artifacts": .array(histogramInputs.map(\.reference))
        ]), inputs: histogramInputs)
    }
}
