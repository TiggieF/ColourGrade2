import CoreGraphics
import Foundation
import Testing
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

struct ColourWorkspaceTests {
    @Test func sRGBReadoutUsesTopLeftRectangleAndOpaqueSamplesOnly() throws {
        let data = Data([255, 0, 0, 255, 0, 0, 0, 0, 0, 0, 255, 255, 0, 255, 0, 255])
        let provider = try #require(CGDataProvider(data: data as CFData))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try #require(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 8, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let scope = try #require(ColourScope.read(image))
        #expect(scope.count == 3 && scope.mean.hex == "#555555")
        #expect(scope.rgb.allSatisfy { $0[0] == 2 && $0[127] == 1 && $0.reduce(0, +) == 3 })
        #expect(scope.bands.compactMap { $0?.hex } == ["#0000FF", "#FF0000", "#00FF00"])
        let top = StillReferenceRectangle(0, 0, 1_000_000, 500_000)
        #expect(ColourScope.read(image, region: top)?.mean.hex == "#FF0000")
        #expect(ColourScope.read(image, region: .init(500_000, 0, 1_000_000, 500_000)) == nil)
        #expect(ColourScope.read(image, region: .init(0, 0, 0, 500_000)) == nil)
    }

    @Test func brandTargetIsSixHexDigitsAndOffsetsUseResultMinusTarget() throws {
        let target = try #require(PreviewColour(hex: "  #01Ffaa  "))
        #expect(target.hex == "#01FFAA")
        #expect(PreviewColour(hex: "01ffaa") == target)
        #expect(PreviewColour(4, 252, 170).offset(from: target) == "R+3  G-3  B+0")
        for invalid in ["", "#fff", "##aaaaaa", "12345678", "-00010", "qqffff"] {
            #expect(PreviewColour(hex: invalid) == nil)
        }
    }

    @MainActor @Test func namedLocksPersistAndHoldSavedAppearanceWhenGradeChanges() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = folder.appendingPathComponent("Library")
        var studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try fixture("Colours", in: folder))
        let before = try #require(studio.resultImage)
        let areas = [StillReferenceRectangle(0, 0, 250_000, 1_000_000),
                     StillReferenceRectangle(250_000, 0, 500_000, 1_000_000),
                     StillReferenceRectangle(500_000, 0, 750_000, 1_000_000)]
        let interior = StillReferenceRectangle(50_000, 100_000, 200_000, 900_000)
        let outside = StillReferenceRectangle(800_000, 100_000, 980_000, 900_000)
        #expect(studio.canProtectStill)
        studio.toggleBypass()
        #expect(!studio.canProtectStill)
        studio.toggleBypass()
        for (area, subject) in zip(areas, ProtectionSubject.allCases) {
            try studio.protectStillRegion(area, subject: subject)
        }
        studio.edit { $0.exposureEV = 1 }
        #expect(!studio.canProtectStill)
        studio.commitDraft()
        #expect(studio.error == nil)
        let recorded = studio.protectionLabels
        #expect(Set(recorded.values) == Set(ProtectionSubject.allCases.map(\.rawValue)))
        studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(studio.protectionLabels == recorded)
        let result = try #require(studio.resultImage)
        let baseline = try #require(ColourScope.read(before, region: interior))
        #expect(ColourScope.read(result, region: interior)?.mean == baseline.mean)
        #expect(ColourScope.read(result, region: outside)?.mean != baseline.mean)
        let output = folder.appendingPathComponent("Protected.png")
        studio.exportStill(.png, to: output)
        await studio.nativeExport?.task.value
        let decoded = try StillMedia.open(Data(contentsOf: output))
        let pixels = try StillMedia.displayImage(decoded.rgba, width: decoded.width, height: decoded.height)
        #expect(ColourScope.read(pixels, region: interior)?.mean == baseline.mean)
        #expect(ColourScope.read(pixels, region: outside)?.mean == ColourScope.read(result, region: outside)?.mean)
        let first = try #require(studio.recipe?.appearanceLocks.first)
        try studio.removeStillProtection(first.id)
        #expect(studio.protectionLabels[first.id] == nil && studio.protectionLabels.count == 2)
    }

    @MainActor @Test func missingStillDoesNotHideItsProjectReferenceDuringRelink() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appendingPathComponent("Library"),
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let source = try fixture("Original", in: folder)
        studio.importStill(source)
        studio.strength = 0.65
        studio.facets = [.palette, .saturation]
        studio.importStill(try fixture("Look", in: folder, red: 0.26), asReference: true)
        let reference = try #require(studio.primaryReference)
        let project = try #require(studio.project)
        let replacement = folder.appendingPathComponent("Relocated.png")
        try FileManager.default.copyItem(at: source, to: replacement)
        try FileManager.default.removeItem(at: source)
        studio.selectProject(project.id)
        try #require(studio.photo == nil && studio.error != nil)
        #expect(studio.primaryReference?.id == reference.id && studio.referenceImage != nil)
        let task = try #require(studio.relink(to: replacement))
        await task.value
        #expect(studio.error == nil && studio.resultImage != nil)
        #expect(studio.primaryReference?.id == reference.id && studio.referenceImage != nil)
        #expect(studio.facets == [.palette, .saturation] && studio.strength == 0.65)
    }

    @MainActor @Test func changingClipOrProjectKeepsExportAndExplicitCancelStillWorks() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appendingPathComponent("Library"),
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        studio.importStill(try fixture("First", in: folder))
        let project = try #require(studio.project)
        let first = try #require(studio.clip)
        studio.importStill(try fixture("Second", in: folder, red: 0.24))
        let second = try #require(studio.clip)
        #expect(first.id != second.id)
        var control: Data?
        for step in 0...3 {
            studio.selectProject(project.id)
            studio.selectClip(second.id)
            let destination = folder.appendingPathComponent("Copy-\(step).png")
            studio.exportStill(.png, to: destination)
            let job = try #require(studio.nativeExport?.ticket)
            let operation = try #require(studio.nativeExport?.task)
            if step == 1 { studio.selectClip(first.id) }
            if step == 2 { studio.createProject("Other") }
            if step == 3 { studio.cancelExport() }
            await operation.value
            if step == 3 {
                #expect(try state.jobState(job) == .cancelled)
                #expect(studio.error == nil && studio.status == "Export cancelled")
                #expect(!FileManager.default.fileExists(atPath: destination.path))
            } else {
                #expect(try state.jobState(job) == .succeeded)
                let bytes = try Data(contentsOf: destination)
                if let control { #expect(bytes == control) } else { control = bytes }
            }
        }
    }

    @MainActor @Test func cancellingAnalysisDuringExportDoesNotCancelPublication() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appendingPathComponent("Library"),
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        studio.importStill(try fixture("Original", in: folder))
        let target = folder.appendingPathComponent("Saved.png")
        studio.exportStill(.png, to: target)
        let ticket = try #require(studio.nativeExport?.ticket)
        let export = try #require(studio.nativeExport?.task)
        studio.launchWorker(method: "analysis.probe", scope: try studio.refreshScope(), payload: .object([:]),
                            inputs: [], status: "Analysing", run: { _, _, _ in .object([:]) }) { _, _, _ in
            Issue.record("Cancelled analysis reached the current selection.")
        }
        let analysis = try #require(studio.analysis?.ticket)
        let work = try #require(studio.analysis?.task)
        studio.cancelAnalysis()
        await work.value
        await export.value
        #expect(try state.jobState(analysis) == .cancelled)
        #expect(try state.jobState(ticket) == .succeeded)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @MainActor @Test func cancellingLUTExportLeavesAnalysisRunning() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appendingPathComponent("Library"),
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        studio.importStill(try fixture("Original", in: folder))
        var delivered = false
        studio.launchWorker(method: "analysis.probe", scope: try studio.refreshScope(), payload: .object([:]),
                            inputs: [], status: "Analysing", run: { _, _, _ in .object([:]) }) { _, _, _ in
            delivered = true
        }
        let work = try #require(studio.analysis)
        let target = folder.appendingPathComponent("Cancelled LUT")
        studio.exportLUT(to: target)
        let export = try #require(studio.nativeExport)
        studio.cancelExport()
        await export.task.value
        await work.task.value
        #expect(delivered)
        #expect(try state.jobState(work.ticket) == .succeeded)
        #expect(try state.jobState(export.ticket) == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect(studio.nativeExport == nil && studio.analysis == nil)
    }

    @MainActor @Test func videoTransportRetainsExposureAndSaturationUntilExplicitDiscard() async throws {
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                  subdirectory: "Fixtures"))
        let studio = Studio(root: folder, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(clip)
        await video.operation?.value
        await video.frameTask?.value
        let transport = VideoWorkspaceTransport(video: video, drawing: VideoMaskEditor())
        let grade = try #require(video.clip?.workingGradeID)
        video.previewDraft(exposure: 1, saturation: 0.4)
        await video.frameTask?.value
        #expect(transport.canNavigate && !transport.canToggleMasks && transport.drawingNotice != nil)
        #expect(!video.canExportVideo)
        transport.seek(1)
        await video.frameTask?.value
        #expect(video.sample == 1 && video.exposure == 1 && video.saturation == 0.4)
        transport.seek(0)
        await video.frameTask?.value
        #expect(video.sample == 0 && video.exposure == 1 && video.saturation == 0.4)
        transport.play()
        await video.playTask?.value
        #expect(!video.playing && video.sample > 0 && video.exposure == 1 && video.saturation == 0.4)
        #expect(video.clip?.workingGradeID == grade)
        video.discardControlDraft()
        await video.frameTask?.value
        #expect(transport.canNavigate && !video.hasDraftControls)
        transport.seek(1)
        await video.frameTask?.value
        #expect(video.sample == 1 && video.clip?.workingGradeID == grade)
    }

    private func makeRoot() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func fixture(_ name: String, in root: URL, red: Float = 0.12) throws -> URL {
        let url = root.appendingPathComponent(name + ".png")
        let pixel: [Float] = [red, 0.21, 0.34, 1]
        let rgba = Array(repeating: pixel, count: 128 * 96).flatMap { $0 }
        try StillMedia.encode(rgba, width: 128, height: 96, preset: .png).write(to: url)
        return url
    }
}
