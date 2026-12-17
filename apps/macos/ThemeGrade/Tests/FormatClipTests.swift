import CoreMedia
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
@testable import ThemeGrade

/// N28-T03 and T06: every common kind of clip opens and exports with the same colours, or says plainly why it can't.
/// `tools/make-format-clips.sh` makes the clips. They need ffmpeg and 100 MB, so they aren't kept in Git.
@MainActor
struct FormatClipTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["THEMEGRADE_FORMAT_CLIPS"]
    /// Clips that can't be opened, and a part of what the app says about each.
    private static let refused = ["av1.mp4": "AV1", "mjpeg.mov": "JPEG", "h264_nonsquare.mp4": "pixels"]
    private static let formats: [String: VideoColorFormat] = [
        "hevc_hlg_iphone.mov": .hlg, "prores_hlg.mov": .hlg, "hevc_pq.mov": .pq, "hevc_2020sdr.mov": .rec2020,
        "hevc_p3.mov": .videoP3, "h264_srgb_screen.mov": .sRGB, "h264_601ntsc.mp4": .ntsc, "h264_601pal.mp4": .pal
    ]

    private func firstFrame(_ source: VideoSource) async throws -> [Float] {
        let reader = try await VideoMedia.openFrameSource(source)
        return try #require(try reader.frame()).rgba
    }

    @Test(.enabled(if: folder != nil, "Needs the clips that tools/make-format-clips.sh makes."))
    func everyCommonKindOfClipOpensAndExportsTheSameColours() async throws {
        _ = try await NativeCapabilities.current()
        let clips = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: try #require(Self.folder)), includingPropertiesForKeys: nil)
            .filter { ["mov", "mp4", "m4v"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        try #require(!clips.isEmpty)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let renderer = try (try? ColorRenderer(backend: .metal)) ?? ColorRenderer(backend: .cpu)
        for clip in clips {
            let name = clip.lastPathComponent
            let source: VideoSource
            do {
                source = try await NativeCapabilities.inspectVideoForImport(clip)
            } catch {
                print("CLIP \(name): refused. \(error.localizedDescription)")
                let part = try #require(Self.refused[name], "\(name) should open: \(error.localizedDescription)")
                #expect(error.localizedDescription.contains(part))
                continue
            }
            #expect(Self.refused[name] == nil, "\(name) was expected to be refused")
            if let expected = Self.formats[name] { #expect(source.colorFormat == expected, "\(name)") }


            let output = root.appending(path: "\(name).mov")
            let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
            let rate = VideoStudio.exactEncoderRate(source)
            let half = CMTimeRange(start: source.frameIndex.coverage.start, end: source.frameIndex.samples[min(12, source.frameIndex.samples.count - 1)].time)
            let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: half,
                preset: .masterProRes422HQ, preserveAudio: source.audio?.supported == true, expectedFrameRateNumerator: rate.0,
                expectedFrameRateDenominator: rate.1, sourcePixelFormat: source.decoderPixelFormat,
                contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight)
            let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709)
            let started = ContinuousClock.now
            _ = try await VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: nil, destination: output,
                                                  options: options, geometry: geometry, localGrade: nil, progress: { _, _ in })
            let perFrame = (ContinuousClock.now - started) / .milliseconds(1) / Double(min(12, source.frameIndex.samples.count))
            let exported = try await VideoMedia.inspect(output)
            #expect(exported.colorFormat == .rec709)
            #expect((source.audio?.supported == true) == (exported.audio?.supported == true), "\(name) sound")
            let before = try await firstFrame(source), after = try await firstFrame(exported)
            try #require(before.count == after.count)
            // Compares 8 × 8 blocks, so compressed grain isn't counted as a change of colour. Sharp colour edges can
            // decode to values past black or white, which no screen or file shows.
            let width = source.orientedWidth, across = width / 8, down = source.orientedHeight / 8
            var gaps = [Double](repeating: 0, count: across * down * 3)
            for y in 0..<down * 8 {
                for x in 0..<across * 8 {
                    for channel in 0..<3 {
                        let index = (y * width + x) * 4 + channel
                        gaps[(y / 8 * across + x / 8) * 3 + channel]
                            += Double(min(1, max(0, after[index])) - min(1, max(0, before[index]))) / 64 * 255
                    }
                }
            }
            let levels = gaps.reduce(0) { $0 + abs($1) } / Double(gaps.count)
            let sound = source.audio.map { "\($0.sampleRate) Hz, \($0.channels) ch\($0.mixed ? ", mixed" : "")" } ?? "none"
            print("CLIP \(name): \(source.codec) \(source.bitDepth)-bit, \(source.colorFormat.fullName), \(source.recognition.evidence.rawValue), "
                  + "sound \(sound), export differs by \(levels.formatted(.number.precision(.fractionLength(2)))) of 255 levels, "
                  + "\(perFrame.formatted(.number.precision(.fractionLength(0)))) ms a frame")
            #expect(levels <= 1, "\(name) differs by \(levels)")
        }
    }
}
