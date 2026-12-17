import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct StillPreviewLoadingTests {
    @Test func onlyTheLastSelectionCanPresentOrReportFailure() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appending(path: "Library"), persistenceFault: nil,
                            synchronousVerification: false, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        var clips = [ClipRecord]()
        var files = [URL]()
        for i in 1...3 {
            let file = folder.appending(path: "Image-\(i).png")
            try StillMedia.encode([Float(i) / 4, 0.2, 0.3, 1], width: 1, height: 1, preset: .png).write(to: file)
            studio.importStill(file)
            clips.append(try #require(studio.clip))
            files.append(file)
        }
        let last = try state.asset(id: clips[2].sourceAssetID)
        try FileManager.default.removeItem(at: files[0])
        var selections = [Task<Void, Never>]()
        for clip in clips {
            studio.selectClip(clip.id)
            #expect(studio.preparingStillPreview && studio.resultImage == nil && studio.photo == nil)
            #expect(!studio.canCompareTreatments)
            studio.compareTreatments()
            #expect(studio.comparisonRequest == nil && studio.error == nil)
            selections.append(try #require(studio.previewTask))
        }
        for task in selections { await task.value }
        await studio.previewTask?.value
        #expect(selections[0].isCancelled && selections[1].isCancelled)
        #expect(studio.photo?.sourceDigest == last.sha256 && studio.clip?.id == clips[2].id)
        #expect(studio.resultImage != nil && studio.error == nil && !studio.preparingStillPreview)
        #expect(studio.canCompareTreatments)
        #expect(studio.canReviewStillGrade)
        studio.edit { $0.exposureEV = 0.25 }
        #expect(!studio.canReviewStillGrade)
        studio.commitDraft()
        let saved = try #require(studio.project)
        #expect(!studio.canReviewStillGrade && studio.preparingStillPreview)
        studio.approveWorking()
        studio.rememberWorking()
        #expect(try state.project(id: saved.id).revision == saved.revision)
        #expect(studio.analysis == nil)
        await studio.previewTask?.value
        #expect(studio.canReviewStillGrade)

        // A changed external original must fail even with a good preview already in memory.
        try Data(contentsOf: files[1]).write(to: files[2])
        let target = folder.appending(path: "Stale.png")
        studio.exportStill(.png, to: target)
        let export = try #require(studio.nativeExport)
        await export.task.value
        #expect(try state.jobState(export.ticket) == .failed)
        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect(try state.jobOutput(export.ticket) == nil)
        studio.error = nil
        studio.selectClip(clips[0].id)
        await studio.previewTask?.value
        #expect(studio.error != nil && !studio.preparingStillPreview)
        #expect(studio.photo == nil && studio.resultImage == nil)
    }

    @Test func previewKeepsFullResolutionAndAllowsMainActorWork() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let large = ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LARGE_STILL"] == "1"
        let width = large ? 3840 : 1344, height = large ? 2160 : 756
        let file = folder.appending(path: "Source.png")
        try writeImage(file, width: width, height: height)
        let studio = Studio(root: folder.appending(path: "Library"), persistenceFault: nil,
                            synchronousVerification: false, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(file)
        let clip = try #require(studio.clip)
        let source = try #require(studio.asset)
        let clock = ProcessInfo.processInfo
        for trial in 0..<(large ? 6 : 1) {
            studio.clearClip()
            let start = clock.systemUptime
            studio.selectClip(clip.id)
            let returned = clock.systemUptime
            let read = try #require(studio.previewTask)
            #expect(studio.photo == nil && studio.preparingStillPreview)
            var previous = returned, longestGap = 0.0
            let heartbeat = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(5))
                    let now = clock.systemUptime
                    longestGap = max(longestGap, now - previous)
                    previous = now
                }
            }
            await read.value
            let loaded = clock.systemUptime
            await studio.previewTask?.value
            let displayed = clock.systemUptime
            heartbeat.cancel()
            await heartbeat.value
            #expect(studio.photo?.sourceDigest == source.sha256)
            #expect(studio.photo?.width == width && studio.photo?.height == height)
            #expect(studio.resultImage?.width == 1280 && studio.resultImage?.height == 720)
            #expect(!studio.preparingStillPreview && studio.error == nil)
            if large {
                let times = [returned - start, loaded - start, displayed - start, longestGap]
                print("Still preview trial \(trial) return/load/image-ready/longest-main-actor-gap ms",
                      times.map { Int(($0 * 1000).rounded()) })
            }
        }
        let target = folder.appending(path: "Full.png")
        studio.exportStill(.png, to: target)
        let export = try #require(studio.nativeExport)
        await export.task.value
        let output = try StillMedia.open(target)
        #expect(output.width == width && output.height == height)
        #expect(output.rgba == studio.photo?.rgba)
    }

    @Test func everyPixelIsReadOnlyForFullSizeAndTheNextPhotoIsReadBeforeItIsOpened() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appending(path: "Library"), persistenceFault: nil,
                            synchronousVerification: false, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        for (index, width) in [1500, 1510, 1520].enumerated() {
            let file = folder.appending(path: "\(index).png")
            try writeImage(file, width: width, height: 900)
            studio.importStill(file)
        }
        studio.selectClip(studio.clips[0].id)
        await studio.previewTask?.value
        await studio.previewTask?.value
        #expect(studio.fullPixels == nil && studio.preview?.width == 1280 && studio.resultImage?.width == 1280)

        studio.showPixels(true)
        #expect(studio.resultImage?.width == 1280 && studio.preparingStillPreview)
        await studio.previewTask?.value
        #expect(studio.fullPixels?.width == 1500 && studio.resultImage?.width == 1500 && !studio.preparingStillPreview)
        studio.edit { $0.exposureEV = 0.5 }
        await studio.previewTask?.value
        #expect(studio.resultImage?.width == 1500 && studio.error == nil)
        studio.cancelDraft()
        studio.showPixels(false)
        await studio.previewTask?.value
        #expect(studio.fullPixels == nil && studio.resultImage?.width == 1280)

        // The next photo is ready, and a file that has changed since is still refused.
        await studio.neighbourTask?.value
        let next = try #require(studio.mediaLibrary[studio.clips[1].sourceAssetID])
        try Data("changed".utf8).write(to: folder.appending(path: next.name))
        studio.selectClip(studio.clips[1].id)
        await studio.previewTask?.value
        #expect(studio.error != nil && studio.preview == nil && studio.resultImage == nil)
    }

    @Test func firstImportReusesVerifiedPreviewAndRejectsCancelledOrStaleWork() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appending(path: "Library"), persistenceFault: nil,
                            synchronousVerification: false, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let file = folder.appending(path: "Import.png")
        try writeImage(file, width: 257, height: 120)
        let state = try #require(studio.coordinator)
        let cancelled = try #require(studio.startStillImport(file))
        studio.cancelImport()
        await cancelled.value
        #expect(studio.project == nil && studio.importing == nil)
        #expect(try state.projects().isEmpty)
        let first = try #require(studio.startStillImport(file))
        #expect(studio.photo == nil && studio.importing != nil)
        await first.value
        await studio.previewTask?.value
        #expect(studio.photo?.sourceDigest == studio.asset?.sha256 && studio.resultImage?.width == 257)
        #expect(studio.error == nil && studio.importing == nil)
        let owner = try #require(studio.project)
        let other = try #require(studio.startStillImport(file, asReference: true))
        studio.createProject("Switch")
        await other.value
        #expect(try state.referenceSelection(projectID: owner.id).isEmpty)
        #expect(studio.clips.isEmpty && studio.selectedReferences.isEmpty)
        let stale = try #require(studio.startStillImport(file, expectedDigest: String(repeating: "0", count: 64)))
        await stale.value
        #expect(studio.error?.contains("changed") == true && studio.clips.isEmpty)
    }

    @Test func profileDeclarationIsBoundToExactBytesAndReferenceIntent() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let file = folder.appending(path: "Untagged.jpg")
        // Strip EXIF and ICC, keeping the encoded frame and scan unchanged.
        let tagged = try StillMedia.encode([0.23, 0.4, 0.2, 1], width: 1, height: 1, preset: .jpeg)
        var bytes = tagged
        for key in ["ICC_PROFILE", "Exif"] {
            guard let marker = bytes.range(of: Data(key.utf8)) else { continue }
            let start = marker.lowerBound - 4
            let length = Int(bytes[start + 2]) * 256 + Int(bytes[start + 3])
            bytes.removeSubrange(start..<(start + length + 2))
        }
        try bytes.write(to: file)
        studio.createProject("Compare")
        await studio.startStillImport(file, asReference: true, appendReference: true)?.value
        let request = try #require(studio.profileRequest)
        #expect(request.appendReference && request.reference)
        #expect(request.digest == ContentDigest.sha256(bytes))
        try tagged.write(to: file)
        studio.confirmSRGB()
        await studio.importing?.value
        #expect(studio.error?.contains("changed") == true && studio.primaryReference == nil)
        studio.error = nil
        try bytes.write(to: file)
        await studio.startStillImport(file, asReference: true, appendReference: true)?.value
        studio.confirmSRGB()
        await studio.importing?.value
        #expect(studio.error == nil && studio.primaryReference != nil && studio.clips.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LARGE_STILL"] == "1",
                   "Speed test. Set THEMEGRADE_TEST_LARGE_STILL to 1."))
    func measureImportAndWarmRedraws() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "New.png")
        try writeImage(file, width: 3840, height: 2160)
        let studio = Studio(root: folder.appending(path: "Library"), persistenceFault: nil,
                            synchronousVerification: false, acquireMetalRenderer: { try ColorRenderer(backend: .metal) })
        let clock = ProcessInfo.processInfo
        let start = clock.systemUptime
        let work = try #require(studio.startStillImport(file))
        let returned = clock.systemUptime
        var last = returned, maxGap = 0.0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                let now = clock.systemUptime
                maxGap = max(maxGap, now - last)
                last = now
            }
        }
        await work.value
        let admitted = clock.systemUptime
        await studio.previewTask?.value
        let ready = clock.systemUptime
        heartbeat.cancel()
        await heartbeat.value
        #expect(studio.photo?.width == 3840 && studio.resultImage?.width == 1280)
        print("Import return/admission/image-ready/max-main-actor-gap ms",
              [returned - start, admitted - start, ready - start, maxGap].map { ($0 * 1000).rounded() })
        var times = [Double]()
        for index in 0..<110 {
            let begin = clock.systemUptime
            studio.edit { $0.exposureEV = Double(index % 21 - 10) / 10 }
            await studio.previewTask?.value
            let elapsed = (clock.systemUptime - begin) * 1000
            #expect(studio.resultImage != nil && studio.error == nil && !studio.preparingStillPreview)
            if index >= 10 { times.append(elapsed) }
        }
        times.sort()
        print("Warm 100 image-ready ms median/p95/p99/max (nearest rank)", studio.renderBackendLabel,
              [times[49], times[94], times[98], times[99]])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_LARGE_STILL"] == "1",
                   "Speed test. Set THEMEGRADE_TEST_LARGE_STILL to 1."))
    func measureOpeningAndMemoryWithFortyPhotos() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = try StillMedia.open(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../Sample/sample-photo.jpg").standardizedFileURL)
        // 4,000 × 3,000, with the sample's own detail.
        var rgba = [Float](repeating: 1, count: 4000 * 3000 * 4)
        for i in 0..<(4000 * 3000) {
            let x = i % 4000 % sample.width, y = i / 4000 % sample.height
            for c in 0..<3 { rgba[4 * i + c] = sample.rgba[4 * (y * sample.width + x) + c] }
        }
        var files = [URL]()
        for index in 0..<40 {
            rgba[0] = Float(index) / 40
            files.append(folder.appending(path: "Photo \(index).jpg"))
            let quality = 0.95 - Double(index) / 400
            try StillMedia.encode(rgba, width: 4000, height: 3000, preset: .jpeg, quality: quality).write(to: files[index])
        }
        rgba = []
        let studio = Studio(root: folder.appending(path: "Library"), persistenceFault: nil,
                            synchronousVerification: false, acquireMetalRenderer: { try ColorRenderer(backend: .metal) })
        let clock = ContinuousClock()
        func seconds(_ work: () async -> Void) async -> Double { let start = clock.now; await work(); return (clock.now - start) / .seconds(1) }
        func opened() async { while studio.preparingStillPreview { await studio.previewTask?.value } }
        print("Before the import, memory MB", Self.footprint())
        let importing = await seconds {
            studio.importStills(files)
            while studio.isImporting { try? await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(studio.clips.count == 40 && studio.error == nil)
        print("Import of 40 photos, s", importing, "memory MB", Self.footprint())
        var cold = [Double](), next = [Double]()
        for index in stride(from: 20, to: 2, by: -4) {
            cold.append(await seconds { studio.selectClip(studio.clips[index].id); await opened() })
            await studio.neighbourTask?.value
            next.append(await seconds { studio.selectClip(studio.clips[index - 1].id); await opened() })
            await studio.neighbourTask?.value
        }
        #expect(studio.resultImage?.width == 1280 && studio.error == nil)
        print("Open, s", cold.sorted(), "next, s", next.sorted(), "memory MB", Self.footprint())
    }

    /// What Activity Monitor calls Memory.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        } }
        return Int(info.phys_footprint / 1_000_000)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func writeImage(_ url: URL, width: Int, height: Int) throws {
        var rgba = [Float](repeating: 1, count: width * height * 4)
        for pixel in 0..<(width * height) {
            let x = pixel % width, y = pixel / width
            rgba[pixel * 4] = Float(x % 256) / 255
            rgba[pixel * 4 + 1] = Float(y % 256) / 255
            rgba[pixel * 4 + 2] = Float((x + y) % 256) / 255
        }
        try StillMedia.encode(rgba, width: width, height: height, preset: .png).write(to: url)
    }
}
