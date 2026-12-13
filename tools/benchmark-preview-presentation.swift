// Release-only development probe. Use the companion shell script to build and run.
import AppKit
import CoreMedia
import CoreVideo
import Darwin
import Foundation
@preconcurrency import ScreenCaptureKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

private let millisecondsPerTick: Double = {
    var tb = mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return Double(tb.numer) / Double(tb.denom) / 1_000_000
}()

private func elapsed(_ start: UInt64, _ end: UInt64 = mach_absolute_time()) -> Double {
    (Double(end) - Double(start)) * millisecondsPerTick
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw ContractError.invalid(message) }
}

private struct DisplaySample: Sendable {
    let time: UInt64
    let rgb: [Int]
}

// The filter is restricted to the synthetic test window. Keep just the three
// patch codes and WindowServer display timestamp, never the sample buffer.
private final class Observer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var latest: [DisplaySample] = []
    private var failure: String?

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        lock.withLock { failure = error.localizedDescription }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let image = sample.imageBuffer,
              let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                 as? [[SCStreamFrameInfo: Any]], let info = list.first,
              (info[.status] as? NSNumber)?.intValue == SCFrameStatus.complete.rawValue,
              let time = (info[.displayTime] as? NSNumber)?.uint64Value, time > 0,
              CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let pixels = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return }
        let x = CVPixelBufferGetWidth(image) * 44 / 100
        let y = CVPixelBufferGetHeight(image) * 46 / 100
        let pixel = y * CVPixelBufferGetBytesPerRow(image) + 4 * x
        let rgb = [2, 1, 0].map { Int(pixels[pixel + $0]) }
        lock.withLock {
            latest.append(DisplaySample(time: time, rgb: rgb))
            if latest.count > 32 { latest.removeFirst() }
        }
    }

    func wait(after start: UInt64, for expected: [Int]) async throws -> DisplaySample {
        while elapsed(start) < 3_000 {
            let value = try lock.withLock {
                if let failure { throw ContractError.invalid(failure) }
                return latest.first { row in
                    row.time >= start && zip(row.rgb, expected).allSatisfy { abs($0 - $1) <= 2 }
                }
            }
            if let value { return value }
            try await Task.sleep(for: .milliseconds(1))
        }
        let recent = lock.withLock { latest.suffix(4).map { $0.rgb } }
        throw ContractError.invalid("Timed out waiting for \(expected). Recent test-window patch codes \(recent)")
    }
}

@available(macOS 14.4, *)
@MainActor
private func observe(_ panel: NSPanel, with observer: Observer) async throws -> SCStream {
    let owned = try await SCShareableContent.currentProcess
    guard let target = owned.windows.first(where: { $0.windowID == panel.windowNumber }) else {
        throw ContractError.invalid("The test preview is not available to this process.")
    }
    let filter = SCContentFilter(desktopIndependentWindow: target)
    let config = SCStreamConfiguration()
    config.width = 1024
    config.height = 700
    config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
    config.queueDepth = 4
    config.ignoreShadowsSingleWindow = true
    config.includeChildWindows = false
    config.showsCursor = false
    config.capturesAudio = false
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.colorSpaceName = CGColorSpace.sRGB
    let stream = SCStream(filter: filter, configuration: config, delegate: observer)
    try stream.addStreamOutput(observer, type: .screen,
                               sampleHandlerQueue: DispatchQueue(label: "ThemeGrade.PreviewPatch"))
    try await stream.startCapture()
    return stream
}

private func writeChart(_ url: URL) throws {
    // Large centre patch plus gradients at both edges. Gradual exposure steps
    // give disjoint expected code windows without rapidly flashing the viewer.
    let row: [Float] = (0..<3840).flatMap { x -> [Float] in
        if (960..<2880).contains(x) { return [0.55, 0.46, 0.38, 1] }
        let level = Float(x % 960) / 1200
        return [level / 2, level, level, 1]
    }
    let pixels = Array(Array(repeating: row, count: 2160).joined())
    try StillMedia.encode(pixels, width: 3840, height: 2160, preset: .png).write(to: url, options: .withoutOverwriting)
}

private func codes(_ image: CGImage?) throws -> [Int] {
    guard let image, image.width == 1280, image.height == 720, image.bitsPerPixel == 32,
          let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
        throw ContractError.invalid("The 1280 × 720 sRGB proxy is unavailable.")
    }
    return (0...2).map { Int(bytes[image.bytesPerRow * 360 + 640 * 4 + $0]) }
}

private struct Reading: Encodable {
    let eventTicks: UInt64
    let readyTicks: UInt64
    let displayTicks: UInt64
    let imageReadyMS: Double
    let displayedMS: Double
    let exposure: Double
    let expected: [Int]
    let observed: [Int]
}

private struct Series: Encodable {
    let warmup: [Reading]
    let changes: [Reading]
    let mainActorMaxGapMS: Double
    let thermalState: Int
    let progressBefore: String
    let progressAfter: String
}

@MainActor
private func measure(_ studio: Studio, _ video: VideoStudio, observer: Observer, exporting: Bool, out: URL) async throws {
    var last = mach_absolute_time()
    var gap = 0.0
    let beat = Task { @MainActor in
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
            let now = mach_absolute_time()
            gap = max(gap, elapsed(last, now))
            last = now
        }
    }
    defer { beat.cancel() }
    let before = video.status
    var previous = try codes(studio.resultImage)
    var rows: [Reading] = []
    for index in 0..<120 {
        let ev = Double(6 - abs(5 - (index + 3) % 10)) * 0.18 - 0.54
        let start = mach_absolute_time()
        studio.edit { $0.exposureEV = ev }
        await studio.previewTask?.value
        let ready = mach_absolute_time()
        try check(studio.visibleOps.exposureEV == ev && !studio.preparingStillPreview && studio.error == nil,
                  studio.error ?? "Missing grade preview")
        let expected = try codes(studio.resultImage)
        try check(zip(previous, expected).contains { abs($0 - $1) >= 5 }, "Ambiguous consecutive patch codes")
        let frame = try await observer.wait(after: start, for: expected)
        try check(frame.time <= mach_absolute_time(), "Invalid display timestamp")
        try check(!exporting || video.operationJob?.method == "export", "Export ended before the last change. Use a longer input.")
        rows.append(Reading(eventTicks: start, readyTicks: ready, displayTicks: frame.time,
                            imageReadyMS: elapsed(start, ready), displayedMS: elapsed(start, frame.time),
                            exposure: ev, expected: expected, observed: frame.rgb))
        previous = expected
    }
    let series = Series(warmup: Array(rows.prefix(20)), changes: Array(rows.dropFirst(20)),
                        mainActorMaxGapMS: gap, thermalState: ProcessInfo.processInfo.thermalState.rawValue,
                        progressBefore: before, progressAfter: video.status)
    try check(!exporting || before != video.status, "No concurrent export progress")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try encoder.encode(series).write(to: out, options: .withoutOverwriting)
    print(out.lastPathComponent, "heartbeat max gap ms", gap, "export", before, "→", video.status)
    for (name, values) in [("ready", series.changes.map(\.imageReadyMS)), ("displayed", series.changes.map(\.displayedMS))] {
        let sorted = values.sorted()
        print(name, "median/p95/p99/max ms (nearest rank)", [49, 94, 98, 99].map { sorted[$0] })
    }
}

@main
private struct Presentation {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .darkAqua)
        Task { @MainActor in
            do {
                guard #available(macOS 14.4, *) else { throw ContractError.invalid("Requires macOS 14.4.") }
                try await run()
                exit(0)
            } catch {
                FileHandle.standardError.write(Data(("Presentation check failed. " + error.localizedDescription + "\n").utf8))
                exit(1)
            }
        }
        app.run()
    }

    @available(macOS 14.4, *)
    @MainActor static func run() async throws {
        let args = CommandLine.arguments
        try check(args.count == 3, "Supply an output directory and a UHD export input.")
        let root = URL(fileURLWithPath: args[1], isDirectory: true)
        let movie = URL(fileURLWithPath: args[2])
        let chart = root.appending(path: "Source.png")
        try writeChart(chart)
        let capabilities = try await NativeCapabilities.current()
        let studio = Studio(root: root.appending(path: "Library"), persistenceFault: nil,
                            synchronousVerification: false, acquireMetalRenderer: { try ColorRenderer(backend: .metal) })
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        guard let state = studio.coordinator, studio.renderBackendLabel == "Metal" else {
            throw ContractError.invalid(studio.error ?? "Metal is required.")
        }
        video.open(movie)
        await video.operation?.value
        await video.frameTask?.value
        guard let movieID = studio.clip?.id, let input = video.source,
              input.orientedWidth == 3840, input.orientedHeight == 2160, video.issue == nil else {
            throw ContractError.invalid(video.issue ?? "Select a tagged landscape UHD input.")
        }
        let imported = mach_absolute_time()
        await studio.startStillImport(chart)?.value
        await studio.previewTask?.value
        guard let photoID = studio.clip?.id, studio.photo?.width == 3840, studio.error == nil else {
            throw ContractError.invalid(studio.error ?? "Still import failed.")
        }
        print("4K PNG16 import to image-ready ms", elapsed(imported))
        video.synchronizeSelection()
        let cloud = CloudSettingsModel(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let view = Workspace(studio: studio, video: video, showingSettings: .constant(false), showingGuide: .constant(false),
                             capabilities: capabilities, capabilityStatus: "Verified offline", cloud: cloud)
            .frame(width: 1024, height: 700)
            .environment(\.colorScheme, .dark)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1024, height: 700),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: view)
        panel.center()
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(700))
        print("Test window", panel.frame, "scale", panel.backingScaleFactor, "visible", panel.occlusionState.contains(.visible))
        let observer = Observer()
        let stream = try await observe(panel, with: observer)
        do {
            try await measure(studio, video, observer: observer, exporting: false, out: root.appending(path: "idle.json"))
            studio.cancelDraft()
            studio.selectClip(movieID)
            // Let the actual workspace initiate its selection task. Calling the
            // model ourselves would race that task and cancel one of the opens.
            let selected = mach_absolute_time()
            while !video.canExportVideo && video.issue == nil && elapsed(selected) < 10_000 {
                try await Task.sleep(for: .milliseconds(10))
            }
            try check(video.canExportVideo, video.issue ?? "Timed out while reopening the movie.")
            await video.frameTask?.value
            let output = root.appending(path: "Concurrent.mov")
            video.exportVideo(.masterProRes422HQ, to: output)
            guard let export = video.operation, let job = video.operationJob else {
                throw ContractError.invalid(video.issue ?? "Export failed to start.")
            }
            studio.selectClip(photoID)
            await studio.previewTask?.value
            await studio.previewTask?.value
            let resuming = mach_absolute_time()
            while video.operationJob == job && !video.status.hasPrefix("Rendering source frames") && elapsed(resuming) < 10_000 {
                try await Task.sleep(for: .milliseconds(10))
            }
            try check(video.operationJob == job && video.status.hasPrefix("Rendering source frames"),
                      video.issue ?? "No export frames processed yet.")
            try await measure(studio, video, observer: observer, exporting: true, out: root.appending(path: "concurrent.json"))
            try await stream.stopCapture()
            panel.orderOut(nil)
            await export.value
            let result = try await VideoMedia.inspect(output)
            try check(try state.jobState(job) == .succeeded &&
                      result.frameIndex.samples.map(\.pts) == input.frameIndex.samples.map(\.pts) &&
                      result.frameIndex.samples.map(\.duration) == input.frameIndex.samples.map(\.duration) &&
                      result.audio?.channels == input.audio?.channels, "Concurrent export timing or audio mismatch.")
            print("Concurrent master", result.frameIndex.samples.count, "frames", result.sha256, "source", input.sha256)
        } catch {
            try? await stream.stopCapture()
            throw error
        }
    }
}
