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
    func exportVideo(_ preset: VideoEncodePreset) {
        guard let source, let clip, let project, let recipe, let record = studio.asset, let state = studio.coordinator,
              let renderer = studio.renderer else { return }
        stop()
        do {
            let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                                   review: preset == .reviewH264)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [preset == .reviewH264 ? .mpeg4Movie : .quickTimeMovie]
            let recipeDigest = ContentDigest.sha256(try CanonicalJSON.encode(recipe))
            panel.nameFieldStringValue = source.url.deletingPathExtension().lastPathComponent + "-" +
                clip.id.uuidString.suffix(8) + "-" + recipeDigest.prefix(8) + "." + preset.fileExtension
            let conversion = preset == .reviewH264 && reviewCFR
            if preserveAudio && source.audio?.supported == false {
                throw VideoMediaError.unsupported("The source audio layout or rate is unsupported. Choose video-only export explicitly.")
            }
            panel.message = "\(geometry.contentWidth) × \(geometry.contentHeight) · SDR Rec.709 · " +
                (conversion ? "24 fps sample hold" : "Preserve source timing") + " · " +
                (preserveAudio ? "Preserve audio programme" : "Video only")
            guard panel.runModal() == .OK, let target = panel.url else { return }
            let samples = source.frameIndex.samples
            let start = samples[rangeStart].time
            let end = rangeEnd.flatMap { samples.indices.contains($0) ? samples[$0].time : nil } ?? source.frameIndex.coverage.end
            let baseRate = exactEncoderRate(source)
            let n: Int32 = conversion ? 24 : baseRate.0
            let d: Int32 = conversion ? 1 : baseRate.1
            let options = VideoEncodeOptions(width: geometry.width, height: geometry.height,
                range: CMTimeRange(start: start, end: end), preset: preset, preserveAudio: preserveAudio,
                expectedFrameRateNumerator: n, expectedFrameRateDenominator: d,
                timing: conversion ? .cfrSampleHold(numerator: 24, denominator: 1) : .preserveSource,
                sourcePixelFormat: source.decoderPixelFormat,
                contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight)
            let lut = try studio.lut(for: recipe)
            let master = preset == .masterProRes422HQ
            let rate: JSONValue = .object(["numerator": .number(Double(n)), "denominator": .number(Double(d))])
            let videoSettings = JSONValue.object([
                "codec": .string(master ? "prores422hq" : "h264_high"), "bit_depth": .number(master ? 10 : 8),
                "chroma_subsampling": .string(master ? "422" : "420"),
                "average_bitrate_bps": master ? .null : .number(max(4_000_000,
                    (Double(geometry.width * geometry.height) * Double(n) / Double(d) * 0.12).rounded())),
                "expected_frame_rate": rate, "gop_frames": .number(master ? 1 : ceil(2 * Double(n) / Double(d)))
            ])
            let audio: JSONValue = preserveAudio ? source.audio.map { audio in
                .object(["codec": .string(master ? "pcm_s24le" : "aac_lc"), "sample_rate": .number(Double(audio.sampleRate)),
                         "channels": .number(Double(audio.channels)), "channel_layout": .string(audio.channels == 1 ? "mono" : "stereo"),
                         "bitrate_bps": master ? .null : .number(audio.channels == 1 ? 96_000 : 192_000),
                         "source_priming_policy": .string("trim_source_metadata"),
                         "sample_boundary_rounding": .string("nearest_ties_away")])
            } ?? .null : .null
            let output = OutputBinding(preset: preset.rawValue, outputProfile: .rec709, mediaKind: "video",
                container: master ? "mov" : "mp4", contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight,
                encodedWidth: geometry.width, encodedHeight: geometry.height, alphaPolicy: "opaque", background: nil,
                imageQuality: nil, video: videoSettings, audio: audio, frameRate: conversion ? rate : .null,
                platform: .object(["pixel_format": .number(Double(preset.outputPixelFormat)), "colour_tags": .string("BT.709")]),
                sourceRange: try RationalRange(start: RationalTime(start), end: RationalTime(end)))
            let snapshot = try NativeExportSnapshot.freeze(state: state, project: project, clip: clip, asset: record,
                                                            recipe: recipe, output: output)
            let job = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "export", input: snapshot)
            operationJob = job
            status = "Rendering frozen \(preset == .masterProRes422HQ ? "master" : "review") export…"
            let staged = target.deletingLastPathComponent().appendingPathComponent(
                ".themegrade-stage-" + job.jobID.uuidString.lowercased() + "." + preset.fileExtension)
            let task = Task.detached(priority: .userInitiated) {
                try Self.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: lut,
                                     destination: staged, options: options, geometry: geometry)
            }
            operation = Task { [weak self] in
                defer { try? FileManager.default.removeItem(at: staged) }
                guard let self else { return }
                defer {
                    if self.operationJob?.jobID == job.jobID { self.operation = nil; self.operationJob = nil }
                }
                do {
                    let output = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                    try Task.checkCancellation()
                    guard try state.jobState(job) == .running else { throw CancellationError() }
                    guard Darwin.renamex_np(staged.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                        throw VideoMediaError.read("Unable to publish to this destination. Choose a new filename.")
                    }
                    let receipt = try CanonicalJSON.encode(JSONValue.object([
                        "output_sha256": .string(output.outputSHA256), "frame_count": .number(Double(output.frameCount)),
                        "audio_samples": output.audio.map { .string(String($0.samplesAppended)) } ?? .null
                    ]))
                    _ = try state.finishJob(job, output: receipt)
                    self.status = "Exported \(target.lastPathComponent)"
                } catch {
                    _ = try? state.finishJob(job, error: error.localizedDescription)
                    if !(error is CancellationError) { self.issue = error.localizedDescription }
                }
            }
        } catch { issue = error.localizedDescription }
    }

    private func exactEncoderRate(_ source: VideoSource) -> (Int32, Int32) {
        if let first = source.frameIndex.samples.first, !source.frameIndex.isVariableFrameRate,
           let denominator = Int32(exactly: first.duration.ticks), denominator > 0 {
            return (first.duration.timescale, denominator)
        }
        let ntsc = Int32((source.nominalRate * 1001 / 1000).rounded()) * 1000
        if abs(source.nominalRate - Double(ntsc) / 1001) < 0.005 { return (ntsc, 1001) }
        return (Int32(max(1, source.nominalRate.rounded())), 1)
    }

    nonisolated static func encodeVideo(
        source: VideoSource, recipe: RecipeV1, renderer: ColorRenderer, lut: CubeLUT?,
        destination: URL, options: VideoEncodeOptions, geometry: VideoOutputGeometry
    ) throws -> VideoEncodingResult {
        let scoped = source.url.startAccessingSecurityScopedResource()
        defer { if scoped { source.url.stopAccessingSecurityScopedResource() } }
        guard try VideoMedia.sourceIdentity(source.url).digest == source.sha256 else {
            throw VideoMediaError.read("The source file changed after import.")
        }
        return try VideoEncoder.encode(source: source.url, destination: destination, options: options) { sample in
            try Task.checkCancellation()
            guard let pixel = sample.imageBuffer,
                  let frame = source.frameIndex.containing(sample.presentationTimeStamp),
                  frame.time == sample.presentationTimeStamp else {
                throw VideoMediaError.read("Export decode differs from the frozen presentation index.")
            }
            let input = try VideoMedia.decode(pixel, orientation: source.orientation)
            let output = try renderer.render(input, width: source.orientedWidth, height: source.orientedHeight,
                                              recipe: recipe.resolved(at: frame.pts), lut: lut, finalWorkingLinear: true)
            return try VideoOutputPixels.pack(output.rgba, sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                              geometry: geometry, format: options.preset.outputPixelFormat)
        }
    }
}
