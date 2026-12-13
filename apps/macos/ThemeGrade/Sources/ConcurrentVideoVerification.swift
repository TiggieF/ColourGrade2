#if THEMEGRADE_VERIFICATION
import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia

@MainActor
enum ConcurrentVideoVerification {
    static func run(exportOnly: Bool = false) -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                guard arguments.count == 4 else { throw ContractError.invalid("Supply a source and a new output folder.") }
                let source = try await VideoMedia.inspect(URL(fileURLWithPath: arguments[2]))
                let root = URL(fileURLWithPath: arguments[3])
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try await verify(source, root: root, exportOnly: exportOnly)
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Video performance check failed: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Concurrent video verification run loop exited.")
    }

    private static func verify(_ source: VideoSource, root: URL, exportOnly: Bool) async throws {
        let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709,
                              globalOps: OpsV1(exposureEV: 0.25, warmth: 0.1))
        let renderer = try ColorRenderer(backend: .metal)
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
        let rate = VideoStudio.exactEncoderRate(source)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: exportOnly, expectedFrameRateNumerator: rate.0,
            expectedFrameRateDenominator: rate.1,
            sourcePixelFormat: source.decoderPixelFormat)
        if exportOnly {
            let final = root.appendingPathComponent("master.mov")
            let thermalStart = ProcessInfo.processInfo.thermalState.rawValue
            let started = ContinuousClock.now
            let result = try await Task.detached(priority: .userInitiated) {
                try await VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: nil,
                                            destination: final, options: options, geometry: geometry)
            }.value
            let elapsed = started.duration(to: .now).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            let samples = source.frameIndex.samples
            guard result.frameCount == samples.count,
                  zip(result.samples, samples).allSatisfy({
                      $0.pts == $1.time - options.range.start && $0.duration == $1.length
                  }) else {
                throw ContractError.invalid("The benchmark export did not preserve the source presentation intervals.")
            }
            let duration = CMTimeGetSeconds(options.range.duration)
            print("Master \(geometry.width)×\(geometry.height), \(result.frameCount) frames, \(duration) source seconds")
            print("Export \(seconds) s, \(seconds / duration)× clip length, thermal state \(thermalStart) → \(ProcessInfo.processInfo.thermalState.rawValue)")
            print("Source \(source.sha256), output \(result.outputSHA256); PCM samples per channel \(result.audio?.samplesAppended ?? 0)")
            return
        }
        let final = root.appendingPathComponent("concurrent.mov")
        let trace = FrameOverlap()
        let started = ContinuousClock.now
        let exporting = Task.detached(priority: .userInitiated) {
            try await VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: nil,
                                        destination: final, options: options, geometry: geometry) { count, _ in
                trace.advancedExport(to: count)
            }
        }
        let previewing = Task.detached(priority: .userInitiated) {
            let reader = try await VideoMedia.openFrameSource(source)
            var latencies: [Double] = []
            let clock = ContinuousClock()
            while true {
                let began = clock.now
                guard let frame = try reader.frame() else { break }
                let preview = try VideoStudio.renderPreview(frame.rgba, source: source, recipe: recipe, renderer: renderer, lut: nil)
                guard max(preview.graded.width, preview.graded.height) <= 1280 else {
                    throw ContractError.invalid("Concurrent preview exceeded its proxy limit.")
                }
                trace.advancedPreview()
                let spent = began.duration(to: clock.now).components
                latencies.append(Double(spent.seconds) * 1000 + Double(spent.attoseconds) / 1e15)
            }
            return latencies
        }
        let encoded = try await exporting.value
        let times = try await previewing.value.sorted()
        let expected = source.frameIndex.samples.count
        guard encoded.frameCount == expected, times.count == expected, trace.overlapped else {
            throw ContractError.invalid("Concurrent export or preview lost samples or ran sequentially.")
        }
        let p95 = times[max(0, Int(ceil(0.95 * Double(times.count))) - 1)]
        print("Concurrent output and preview preserved \(expected) frames each; preview processing p95 \(p95) ms")
        print("Wrote \(encoded.outputSHA256) in concurrent interval \(started.duration(to: .now)); output \(final.path)")

        let cancelledURL = root.appendingPathComponent("cancelled.mov")
        let cancelling = Task.detached(priority: .userInitiated) {
            try await VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: renderer, lut: nil,
                                        destination: cancelledURL, options: options, geometry: geometry) { count, _ in
                trace.advancedCancellation(to: count)
            }
        }
        let limit = ContinuousClock.now + .seconds(20)
        while !trace.cancellationStarted, ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(20))
        }
        cancelling.cancel()
        do {
            _ = try await cancelling.value
            throw ContractError.invalid("A cancelled diagnostic export published a result.")
        } catch is CancellationError {
            guard trace.cancellationStarted, !FileManager.default.fileExists(atPath: cancelledURL.path) else {
                throw ContractError.invalid("Cancellation did not leave the output destination unmodified.")
            }
            print("Cancelled in-flight export after frame processing began. No output was published.")
        }
    }
}

private final class FrameOverlap: @unchecked Sendable {
    private let lock = NSLock()
    private var previews = 0
    private var exported = 0
    private var overlap = false
    private var cancellationFrames = 0

    var overlapped: Bool { lock.withLock { overlap } }
    var cancellationStarted: Bool { lock.withLock { cancellationFrames > 0 } }

    func advancedExport(to count: Int) {
        lock.withLock { exported = count }
    }

    func advancedPreview() {
        lock.withLock {
            previews += 1
            if exported > 0 { overlap = true }
        }
    }

    func advancedCancellation(to count: Int) {
        lock.withLock { cancellationFrames = count }
    }
}
#endif
