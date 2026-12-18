import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ThemeGrade
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// N33: finishing a photo for others.
@MainActor
@Suite(.serialized)
struct FinishingTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// A 60 × 40 JPEG stored on its side (orientation 6), with the details a camera and a photographer write.
    private func cameraPhoto(in folder: URL) throws -> URL {
        let width = 60, height = 40
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = 4 * (y * width + x)
                bytes[i] = UInt8(x * 4)
                bytes[i + 1] = UInt8(y * 6)
                bytes[i + 2] = 90
            }
        }
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let image = context.makeImage()!
        let url = folder.appending(path: "Camera.jpg")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let properties: [String: Any] = [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2026:06:21 19:42:10",
                kCGImagePropertyExifLensModel as String: "FE 35mm F1.8",
                kCGImagePropertyExifFNumber as String: 2.8,
                kCGImagePropertyExifISOSpeedRatings as String: [400]
            ],
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "SONY",
                kCGImagePropertyTIFFModel as String: "ILCE-7M4",
                kCGImagePropertyTIFFArtist as String: "A. Photographer",
                kCGImagePropertyTIFFCopyright as String: "© 2026 A. Photographer"
            ],
            kCGImagePropertyIPTCDictionary as String: [
                kCGImagePropertyIPTCCity as String: "Reykjavík",
                kCGImagePropertyIPTCCopyrightNotice as String: "© 2026 A. Photographer"
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 64.15, kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 21.94, kCGImagePropertyGPSLongitudeRef as String: "W"
            ]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func properties(_ url: URL) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    /// N33-T01: an export keeps the date, camera, lens, artist and copyright; the location only when asked.
    @Test func exportsKeepThePhotosDetails() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let preferences = try #require(UserDefaults(suiteName: "ThemeGradeTests-\(UUID().uuidString)"))
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.exportPreferences = preferences
        studio.importStill(try cameraPhoto(in: root))
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let state = try #require(studio.coordinator)

        func export(_ preset: StillExportPreset, _ name: String) async throws -> [String: Any] {
            let target = root.appending(path: name)
            studio.exportStill(preset, to: target)
            let ticket = try #require(studio.nativeExport?.ticket)
            await studio.nativeExport?.task.value
            #expect(try state.jobState(ticket) == .succeeded, Comment(rawValue: studio.error ?? ""))
            return try properties(target)
        }
        for (preset, name) in [(StillExportPreset.jpeg, "Out.jpg"), (.png, "Out.png")] {
            let found = try await export(preset, name)
            let exif = found[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
            let tiff = found[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
            #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:06:21 19:42:10", "\(name)")
            #expect(exif[kCGImagePropertyExifLensModel as String] as? String == "FE 35mm F1.8", "\(name)")
            #expect(tiff[kCGImagePropertyTIFFMake as String] as? String == "SONY", "\(name)")
            #expect(tiff[kCGImagePropertyTIFFModel as String] as? String == "ILCE-7M4", "\(name)")
            #expect(tiff[kCGImagePropertyTIFFArtist as String] as? String == "A. Photographer", "\(name)")
            #expect(tiff[kCGImagePropertyTIFFCopyright as String] as? String == "© 2026 A. Photographer", "\(name)")
            // Upright: the pixels were turned on reading, so the file says so.
            #expect((found[kCGImagePropertyOrientation as String] as? Int ?? 1) == 1, "\(name)")
            #expect(found[kCGImagePropertyPixelWidth as String] as? Int == 40, "\(name)")
            #expect(found[kCGImagePropertyGPSDictionary as String] == nil, "\(name)")
            let iptc = found[kCGImagePropertyIPTCDictionary as String] as? [String: Any] ?? [:]
            #expect(iptc[kCGImagePropertyIPTCCity as String] == nil, "\(name)")
            print("N33-T01 \(name): date, camera, lens, artist and copyright kept; location left out")
        }
        preferences.set(true, forKey: Preference.includeLocation)
        let placed = try await export(.jpeg, "Placed.jpg")
        let gps = try #require(placed[kCGImagePropertyGPSDictionary as String] as? [String: Any])
        #expect(abs((gps[kCGImagePropertyGPSLatitude as String] as? Double ?? 0) - 64.15) < 0.001)
        let iptc = placed[kCGImagePropertyIPTCDictionary as String] as? [String: Any] ?? [:]
        #expect(iptc[kCGImagePropertyIPTCCity as String] as? String == "Reykjavík")
    }

    /// A 640 × 360 ProRes clip of 48 frames at 24 fps: a drifting gradient over fine fixed texture.
    private func movie(_ url: URL) throws {
        let width = 640, height = 360
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        ])
        input.mediaTimeScale = 24
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let geometry = try VideoOutputGeometry(sourceWidth: width, sourceHeight: height, review: false)
        for index in 0..<48 {
            var light = [Float](repeating: 1, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let u = Float((x + 4 * index) % width) / Float(width), v = Float(y) / Float(height)
                    let grain = Float((x * 7919 + y * 104_729) % 97) / 97 * 0.04 - 0.02
                    let i = 4 * (y * width + x)
                    light[i] = max(0, 0.04 + 0.5 * u * u + grain)
                    light[i + 1] = max(0, 0.08 + 0.4 * v + grain)
                    light[i + 2] = max(0, 0.35 - 0.25 * u * v + grain)
                }
            }
            let frame = try VideoOutputPixels.pack(light, sourceWidth: width, sourceHeight: height, geometry: geometry,
                                                   format: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            #expect(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 24)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 48, timescale: 24))
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        try #require(writer.status == .completed)
    }

    /// N33-T04: HEVC reopens as 10-bit HEVC at the same size and frame times, close to the ProRes master, and smaller than H.264.
    @Test func hevcExport() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let clip = root.appending(path: "Clip.mov")
        try movie(clip)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(clip)
        await video.settle()
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        video.scope = .project
        video.previewDraft(warmth: 0.2)
        #expect(video.applyGrade())
        var outputs: [VideoEncodePreset: URL] = [:]
        for preset in [VideoEncodePreset.reviewHEVC, .reviewH264, .masterProRes422HQ] {
            let target = root.appending(path: "Out-\(preset.rawValue).\(preset.fileExtension)")
            video.exportVideo(preset, to: target)
            await video.settle()
            try #require(video.issue == nil, Comment(rawValue: "\(preset): \(video.issue ?? "")"))
            outputs[preset] = target
        }
        var sources: [VideoEncodePreset: VideoSource] = [:]
        for (preset, url) in outputs { sources[preset] = try await VideoMedia.inspect(url) }
        let hevc = try #require(sources[.reviewHEVC]), h264 = try #require(sources[.reviewH264])
        let master = try #require(sources[.masterProRes422HQ])
        #expect(hevc.codec == "hevc" && hevc.bitDepth == 10)
        #expect(hevc.orientedWidth == master.orientedWidth && hevc.orientedHeight == master.orientedHeight)
        #expect(hevc.frameIndex.samples.map(\.time) == h264.frameIndex.samples.map(\.time))
        #expect(hevc.frameIndex.samples.count == 48)

        /// Mean difference from the master, in levels of 255, over four frames.
        func levels(_ source: VideoSource) async throws -> Double {
            var total = 0.0, count = 0
            for index in [0, 12, 24, 47] {
                let time = master.frameIndex.samples[index].time
                let a = try #require(try await VideoMedia.openFrameSource(master, startingAt: time).frame()).rgba
                let b = try #require(try await VideoMedia.openFrameSource(source, startingAt: time).frame()).rgba
                for i in stride(from: 0, to: min(a.count, b.count), by: 4) {
                    for c in 0..<3 { total += Double(abs(a[i + c] - b[i + c])) }
                    count += 3
                }
            }
            return total / Double(count) * 255
        }
        let hevcLevels = try await levels(hevc), h264Levels = try await levels(h264)
        let size = { (url: URL) in (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }
        let hevcBytes = size(outputs[.reviewHEVC]!), h264Bytes = size(outputs[.reviewH264]!)
        print("N33-T04 HEVC \(hevcBytes) bytes, \(hevcLevels) levels from ProRes; H.264 \(h264Bytes) bytes, \(h264Levels) levels")
        #expect(hevcLevels <= 2)
        #expect(hevcBytes < h264Bytes)
    }

    /// N33-T02: on 75% colour bars, each bar lands where it should on the waveform, the parade and the vectorscope.
    @Test func scopesReadTrue() throws {
        let width = 1400, height = 800
        let bars: [(Double, Double, Double)] = [(0.75, 0.75, 0.75)] + ScopeTargets.bars.map(\.1)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let bar = bars[x * bars.count / width], i = 4 * (y * width + x)
                bytes[i] = UInt8((bar.0 * 255).rounded()); bytes[i + 1] = UInt8((bar.1 * 255).rounded())
                bytes[i + 2] = UInt8((bar.2 * 255).rounded())
            }
        }
        var times: [Duration] = []
        var reading: ScopeReading?
        for _ in 0..<5 { times.append(ContinuousClock().measure { reading = ScopeReading.measure(rgba: bytes, width: width, height: height) }) }
        let scope = try #require(reading)
        let levels = ScopeReading.levels
        /// The level holding most of a column's pixels, as a fraction of white.
        func peak(_ counts: ArraySlice<UInt32>) -> Double {
            Double(counts.indices.max { counts[$0] < counts[$1] }! - counts.startIndex) / Double(levels - 1)
        }
        for (index, bar) in bars.enumerated() {
            let middle = (2 * index + 1) * width / (2 * bars.count)
            let column = middle * ScopeReading.columns / width
            let luma = ScopeTargets.luma(bar)
            #expect(abs(peak(scope.waveform[(column * levels)..<((column + 1) * levels)]) - luma) <= 0.01, "bar \(index) luma")
            let p = middle * ScopeReading.paradeColumns / width
            for (channel, value) in [bar.0, bar.1, bar.2].enumerated() {
                let start = channel * ScopeReading.paradeColumns * levels + p * levels
                #expect(abs(peak(scope.parade[start..<(start + levels)]) - value) <= 0.01, "bar \(index) channel \(channel)")
            }
            // Vectorscope: the bin this bar should fill holds its pixels.
            let (cb, cr) = ScopeTargets.chroma(bar)
            let size = ScopeReading.vectorSize
            let found = scope.vector.indices.filter { bin in
                let x = Double(bin % size) / Double(size - 1) - 0.5, y = Double(bin / size) / Double(size - 1) - 0.5
                return hypot(x - cb, y - cr) < 0.04 && scope.vector[bin] > 0
            }
            let best = try #require(found.max { scope.vector[$0] < scope.vector[$1] }, "bar \(index) chroma")
            let x = Double(best % size) / Double(size - 1) - 0.5, y = Double(best / size) / Double(size - 1) - 0.5
            let magnitude = hypot(cb, cr)
            #expect(abs(hypot(x, y) - magnitude) <= 0.02 * 0.5 + 1e-9, "bar \(index) saturation")
            if magnitude > 0.05 {
                var turn = abs(atan2(y, x) - atan2(cr, cb)) * 180 / .pi
                if turn > 180 { turn = 360 - turn }
                #expect(turn <= 2, "bar \(index) hue")
            }
            #expect(Int(scope.vector[best]) >= height * (width / bars.count) * 9 / 10, "bar \(index) gathered")
        }
        let middle = times.sorted()[2]
        print("N33-T02 \(width) × \(height): scopes measured in \(middle)")
        #expect(middle < .milliseconds(_isDebugAssertConfiguration() ? 400 : 20))
    }

    /// A PNG photo: a fine pattern of lines over a soft gradient, or one flat grey.
    private func pattern(_ name: String, width: Int, height: Int, flat: Bool = false, in folder: URL) throws -> URL {
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = 4 * (y * width + x)
                if flat {
                    pixels[i] = 0.5; pixels[i + 1] = 0.5; pixels[i + 2] = 0.5
                } else {
                    let line: Float = (x / 3 + y / 5) % 2 == 0 ? 0.25 : 0
                    pixels[i] = 0.3 + 0.3 * Float(x) / Float(width) + line
                    pixels[i + 1] = 0.35 + line
                    pixels[i + 2] = 0.4 + 0.2 * Float(y) / Float(height)
                }
            }
        }
        let url = folder.appending(path: name)
        try StillMedia.encode(pixels, width: width, height: height, preset: .png).write(to: url)
        return url
    }

    /// RGBA bytes of a picture file or image, drawn at the given size.
    private func bytes(_ image: CGImage, width: Int? = nil, height: Int? = nil) -> [UInt8] {
        let w = width ?? image.width, h = height ?? image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return bytes
    }

    private func image(_ url: URL) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// N33-T03 in the app: an export is the crop's shape at the size chosen, and a resize is sharpened afterwards.
    @Test func exportsKeepTheCropAndSize() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let preferences = try #require(UserDefaults(suiteName: "ThemeGradeTests-\(UUID().uuidString)"))
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.exportPreferences = preferences
        studio.importStill(try pattern("Lines.png", width: 2400, height: 1600, in: root))
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let state = try #require(studio.coordinator)
        func export(_ name: String) async throws -> CGImage {
            let target = root.appending(path: name)
            studio.exportStill(.jpeg, to: target)
            let ticket = try #require(studio.nativeExport?.ticket)
            await studio.nativeExport?.task.value
            #expect(try state.jobState(ticket) == .succeeded, Comment(rawValue: studio.error ?? ""))
            return try image(target)
        }
        for shape in [CropShape.story, .portrait, .square, .wide] {
            studio.setFrame { $0.aspectWidth = shape.aspect.0; $0.aspectHeight = shape.aspect.1; $0.angle = 4 }
            studio.commitDraft(label: "Crop")
            let out = try await export("Crop \(shape.aspect.0)x\(shape.aspect.1).jpg")
            let wanted = Double(out.height) * Double(shape.aspect.0) / Double(shape.aspect.1)
            #expect(abs(Double(out.width) - wanted) <= 1, "\(shape.rawValue) is \(out.width) × \(out.height)")
            print("N33-T03 \(shape.rawValue): \(out.width) × \(out.height)")
        }
        // The crop shows on the tile the Overview draws, as it does in the export.
        let clip = try #require(studio.clip), asset = try #require(studio.asset)
        let tile = try GradedTiles.photo(clip, asset, library: Studio.SourceLibrary(state), edge: 256)
        let shown = try #require(tile.graded.first)
        #expect(abs(Double(shown.width) / Double(shown.height) - 16.0 / 9) < 0.02)

        // Sizes: Instagram width; and the resize is at least as crisp as the full-size export shrunk.
        studio.setFrame { $0 = FrameV1() }
        studio.commitDraft(label: "Whole")
        let full = try await export("Full.jpg")
        preferences.set(PhotoSize.instagram.rawValue, forKey: Preference.photoSize)
        let small = try await export("Instagram.jpg")
        #expect(small.width == 1080 && small.height == 720)
        func crispness(_ pixels: [UInt8], _ width: Int, _ height: Int) -> Double {
            var total = 0.0
            for y in 1..<(height - 1) {
                for x in 1..<(width - 1) {
                    let i = 4 * (y * width + x)
                    total += abs(Double(pixels[i + 1]) - Double(pixels[i + 5])) + abs(Double(pixels[i + 1]) - Double(pixels[i + 4 * width + 1]))
                }
            }
            return total / Double((width - 2) * (height - 2))
        }
        let ours = crispness(bytes(small), 1080, 720)
        let shrunk = crispness(bytes(full, width: 1080, height: 720), 1080, 720)
        print("N33-T03 crispness at 1080: \(ours) after resize and sharpening, \(shrunk) for the full-size export shrunk")
        #expect(ours >= shrunk)
    }

    /// N33-T06 in the app: grain looks the same in the viewer and the export, and repeats.
    @Test func grainMatchesBetweenViewerAndExport() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try pattern("Grey.png", width: 4000, height: 2600, flat: true, in: root))
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let state = try #require(studio.coordinator)
        studio.setFinish(\.grain, 0.6)
        studio.commitDraft(label: "Grain")
        try studio.renderViewer()
        let viewer = try #require(studio.resultImage)
        func spread(_ pixels: [UInt8]) -> Double {
            let values = stride(from: 1, to: pixels.count, by: 4).map { Double(pixels[$0]) }
            let mean = values.reduce(0, +) / Double(values.count)
            return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
        }
        var exports: [CGImage] = []
        for name in ["One.png", "Two.png"] {
            let target = root.appending(path: name)
            studio.exportStill(.png, to: target)
            let ticket = try #require(studio.nativeExport?.ticket)
            await studio.nativeExport?.task.value
            #expect(try state.jobState(ticket) == .succeeded, Comment(rawValue: studio.error ?? ""))
            exports.append(try image(target))
        }
        #expect(bytes(exports[0]) == bytes(exports[1]))
        // The export shrunk to the viewer's size by averaging, as a screen would show it.
        let full = bytes(exports[0])
        let w = viewer.width, h = viewer.height, fw = exports[0].width, fh = exports[0].height
        var shrunk = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                var total = 0.0, n = 0.0
                for sy in (y * fh / h)..<max(y * fh / h + 1, (y + 1) * fh / h) {
                    for sx in (x * fw / w)..<max(x * fw / w + 1, (x + 1) * fw / w) { total += Double(full[4 * (sy * fw + sx) + 1]); n += 1 }
                }
                shrunk[4 * (y * w + x) + 1] = UInt8((total / n).rounded())
            }
        }
        let shown = spread(bytes(viewer)), exported = spread(shrunk), whole = spread(full)
        print("N33-T06 grain spread: viewer \(shown), export shrunk to \(w) px \(exported), export at full size \(whole) (levels)")
        #expect(abs(shown - exported) <= 0.25 * exported)
    }
}
