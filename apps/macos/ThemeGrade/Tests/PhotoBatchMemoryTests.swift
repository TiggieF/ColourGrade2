import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers
@testable import ThemeGrade

/// N6-T05: memory stays bounded while a batch grades and exports many large photos.
/// Heavy, so it runs only when asked: `THEMEGRADE_N6_MEMORY_PHOTOS=20 swift test --filter PhotoBatchMemoryTests`.
@MainActor
struct PhotoBatchMemoryTests {
    nonisolated static let count = Int(ProcessInfo.processInfo.environment["THEMEGRADE_N6_MEMORY_PHOTOS"] ?? "") ?? 0
    /// The ceiling agreed on 14 December 2026 for 24-megapixel photos: 2.5 GB of process footprint.
    nonisolated static let ceiling: UInt64 = 2_560 * 1_048_576

    /// Samples the process footprint on a background queue and keeps the highest value since the last reset.
    private final class Sampler: @unchecked Sendable {
        private let lock = NSLock()
        private var highest: UInt64 = 0
        private let timer: DispatchSourceTimer

        init() {
            timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "n6.memory"))
            timer.schedule(deadline: .now(), repeating: .milliseconds(10))
            timer.setEventHandler { [weak self] in self?.sample() }
            timer.resume()
        }

        deinit { timer.cancel() }

        static func footprint() -> UInt64 {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return result == KERN_SUCCESS ? info.phys_footprint : 0
        }

        func sample() {
            let value = Self.footprint()
            lock.withLock { highest = max(highest, value) }
        }

        /// The highest footprint since the last call.
        func take() -> UInt64 {
            sample()
            return lock.withLock {
                defer { highest = Self.footprint() }
                return highest
            }
        }
    }

    private static func megabytes(_ bytes: UInt64) -> Int { Int(bytes / 1_048_576) }

    /// A 24-megapixel sRGB JPEG with smooth gradients and a per-photo tint.
    private static func largePhoto(_ index: Int, in root: URL, name: String? = nil) throws -> URL {
        let (width, height) = (6000, 4000)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let tint = CGFloat(index % 7) / 7
        let colors = [CGColor(srgbRed: 0.1, green: 0.2 + 0.5 * tint, blue: 0.6, alpha: 1),
                      CGColor(srgbRed: 0.9, green: 0.7, blue: 0.2 + 0.6 * tint, alpha: 1)] as CFArray
        let gradient = try #require(CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        context.setFillColor(CGColor(srgbRed: tint, green: 0.4, blue: 1 - tint, alpha: 0.6))
        context.fillEllipse(in: CGRect(x: 800 + index * 40, y: 600, width: 2400, height: 1800))
        let image = try #require(context.makeImage())
        let url = root.appending(path: (name ?? "Large \(index)") + ".jpg")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    @Test(.enabled(if: count > 0, "Set THEMEGRADE_N6_MEMORY_PHOTOS to run the large-photo memory check"))
    func batchMemoryDoesNotGrowWithThePhotoCount() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = ContinuousClock()
        let started = clock.now
        // The app's default renderer: Metal, with the CPU only as a fallback.
        let studio = Studio(root: root.appending(path: "Library"))
        for index in 0..<Self.count {
            try autoreleasepool {
                let url = try Self.largePhoto(index, in: root)
                studio.importStill(url)
                try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            }
        }
        studio.importStill(try Self.largePhoto(5, in: root, name: "Reference"), asReference: true)
        try #require(studio.primaryReference != nil, Comment(rawValue: studio.error ?? ""))
        let imported = clock.now
        let all = Set(studio.clips.map(\.id))
        studio.selectClip(studio.clips[0].id)
        studio.edit { $0.exposureEV = 0.3; $0.contrast = 1.1; $0.saturation = 1.05 }
        studio.commitDraft(label: "Look")
        let sampler = Sampler()
        let idle = Sampler.footprint()
        _ = sampler.take()

        // One photo exported alone is the yardstick.
        let single = root.appending(path: "Single", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: single, withIntermediateDirectories: true)
        studio.exportStill(.png, to: single.appending(path: "alone.png"))
        await studio.nativeExport?.task.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let singlePeak = sampler.take()
        try FileManager.default.removeItem(at: single)

        let graded = try #require(studio.applyToPhotos(all, mode: .sameGrade))
        await graded.finished()
        let gradePeak = sampler.take()

        let folder = root.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var perPhoto: [Int] = []
        weak var running: PhotoBatch?
        let exportStart = clock.now
        let exported = try #require(studio.exportPhotos(all, to: folder, format: .png) { number, _ in
            perPhoto.append(Self.megabytes(sampler.take()))
            // Keep disk use bounded: the previous file has its receipt, so it can go.
            if number > 1, let previous = running?.items[number - 2].output { try? FileManager.default.removeItem(at: previous) }
        })
        running = exported
        await exported.finished()
        // Each sample in the hook covers one photo's render; the last call covers the final publication.
        let exportPeak = max(sampler.take(), UInt64(perPhoto.max() ?? 0) * 1_048_576)
        let exportTime = clock.now - exportStart

        let matched = try #require(studio.applyToPhotos(all, mode: .matchReference) { _, _, _ in
            try .object(["candidate_ops": CanonicalJSON.value(OpsV1(contrast: 1.05))])
        }, Comment(rawValue: studio.error ?? ""))
        await matched.finished()
        let matchPeak = sampler.take()
        let after = Sampler.footprint()

        // Photos are processed one at a time, so the peak must not climb with the number of photos done.
        let growth = (perPhoto.max() ?? 0) - (perPhoto.first ?? 0)
        let peak = max(singlePeak, gradePeak, exportPeak, matchPeak)
        let report = """
        N6-T05 photos=\(Self.count) size=6000x4000 renderer=\(studio.renderBackendLabel)
        N6-T05 import=\(imported - started) export=\(exportTime)
        N6-T05 idle_footprint_mb=\(Self.megabytes(idle)) after_mb=\(Self.megabytes(after))
        N6-T05 single_export_peak_mb=\(Self.megabytes(singlePeak))
        N6-T05 same_grade_peak_mb=\(Self.megabytes(gradePeak))
        N6-T05 batch_export_peak_mb=\(Self.megabytes(exportPeak)) per_photo_growth_mb=\(growth) per_photo_mb=\(perPhoto)
        N6-T05 match_each_peak_mb=\(Self.megabytes(matchPeak))
        N6-T05 overall_peak_mb=\(Self.megabytes(peak)) ceiling_mb=\(Self.megabytes(Self.ceiling))
        N6-T05 done grade=\(graded.doneCount) export=\(exported.doneCount) match=\(matched.doneCount)
        N6-T05 failures=\([graded, exported, matched].flatMap(\.items).compactMap { if case .failed(let why) = $0.status { "\($0.name): \(why)" } else { nil } })
        """
        print(report)
        if let path = ProcessInfo.processInfo.environment["THEMEGRADE_N6_MEMORY_REPORT"] {
            try Data(report.utf8).write(to: URL(fileURLWithPath: path))
        }
        #expect(graded.doneCount == Self.count - 1 && exported.doneCount == Self.count && matched.doneCount == Self.count)
        #expect(growth <= 256)
        #expect(exportPeak <= singlePeak + 1_073_741_824 && matchPeak <= singlePeak + 1_073_741_824)
        #expect(peak <= Self.ceiling, "Peak footprint \(Self.megabytes(peak)) MB is above the agreed \(Self.megabytes(Self.ceiling)) MB")
    }
}
