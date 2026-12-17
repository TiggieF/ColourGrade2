import AppKit
import AVFoundation
import Foundation
import SwiftUI
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N28: a clip's original colours are restored when it opens, on screen, in the list and in an export.
@MainActor
struct VideoColorWorkflowTests {
    private static let width = 128, height = 96

    /// A scene in linear light: grey steps in the top half and everyday colours in the bottom half.
    private static func scene(_ x: Int, _ y: Int) -> (Double, Double, Double) {
        let column = x / 16
        if y < height / 2 {
            let light = [0.02, 0.05, 0.1, 0.18, 0.3, 0.45, 0.65, 0.9][column]
            return (light, light, light)
        }
        return [(0.4, 0.2, 0.15), (0.15, 0.3, 0.1), (0.1, 0.2, 0.45), (0.35, 0.3, 0.1),
                (0.3, 0.1, 0.25), (0.5, 0.4, 0.3), (0.1, 0.3, 0.3), (0.25, 0.25, 0.2)][column]
    }

    private static func sLog3(_ x: Double) -> Double {
        x >= 0.01125 ? (420 + 261.5 * log10((x + 0.01) / 0.19)) / 1023 : (x * (171.2102946929 - 95) / 0.01125 + 95) / 1023
    }

    /// Rec.709 light as S-Gamut3.Cine light, worked out apart from the app from Sony’s published primaries.
    private static let toCine = [[0.6457, 0.2591, 0.0952], [0.0875, 0.7597, 0.1528], [0.0370, 0.1293, 0.8338]]

    /// Films the scene as S-Log3 and labels the file as ordinary video, as Sony cameras do.
    private func filmed(_ url: URL, notes: Bool) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422HQ, AVVideoWidthKey: Self.width, AVVideoHeightKey: Self.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        ])
        input.mediaTimeScale = 25
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var signal: [Float] = []
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                let light = Self.scene(x, y)
                let filmed = Self.toCine.map { $0[0] * light.0 + $0[1] * light.1 + $0[2] * light.2 }
                // The camera's number in the file, as the 0 to 1 signal of a video-range file.
                for channel in filmed { signal.append(Float((Self.sLog3(channel) * 1023 - 64) / 876)) }
                signal.append(1)
            }
        }
        // The packer takes light and adds the normal video curve, so take that off first.
        let light = signal.enumerated().map { $0 % 4 == 3 ? 1 : powf(max(0, $1), 2.4) }
        let geometry = try VideoOutputGeometry(sourceWidth: Self.width, sourceHeight: Self.height, review: false)
        let frame = try VideoOutputPixels.pack(light, sourceWidth: Self.width, sourceHeight: Self.height, geometry: geometry,
                                               format: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)
        for index in 0..<6 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            #expect(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 25)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 6, timescale: 25))
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        try #require(writer.status == .completed)
        guard notes else { return }
        let text = Data(#"<Item name="CaptureGammaEquation" value="s-log3-cine"/><Item name="CaptureColorPrimaries" value="s-gamut3-cine"/>"#.utf8)
        let file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
        try file.write(contentsOf: withUnsafeBytes(of: UInt32(text.count + 8).bigEndian, Data.init(_:)) + Data("meta".utf8) + text)
        try file.close()
    }

    private func studio(_ root: URL) -> Studio {
        Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func bytes(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    /// The middle pixel of a patch. `row` 0 is grey, 1 is colour.
    private func patch(_ pixels: [UInt8], _ column: Int, _ row: Int) -> [Int] {
        let start = ((row * Self.height / 2 + Self.height / 4) * Self.width + column * 16 + 8) * 4
        return (0..<3).map { Int(pixels[start + $0]) }
    }

    @Test func aRecognisedClipOpensWithItsColoursRestoredAndExportsTheSame() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Camera.mov")
        try filmed(file, notes: true)
        let studio = studio(root)
        let video = VideoStudio(studio: studio)
        video.open(file)
        await video.settle()
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(studio.asset?.colorFormat == "s-log3-s-gamut3-cine" && studio.asset?.hasChosenColorFormat == false)
        #expect(video.status.hasPrefix("Recognised Sony S-Log3"), Comment(rawValue: video.status))
        #expect(video.footageNotice == nil)

        // Greys are grey again and an 18% card is at normal video level; colours keep their order.
        let shown = try bytes(try #require(video.image))
        for column in 0..<8 {
            let grey = patch(shown, column, 0)
            #expect(grey.max()! - grey.min()! <= 2, "grey \(column) is \(grey)")
        }
        let card = VideoColorConversion(.sLog3Cine, fullRange: false)([Float((Self.sLog3(0.18) * 1023 - 64) / 876)] + [Float](repeating: 0.4, count: 2) + [1])[0]
        #expect(abs(Double(card) - (1.099 * pow(0.18, 0.45) - 0.099)) < 0.01)
        let red = patch(shown, 0, 1), green = patch(shown, 1, 1), blue = patch(shown, 2, 1)
        #expect(red[0] > red[1] + 30 && green[1] > green[0] + 20 && blue[2] > blue[0] + 40)

        // The picture in the media list shows the same colours as the viewer.
        let library = Studio.SourceLibrary(try #require(studio.coordinator)), record = try #require(studio.asset)
        let thumbnail = try await library.videoThumbnail(record, maxPixelSize: Self.width)
        let listed = try bytes(try #require(thumbnail))
        for column in 0..<8 {
            for row in 0..<2 {
                #expect(zip(patch(listed, column, row), patch(shown, column, row)).allSatisfy { abs($0 - $1) <= 2 })
            }
        }

        // The export is ordinary video with the same colours, and it isn't converted a second time when it is opened.
        let output = root.appending(path: "Master.mov")
        video.exportVideo(.masterProRes422HQ, to: output)
        await video.settle()
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        video.open(output)
        await video.settle()
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(studio.asset?.name == "Master.mov" && studio.asset?.colorFormat == "rec709")
        let exported = try bytes(try #require(video.image))
        for column in 0..<8 {
            for row in 0..<2 {
                let difference = zip(patch(exported, column, row), patch(shown, column, row)).map { abs($0 - $1) }
                #expect(difference.allSatisfy { $0 <= 1 }, "patch \(column),\(row) differs by \(difference)")
            }
        }
        video.close()
    }

    /// Draws the notice, the compare sheet and the menu. COLOUR_FORMAT_RENDER_DIR keeps the pictures, and
    /// COLOUR_FORMAT_CLIP draws them with another flat clip.
    @Test func theNoticeAndTheCompareSheetDraw() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let environment = ProcessInfo.processInfo.environment
        var file = root.appending(path: "Unnamed.mov")
        if let clip = environment["COLOUR_FORMAT_CLIP"] { file = URL(fileURLWithPath: clip) } else { try filmed(file, notes: false) }
        func draw(_ view: some View, _ name: String, _ size: CGSize) async throws {
            let host = NSHostingView(rootView: view.environment(WorkspaceUI()))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            // The pictures take a moment, which only matters when someone will look at them.
            for _ in 0..<(environment["COLOUR_FORMAT_RENDER_DIR"] == nil ? 10 : 160) { try await Task.sleep(for: .milliseconds(50)); host.layoutSubtreeIfNeeded() }
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            if let folder = environment["COLOUR_FORMAT_RENDER_DIR"] {
                let png = try #require(image.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
            }
            window.contentView = nil
            window.close()
        }
        let studio = studio(root)
        let video = VideoStudio(studio: studio)
        video.open(file)
        await video.settle()
        await video.footageCheck?.value
        try #require(video.footageNotice == .unknown)
        try await draw(UngradedFootageNotice(video: video).background(Desk.panel), "notice", CGSize(width: 360, height: 130))
        let comparison = try #require(FormatComparison(video))
        try await draw(FormatComparisonSheet(comparison: comparison, video: video), "compare", CGSize(width: 760, height: 660))
        video.setColorFormat(.sLog3Cine)
        await video.settle()
        try await draw(OriginalColourControls(video: video).padding(16).frame(width: 340).background(Desk.panel), "menu", CGSize(width: 340, height: 150))
        video.close()
    }

    @Test func flatFootageOpenedWhileMemoryIsShortIsCheckedLater() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Unnamed.mov")
        try filmed(file, notes: false)
        let video = VideoStudio(studio: studio(root))
        defer { video.close() }
        video.updatePreviewMemoryPressure(true)
        video.open(file)
        await video.settle()
        await video.footageCheck?.value
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(video.footageNotice == nil, "Nothing extra is read while memory is short")
        video.updatePreviewMemoryPressure(false)
        await video.settle()
        await video.footageCheck?.value
        #expect(video.footageNotice == .unknown)
    }

    @Test func flatFootageOnlyGetsASuggestionAndAChoiceKeepsTheGrade() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Unnamed.mov")
        try filmed(file, notes: false)
        let studio = studio(root)
        let video = VideoStudio(studio: studio)
        video.open(file)
        await video.settle()
        await video.footageCheck?.value
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(studio.asset?.colorFormat == "rec709", "Nothing is converted without being asked")
        #expect(video.footageNotice == .unknown)
        let flat = try bytes(try #require(video.image))
        let grade = try #require(studio.clip?.workingGradeID)

        // The comparison shows what each choice would look like.
        let comparison = try #require(FormatComparison(video))
        #expect(comparison.likely.first == .rec709 && comparison.likely.contains(.sLog3Cine))
        #expect(Set(comparison.likely + comparison.others).count == VideoColorFormat.allCases.count)
        let preview = await comparison.picture(of: try await comparison.readFrame(), as: .sLog3Cine)
        let offered = try bytes(try #require(preview))

        video.setColorFormat(.sLog3Cine)
        await video.settle()
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(studio.asset?.colorFormat == "s-log3-s-gamut3-cine" && video.footageNotice == nil)
        #expect(studio.clip?.workingGradeID == grade)
        let restored = try bytes(try #require(video.image))
        #expect(patch(restored, 0, 0)[0] < patch(flat, 0, 0)[0] - 20, "Shadows are dark again")
        for column in 0..<8 { #expect(abs(patch(offered, column, 0)[0] - patch(restored, column, 0)[0]) <= 2) }

        // Reopening the library keeps the choice. A clip can go back to how it was.
        let reopened = self.studio(root)
        reopened.selectProject(try #require(studio.project?.id))
        let again = VideoStudio(studio: reopened)
        again.reopenSelected()
        await again.settle()
        #expect(again.source?.colorFormat == .sLog3Cine)
        #expect(try bytes(try #require(again.image)) == restored)
        again.setColorFormat(.rec709)
        await again.settle()
        await again.footageCheck?.value
        #expect(try bytes(try #require(again.image)) == flat)
        #expect(again.footageNotice == nil, "The suggestion isn't made twice")
        video.close()
        again.close()
    }

    @Test func anExportIsNotRetriedWithOtherColours() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Camera.mov")
        try filmed(file, notes: true)
        let studio = studio(root)
        let video = VideoStudio(studio: studio)
        video.open(file)
        await video.settle()
        video.exportVideo(.masterProRes422HQ, to: root.appending(path: "Stopped.mov"))
        let attempt = video.operation
        let ticket = try #require(video.operationJob)
        video.cancel()
        await attempt?.value
        video.setColorFormat(.vLog)
        await video.settle()
        video.issue = nil
        video.retryVideoExport(ticket)
        await video.settle()
        #expect(video.issue?.contains("colour format was changed") == true, Comment(rawValue: video.issue ?? "no message"))
        video.setColorFormat(.sLog3Cine)
        await video.settle()
        video.issue = nil
        video.retryVideoExport(ticket)
        await video.settle()
        #expect(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "Stopped.mov").path))
        video.close()
    }
}
