import CoreMedia
import CoreVideo
import CryptoKit
import Foundation
import ThemeGradeContracts
import XCTest
@testable import ThemeGradeMedia

final class VideoEncoderTests: XCTestCase {
    func testTrimmedProResPCMRetainsSampleRatePrecisionAndExactImpulse() async throws {
        try await withFixtureDirectory { folder, ffmpeg in
            let source = folder.appendingPathComponent("source.mov")
            let output = folder.appendingPathComponent("master.mov")
            try makeSource(ffmpeg: ffmpeg, at: source, audioRate: 44_100, impulseSample: 4_000)
            let original = try digest(source)
            let options = VideoEncodeOptions(
                width: 64, height: 64,
                range: CMTimeRange(start: time(1, 24), duration: time(8, 24)),
                preset: .masterProRes422HQ, expectedFrameRateNumerator: 24
            )
            let result = try await VideoEncoder.encode(source: source, destination: output, options: options, transform: image)
            XCTAssertEqual(result.samples.map(\.pts), (0..<8).map { time(Int64($0), 24) })
            XCTAssertEqual(result.samples.map(\.duration), Array(repeating: time(1, 24), count: 8))
            XCTAssertEqual(result.duration, time(8, 24))
            XCTAssertEqual(result.audio?.sampleRate, 44_100)
            XCTAssertEqual(result.audio?.channels, 1)
            XCTAssertEqual(result.audio?.samplesAppended, 14_700)
            XCTAssertEqual(result.audio?.startRoundingDisplacement, time(1, 88_200))
            XCTAssertEqual(result.audio?.endRoundingDisplacement, time(1, 88_200))
            XCTAssertEqual(try digest(source), original)
            XCTAssertEqual(try digest(output), result.outputSHA256)

            let pcm = try decodedPCM(ffmpeg: ffmpeg, url: output)
            XCTAssertEqual(pcm.count, 14_700)
            XCTAssertEqual(pcm.firstIndex(of: pcm.max() ?? 0), 2_162)
            XCTAssertEqual(pcm.max(), 4_194_304)
        }
    }

    func testReorderedH264AacInputUsesPresentationClockAndDoesNotDoubleTrimPriming() async throws {
        try await withFixtureDirectory { folder, ffmpeg in
            let source = folder.appendingPathComponent("input.mp4")
            try makeSource(ffmpeg: ffmpeg, at: source, audioRate: 48_000, impulseSample: 4_800, useAAC: true)
            let output = folder.appendingPathComponent("master.mov")
            let options = VideoEncodeOptions(
                width: 64, height: 64,
                range: CMTimeRange(start: time(1, 24), duration: time(14, 24)),
                preset: .masterProRes422HQ, expectedFrameRateNumerator: 24
            )
            let result = try await VideoEncoder.encode(source: source, destination: output, options: options, transform: image)
            XCTAssertEqual(result.samples.map(\.pts), (0..<14).map { time(Int64($0), 24) })
            let pcm = try decodedPCM(ffmpeg: ffmpeg, url: output)
            XCTAssertEqual(pcm.count, 28_000)
            let peak = try XCTUnwrap(pcm.firstIndex(of: pcm.max() ?? 0))
            XCTAssertLessThanOrEqual(abs(peak - 2_800), 1)
        }
    }

    func testReviewPreservesVfrOrExplicitlySamplesCfr() async throws {
        try await withFixtureDirectory { folder, ffmpeg in
            let source = folder.appendingPathComponent("source.mp4")
            _ = try ffmpegRun(ffmpeg, [
                "-f", "lavfi", "-i", "testsrc2=size=64x96:rate=30:duration=1",
                "-vf", "select='not(mod(n,4)) + not(mod(n,4)-1)'", "-fps_mode", "vfr",
                "-c:v", "libx264", "-bf", "0", "-pix_fmt", "yuv420p",
            ] + colorTags + [source.path])
            let sourceTimes = (0..<30).filter { $0 % 4 < 2 }
            for (name, timing) in [
                ("vfr", VideoEncodeTiming.preserveSource),
                ("cfr", VideoEncodeTiming.cfrSampleHold(numerator: 25, denominator: 1)),
            ] {
                let options = VideoEncodeOptions(
                    width: 64, height: 96, range: CMTimeRange(start: .zero, duration: time(1, 1)),
                    preset: .reviewH264, preserveAudio: false, expectedFrameRateNumerator: name == "vfr" ? 30 : 25,
                    timing: timing, sourcePixelFormat: VideoEncodePreset.reviewH264.outputPixelFormat
                )
                let output = folder.appendingPathComponent("\(name).mp4")
                let result = try await VideoEncoder.encode(source: source, destination: output, options: options, transform: image)
                if name == "vfr" {
                    XCTAssertEqual(result.samples.map(\.pts), sourceTimes.map { time(Int64($0), 30) })
                    let sampleEnds = Array(sourceTimes.dropFirst()) + [30]
                    XCTAssertEqual(result.samples.map(\.duration),
                                   zip(sourceTimes, sampleEnds).map { time(Int64($1 - $0), 30) })
                } else {
                    XCTAssertEqual(result.samples.map(\.pts), (0..<25).map { time(Int64($0), 25) })
                    XCTAssertEqual(result.samples.map(\.duration), Array(repeating: time(1, 25), count: 25))
                }
                XCTAssertEqual(result.duration, time(1, 1))
                XCTAssertNil(result.audio)
            }
        }
    }

    func testCancellationDoesNotPublishAndMultichannelRequiresExplicitOmission() async throws {
        try await withFixtureDirectory { folder, ffmpeg in
            let source = folder.appendingPathComponent("source.mov")
            _ = try ffmpegRun(ffmpeg, [
                "-f", "lavfi", "-i", "testsrc2=size=64x64:rate=24:duration=1",
                "-f", "lavfi", "-i", "anullsrc=channel_layout=5.1:sample_rate=48000", "-t", "1",
                "-c:v", "prores_ks", "-profile:v", "3", "-pix_fmt", "yuv422p10le", "-c:a", "pcm_s24le",
            ] + colorTags + [source.path])
            let original = try digest(source)
            let output = folder.appendingPathComponent("master.mov")
            let range = CMTimeRange(start: .zero, duration: time(1, 1))
            let preserving = VideoEncodeOptions(width: 64, height: 64, range: range, preset: .masterProRes422HQ,
                                                expectedFrameRateNumerator: 24)
            await assertThrows(try await VideoEncoder.encode(source: source, destination: output,
                                                             options: preserving, transform: image)) { error in
                guard case VideoEncodingError.unsupported = error else { return XCTFail("Unexpected error: \(error)") }
            }
            let omitting = VideoEncodeOptions(width: 64, height: 64, range: range, preset: .masterProRes422HQ,
                                             preserveAudio: false, expectedFrameRateNumerator: 24)
            var visited = 0
            await assertThrows(try await VideoEncoder.encode(source: source, destination: output, options: omitting,
                                                             transform: { sample in
                visited += 1
                if visited == 3 { throw CancellationError() }
                return try image(sample)
            })) { error in
                XCTAssertTrue(error is CancellationError)
            }
            XCTAssertEqual(visited, 3)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["source.mov"])
            XCTAssertEqual(try digest(source), original)
            let result = try await VideoEncoder.encode(source: source, destination: output, options: omitting, transform: image)
            XCTAssertNil(result.audio)
            XCTAssertEqual(result.frameCount, 24)
            await assertThrows(try await VideoEncoder.encode(source: source, destination: output,
                                                             options: omitting, transform: image))
            XCTAssertEqual(try digest(output), result.outputSHA256)
        }
    }

    func testNativeOccurrenceHandlePlanReportsBoundsAndWriterUsesExactFrameRange() async throws {
        let (folder, ffmpeg) = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mov")
        _ = try ffmpegRun(ffmpeg, [
            "-f", "lavfi", "-i", "testsrc2=size=64x64:rate=24:duration=1",
            "-vf", "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
            "-c:v", "prores_ks", "-profile:v", "3", "-pix_fmt", "yuv422p10le", "-movflags", "+write_colr",
        ] + colorTags + [source.path])
        let index = try await VideoMedia.inspect(source).frameIndex
        let original = try digest(source)
        let cut = try RationalRange(start: RationalTime(time(2, 24)), end: RationalTime(time(6, 24)))
        let handles = try VideoHandlePlan(index: index, editedRange: cut, requested: RationalTime(time(5, 24)))
        XCTAssertEqual(handles.suppliedBefore, try RationalTime(time(2, 24)))
        XCTAssertEqual(handles.suppliedAfter, try RationalTime(time(5, 24)))
        XCTAssertTrue(handles.beforeSourceLimited)
        XCTAssertFalse(handles.afterSourceLimited)
        XCTAssertEqual(try CanonicalJSON.decode(VideoHandlePlan.self, from: CanonicalJSON.encode(handles)), handles)

        let halfway = try VideoHandlePlan(index: index, editedRange: cut, requested: RationalTime(time(3, 48)))
        XCTAssertTrue(halfway.beforeFrameAligned)
        XCTAssertTrue(halfway.afterFrameAligned)
        XCTAssertEqual(halfway.suppliedBefore, try RationalTime(time(1, 24)))
        XCTAssertEqual(halfway.suppliedAfter, try RationalTime(time(1, 24)))

        let output = folder.appendingPathComponent("occurrence.mov")
        let options = VideoEncodeOptions(width: 64, height: 64, range: handles.timeRange, preset: .masterProRes422HQ,
                                         preserveAudio: false, expectedFrameRateNumerator: 24)
        let result = try await VideoEncoder.encode(source: source, destination: output, options: options, transform: image)
        XCTAssertEqual(result.samples.map(\.pts), (0..<11).map { time(Int64($0), 24) })
        XCTAssertEqual(result.duration, time(11, 24))
        XCTAssertEqual(try digest(source), original)
    }

    private let colorTags = ["-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-color_range", "tv"]

    private func time(_ value: Int64, _ scale: Int32) -> CMTime {
        CMTime(value: value, timescale: scale)
    }

    private func image(_ sample: CMSampleBuffer) throws -> CVPixelBuffer {
        try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
    }

    private func withFixtureDirectory(_ body: (URL, URL) async throws -> Void) async throws {
        let (directory, executable) = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory, executable)
    }

    // XCTAssertThrowsError takes only a synchronous expression.
    private func assertThrows<T>(_ expression: @autoclosure () async throws -> T, file: StaticString = #filePath,
                                 line: UInt = #line, _ handler: (Error) -> Void = { _ in }) async {
        do {
            _ = try await expression()
            XCTFail("Expected an error.", file: file, line: line)
        } catch {
            handler(error)
        }
    }

    private func fixtureDirectory() throws -> (URL, URL) {
        let fm = FileManager.default
        let candidates = [
            ProcessInfo.processInfo.environment["THEMEGRADE_FFMPEG"],
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
        ].compactMap { $0 }
        guard let executable = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("FFmpeg is unavailable for the independent codec and audio fixtures.")
        }
        let directory = fm.temporaryDirectory.appendingPathComponent("themegrade-video-test-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        return (directory, URL(fileURLWithPath: executable))
    }

    private func makeSource(
        ffmpeg: URL, at destination: URL, audioRate: Int, impulseSample: Int, useAAC: Bool = false
    ) throws {
        let video = useAAC
            ? ["-c:v", "libx264", "-bf", "2", "-pix_fmt", "yuv420p"]
            : ["-c:v", "prores_ks", "-profile:v", "3", "-pix_fmt", "yuv422p10le"]
        let audio = useAAC ? ["-c:a", "aac", "-b:a", "96k"] : ["-c:a", "pcm_s24le"]
        _ = try ffmpegRun(ffmpeg, [
            "-f", "lavfi", "-i", "testsrc2=size=64x64:rate=24:duration=1",
            "-f", "lavfi", "-i", "aevalsrc=if(eq(n\\,\(impulseSample))\\,0.5\\,0):s=\(audioRate):d=1",
        ] + video + audio + colorTags + [destination.path])
    }

    private func ffmpegRun(_ executable: URL, _ arguments: [String]) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["-hide_banner", "-loglevel", "error", "-nostdin"] + arguments
        process.standardOutput = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return bytes
    }

    private func decodedPCM(ffmpeg: URL, url: URL) throws -> [Int32] {
        let bytes = try ffmpegRun(ffmpeg, ["-i", url.path, "-map", "0:a:0", "-f", "s24le", "-"])
        XCTAssertEqual(bytes.count % 3, 0)
        return bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            stride(from: 0, to: raw.count - raw.count % 3, by: 3).map {
                let value = UInt32(raw[$0]) | (UInt32(raw[$0 + 1]) << 8) | (UInt32(raw[$0 + 2]) << 16)
                return Int32(bitPattern: value << 8) >> 8
            }
        }
    }

    private func digest(_ file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }
}
