import AppKit
import AVFoundation
import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

extension VideoStudio {
    func exportVideo(_ preset: VideoEncodePreset, to destination: URL? = nil) {
        guard canExportVideo, let source, let clip, let project, let recipe, let record = studio.asset, let state = studio.coordinator,
              let renderer = studio.renderer else { return }
        let audioTrack = preserveAudio ? source.audio : nil
        do {
            try NativeCapabilities.requireExport(preset: preset.rawValue)
            stop()
            let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                                   review: preset.isDelivery)
            let conversion = preset.isDelivery && reviewCFR
            if audioTrack?.supported == false {
                throw VideoMediaError.unsupported("This video’s sound can’t be read. Turn off Preserve source audio in Shots to export without it.")
            }
            let samples = source.frameIndex.samples
            guard samples.indices.contains(rangeStart) else { throw VideoMediaError.read("Select a valid export range.") }
            let start = samples[rangeStart].time
            let end = rangeEnd.flatMap { samples.indices.contains($0) ? samples[$0].time : nil } ?? source.frameIndex.coverage.end
            let baseRate = Self.exactEncoderRate(source)
            let n: Int32 = conversion ? 24 : baseRate.0
            let d: Int32 = conversion ? 1 : baseRate.1
            let frames = (rangeEnd ?? samples.count) - rangeStart
            let rate = Double(n) / Double(d)
            let duration = CMTimeGetSeconds(CMTimeSubtract(end, start))
            let pixelCount = Double(geometry.width * geometry.height)
            let estimate: String, needed: Int64
            if let bits = preset.averageBitRate(width: geometry.width, height: geometry.height, fps: rate) {
                let videoRate = Double(bits)
                let audioRate = audioTrack.map { $0.channels == 1 ? 96_000.0 : 192_000.0 } ?? 0
                needed = Int64((videoRate + audioRate) * duration / 8 * 1.1)
                estimate = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
            } else {
                let pcm = audioTrack.map { Double($0.sampleRate * $0.channels * 3) } ?? 0
                // ProRes 422 HQ needs about 3.5 bits for each pixel.
                needed = Int64(pixelCount * 0.45 * Double(frames) + pcm * duration)
                estimate = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
            }
            let publish: @MainActor (URL) -> Void = { [weak self] target in
                guard let self, self.canExportVideo, self.clip?.id == clip.id else { return }
                if let full = DiskSpace.issue(needed: needed, at: target, free: self.studio.freeSpace) {
                    self.issue = full
                    return
                }
                do {
                    let options = VideoEncodeOptions(width: geometry.width, height: geometry.height,
                        range: CMTimeRange(start: start, end: end), preset: preset, preserveAudio: audioTrack != nil,
                        expectedFrameRateNumerator: n, expectedFrameRateDenominator: d,
                        timing: conversion ? .cfrSampleHold(numerator: 24, denominator: 1) : .preserveSource,
                        sourcePixelFormat: source.decoderPixelFormat,
                        contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight)
                    let lut = try studio.lut(for: recipe)
                    let master = preset == .masterProRes422HQ
                    let rateJSON: JSONValue = .object(["numerator": .number(Double(n)), "denominator": .number(Double(d))])
                    let videoSettings = JSONValue.object([
                        "codec": .string(preset.codecName), "bit_depth": .number(Double(preset.bitDepth)),
                        "chroma_subsampling": .string(master ? "422" : "420"),
                        "average_bitrate_bps": preset.averageBitRate(width: geometry.width, height: geometry.height,
                            fps: Double(n) / Double(d)).map { .number(Double($0)) } ?? .null,
                        "expected_frame_rate": rateJSON, "gop_frames": .number(master ? 1 : ceil(2 * Double(n) / Double(d)))
                    ])
                    let audio: JSONValue = audioTrack.map { audio in
                        .object(["codec": .string(master ? "pcm_s24le" : "aac_lc"), "sample_rate": .number(Double(audio.sampleRate)),
                                 "channels": .number(Double(audio.channels)), "channel_layout": .string(audio.channels == 1 ? "mono" : "stereo"),
                                 "bitrate_bps": master ? .null : .number(audio.channels == 1 ? 96_000 : 192_000),
                                 "source_priming_policy": .string("trim_source_metadata"),
                                 "sample_boundary_rounding": .string("nearest_ties_away")])
                    } ?? .null
                    let output = OutputBinding(preset: preset.rawValue, outputProfile: .rec709, mediaKind: "video",
                        container: master ? "mov" : "mp4", contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight,
                        encodedWidth: geometry.width, encodedHeight: geometry.height, alphaPolicy: "opaque", background: nil,
                        imageQuality: nil, video: videoSettings, audio: audio, frameRate: conversion ? rateJSON : .null,
                        platform: .object(["pixel_format": .number(Double(preset.outputPixelFormat)), "colour_tags": .string("BT.709")]
                            .merging(Self.frozenColorFormat(source.colorFormat)) { _, format in format }),
                        sourceRange: try RationalRange(start: RationalTime(start), end: RationalTime(end)))
                    let token = UUIDv7.make()
                    let frozen = try NativeExportSnapshot.prepare(state: state, project: project, clip: clip, asset: record,
                                                                   recipe: recipe, output: output, destinationToken: token)
                    let job = try state.beginVideoExport(projectID: project.id, expectedRevision: project.revision,
                                                         snapshot: frozen.snapshot, destination: target, destinationToken: token)
                    do {
                        let stage = try state.reserveVideoStage(job)
                        runReservedVideoExport(source: source, recipe: recipe, renderer: renderer, lut: lut, options: options,
                                               geometry: geometry, job: job, stage: stage, state: state,
                                               localGrade: frozen.localGrade)
                    } catch {
                        try? state.failVideoExport(job, reason: error.localizedDescription)
                        throw error
                    }
                } catch { self.issue = error.localizedDescription }
            }
            if let destination {
                publish(destination)
            } else {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [preset.isDelivery ? .mpeg4Movie : .quickTimeMovie]
                let recipeDigest = ContentDigest.sha256(try CanonicalJSON.encode(recipe))
                panel.nameFieldStringValue = source.url.deletingPathExtension().lastPathComponent + "-" +
                    clip.id.uuidString.suffix(8) + "-" + recipeDigest.prefix(8) + "." + preset.fileExtension
                let audioSummary = source.audio == nil ? "No source audio"
                    : audioTrack == nil ? "Video only"
                    : audioTrack?.mixed == true ? "Sound converted to 48 kHz \(audioTrack?.channels == 1 ? "mono" : "stereo")" : "Preserve audio programme"
                panel.message = "\(geometry.contentWidth) × \(geometry.contentHeight) · SDR Rec.709 · " +
                    (conversion ? "24 fps sample hold" : "Preserve source timing") + " · " +
                    audioSummary +
                    "\nEstimated size: " + estimate
                panel.chooseWorkspaceURL(publish)
            }
        } catch { issue = error.localizedDescription }
    }

    func retryVideoExport(_ previous: JobTicket) {
        guard operation == nil, studio.nativeExport == nil, let state = studio.coordinator, let renderer = studio.renderer,
              previous.projectID == project?.id else { return }
        stop()
        do {
            let frozen = try FrozenVideoRetry(state: state, ticket: previous)
            let recipe = try state.recipe(gradeID: frozen.gradeID)
            guard recipe.sourceAssetID == frozen.asset.id, recipe.clipInstanceID == frozen.clipID,
                  ContentDigest.sha256(try CanonicalJSON.encode(recipe)) == frozen.recipeDigest else {
                throw VideoMediaError.read("The frozen export recipe could not be verified.")
            }
            let lut = try studio.lut(for: recipe)
            let localGrade = try frozen.localPlan(state: state, recipe: recipe)
            let library = Studio.SourceLibrary(state)
            launchOperation(status: "Verifying the original source for export retry…") { scoped, generation in
                let inspect = Task.detached(priority: .userInitiated) { [asset = frozen.asset] in
                    try await library.inspectVideo(assetID: asset.id, expectedDigest: asset.sha256)
                }
                let source = try await withTaskCancellationHandler { try await inspect.value } onCancel: { inspect.cancel() }
                try scoped.checkOperation(generation)
                guard scoped.project?.id == previous.projectID else { throw CancellationError() }
                let plan = try frozen.rebuild(source)
                let next = try state.retryVideoExport(previous)
                do {
                    let stage = try state.reserveVideoStage(next)
                    scoped.runReservedVideoExport(source: source, recipe: recipe, renderer: renderer, lut: lut,
                        options: plan.options, geometry: plan.geometry, job: next, stage: stage, state: state,
                        localGrade: localGrade)
                } catch {
                    try? state.failVideoExport(next, reason: error.localizedDescription)
                    throw error
                }
            }
        } catch { issue = error.localizedDescription }
    }

    func runReservedVideoExport(
        source: VideoSource, recipe: RecipeV1, renderer: ColorRenderer, lut: CubeLUT?, options: VideoEncodeOptions,
        geometry: VideoOutputGeometry, job: JobTicket, stage: ReservedVideoStage, state: ProjectCoordinator,
        localGrade: FrozenLocalGrade?, frameProcessed: (@Sendable (Int) -> Void)? = nil
    ) {
        bindReservedExport(job)
        status = "Rendering frozen \(options.preset == .masterProRes422HQ ? "master" : "review") export…"
        let render = Task.detached(priority: .userInitiated) { [weak self] in
            let access = stage.parent.startAccessingSecurityScopedResource()
            defer { if access { stage.parent.stopAccessingSecurityScopedResource() } }
            let output = try await Self.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: lut,
                                        destination: stage.output, options: options, geometry: geometry,
                                        localGrade: localGrade, progress: { [weak self] processed, total in
                Task { @MainActor [weak self] in
                    guard let self, self.operationJob == job else { return }
                    self.status = "Rendering source frames \(processed) of \(total)…"
                }
            }, frameProcessed: frameProcessed)
            let verified = try VerifiedExportFile(staged: stage.output, expectedSHA256: output.outputSHA256)
            return (output, verified)
        }
        operation = Task { [weak self] in
            defer {
                if self?.operationJob == job { self?.operation = nil; self?.operationJob = nil }
            }
            do {
                let (output, verified) = try await withTaskCancellationHandler { try await render.value } onCancel: { render.cancel() }
                try Task.checkCancellation()
                let receipt = try CanonicalJSON.encode(JSONValue.object([
                    "output_sha256": .string(output.outputSHA256), "frame_count": .number(Double(output.frameCount)),
                    "audio_samples": output.audio.map { .string(String($0.samplesAppended)) } ?? .null
                ]))
                try state.completeVideoExport(job, verified: verified, receipt: receipt)
                try? state.discardVideoStage(job)
                if self?.operationJob == job { self?.status = "Exported \(stage.filename)" }
            } catch {
                try? state.failVideoExport(job, reason: error.localizedDescription)
                if self?.operationJob == job, !(error is CancellationError) { self?.issue = error.localizedDescription }
            }
        }
    }

    nonisolated static func exactEncoderRate(_ source: VideoSource) -> (Int32, Int32) {
        if let first = source.frameIndex.samples.first, !source.frameIndex.isVariableFrameRate,
           let denominator = Int32(exactly: first.duration.ticks), denominator > 0 {
            return (first.duration.timescale, denominator)
        }
        let ntsc = Int32((source.nominalRate * 1001 / 1000).rounded()) * 1000
        if abs(source.nominalRate - Double(ntsc) / 1001) < 0.005 { return (ntsc, 1001) }
        return (Int32(max(1, source.nominalRate.rounded())), 1)
    }

    /// What an export says about the format it read. Ordinary video adds nothing, so older exports still match.
    nonisolated static func frozenColorFormat(_ format: VideoColorFormat) -> [String: JSONValue] {
        format == .rec709 ? [:] : ["source_color_format": .string(format.rawValue)]
    }

    nonisolated static func encodeVideo(
        source: VideoSource, recipe: RecipeV1, renderer: ColorRenderer, lut: CubeLUT?,
        destination: URL, options: VideoEncodeOptions, geometry: VideoOutputGeometry, localGrade: FrozenLocalGrade? = nil,
        progress: (@Sendable (Int, Int) -> Void)? = nil, frameProcessed: (@Sendable (Int) -> Void)? = nil
    ) async throws -> VideoEncodingResult {
        let scoped = source.url.startAccessingSecurityScopedResource()
        defer { if scoped { source.url.stopAccessingSecurityScopedResource() } }
        guard try VideoMedia.sourceIdentity(source.url).digest == source.sha256 else {
            throw VideoMediaError.read("The source file changed after import.")
        }
        if recipe.hasSpatialEdits {
            guard let localGrade else {
                throw VideoMediaError.read("Local colour export requires an authenticated frozen mask plan.")
            }
            let sourceRange = try RationalRange(start: RationalTime(options.range.start), end: RationalTime(options.range.end))
            let index = ContentDigest.sha256(try CanonicalJSON.encode(source.frameIndex))
            try localGrade.validateExport(recipe: recipe, sourceDigest: source.sha256, frameIndexDigest: index,
                                          sourceRange: sourceRange)
        }
        let covered = source.frameIndex.samples.filter { options.range.containsTime($0.time) }.count
        var rendered = 0
        var lastReported = 0.0
        return try await VideoEncoder.encode(source: source.url, destination: destination, options: options) { sample in
            try Task.checkCancellation()
            guard let pixel = sample.imageBuffer,
                  let frame = source.frameIndex.containing(sample.presentationTimeStamp),
                  frame.time == sample.presentationTimeStamp else {
                throw VideoMediaError.read("Export decode differs from the frozen presentation index.")
            }
            let input = try VideoMedia.decode(pixel, source: source)
            let output = try renderGradedVideoFrame(input, width: source.orientedWidth, height: source.orientedHeight,
                recipe: recipe.resolved(at: frame.pts), renderer: renderer, lut: lut, frame: frame,
                localGrade: localGrade, finalWorkingLinear: true)
            let packed = try VideoOutputPixels.pack(output.rgba, sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                                    geometry: geometry, format: options.preset.outputPixelFormat)
            rendered += 1
            frameProcessed?(rendered)
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastReported >= 0.1 {
                progress?(min(rendered, covered), covered)
                lastReported = now
            }
            return packed
        }
    }
}
