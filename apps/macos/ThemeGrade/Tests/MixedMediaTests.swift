import AVFoundation
import CoreGraphics
import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N26: photos and videos behave alike.
@MainActor
struct MixedMediaTests {
    static let width = 96, height = 64

    /// A short ordinary (Rec. 709) clip of soft colour bands.
    static func movie(_ url: URL, frames: Int = 6) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        ])
        input.mediaTimeScale = 25
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var light: [Float] = []
        for y in 0..<height {
            for x in 0..<width {
                let u = Float(x) / Float(width), v = Float(y) / Float(height)
                light += [0.05 + 0.6 * u, 0.1 + 0.5 * v, 0.4 - 0.3 * u * v, 1]
            }
        }
        let geometry = try VideoOutputGeometry(sourceWidth: width, sourceHeight: height, review: false)
        let frame = try VideoOutputPixels.pack(light, sourceWidth: width, sourceHeight: height, geometry: geometry,
                                               format: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange)
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            #expect(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 25)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 25))
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        try #require(writer.status == .completed)
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func gradesCopyBetweenPhotosAndVideos() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "Clip.mov"), photo = root.appending(path: "Photo.png")
        try Self.movie(movie)
        try StillMedia.encode((0..<(64 * 48)).flatMap { _ in [Float(0.4), 0.5, 0.6, 1] }, width: 64, height: 48, preset: .png).write(to: photo)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(movie)
        await video.settle()
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        studio.importStills([photo])
        while studio.isImporting || studio.clips.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        let kinds = studio.clips.map { (id: $0.id, kind: studio.mediaLibrary[$0.sourceAssetID]?.mediaKind) }
        let clipID = try #require(kinds.first { $0.kind == MediaKind.video }?.id)
        let photoID = try #require(kinds.first { $0.kind == MediaKind.still }?.id)

        // A photo's look goes onto the whole video as a new version, and Undo takes it back.
        studio.selectClip(photoID)
        studio.edit { $0.warmth = 0.4; $0.exposureEV = 0.3; $0.contrast = 1.2 }
        studio.commitDraft()
        studio.copyGrade(from: photoID)
        let copied = try #require(studio.copiedGrade)
        #expect(studio.pasteGradeBlocker(clipID, video: video) == nil)
        studio.pasteGrade(to: clipID, video: video)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let state = try #require(studio.coordinator)
        let pasted = try #require(studio.clips.first { $0.id == clipID })
        let recipe = try state.recipe(gradeID: pasted.workingGradeID)
        #expect(recipe.globalOps == copied.ops && recipe.globalKeyframes.isEmpty)
        #expect(try state.grade(id: pasted.workingGradeID).label == Studio.pastedGradeLabel)
        #expect(studio.status.contains("the whole of"))

        // A video's look is the one of the frame shown, and goes onto a photo.
        studio.selectClip(clipID)
        await video.settle()
        studio.copyGrade(from: clipID, video: video)
        #expect(studio.copiedGrade?.ops == copied.ops && studio.status.contains("at this frame"))
        studio.selectClip(photoID)
        studio.edit { $0.warmth = -0.2 }
        studio.commitDraft()
        studio.pasteGrade(to: photoID, video: video)
        let photoClip = try #require(studio.clips.first { $0.id == photoID })
        #expect(try state.recipe(gradeID: photoClip.workingGradeID).globalOps == copied.ops)
    }

    /// A video slider saves a version when it is let go, as a photo slider does (N26).
    @Test func aVideoSliderSavesWhenLetGo() async throws {
        _ = try await NativeCapabilities.current()
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "Clip.mov")
        try Self.movie(movie)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(movie)
        await video.settle()
        let before = try #require(studio.clip?.workingGradeID)
        video.scope = .project
        video.previewDraft(warmth: 0.3)
        #expect(video.hasDraftControls)
        // What letting go of the slider does.
        #expect(video.applyGrade())
        #expect(!video.hasDraftControls && studio.clip?.workingGradeID != before)
        let first = try #require(video.source?.frameIndex.samples.first).pts
        let warmth = try #require(studio.recipe).resolved(at: first).globalOps.warmth
        #expect(abs(warmth - 0.3) < 1e-9)
        studio.undo()
        #expect(studio.clip?.workingGradeID == before)
    }
}

extension MixedMediaTests {
    /// A .cube file reads in the video's own colours, its strength saves when let go, and Remove LUT takes it off (N26).
    @Test func aLUTFileOnAVideo() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "Clip.mov"), cube = root.appending(path: "Warm.cube")
        try Self.movie(movie)
        // A small table that warms: more red, less blue.
        var text = "LUT_3D_SIZE 2\n"
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 {
            text += "\(min(1, Double(r) * 0.9 + 0.1)) \(Double(g)) \(max(0, Double(b) * 0.9))\n"
        } } }
        try Data(text.utf8).write(to: cube)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(movie)
        await video.settle()
        try #require(video.issue == nil, Comment(rawValue: video.issue ?? ""))
        let plain = try #require(video.image)
        studio.applyLUTFile(cube, video: video)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        await video.settle()
        #expect(studio.recipe?.globalLUT != nil && video.recipe?.globalLUT != nil)
        #expect(studio.recipe?.inputProfileID == .rec709)
        let warmed = try #require(video.image)
        func average(_ image: CGImage) -> [Double] {
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return (0..<3).map { c in stride(from: c, to: pixels.count, by: 4).reduce(0.0) { $0 + Double(pixels[$1]) } / Double(pixels.count / 4) }
        }
        let a = average(plain), b = average(warmed)
        #expect(b[0] - b[2] > a[0] - a[2] + 5, "red minus blue \(a) → \(b)")

        // Strength previews while moving and saves once when let go.
        let before = try #require(studio.clip?.workingGradeID)
        video.lutStrengthPreview = 0.4
        video.seek(video.sample)
        #expect(studio.clip?.workingGradeID == before)
        studio.keepVideoLUTStrength(video)
        await video.settle()
        #expect(abs((studio.recipe?.globalLUT?.strength ?? 0) - 0.4) < 1e-9 && video.lutStrengthPreview == nil)
        #expect(studio.clip?.workingGradeID != before)

        studio.removeLUT(video: video)
        await video.settle()
        #expect(studio.recipe?.globalLUT == nil && video.recipe?.globalLUT == nil)
    }
}

extension MixedMediaTests {
    /// The tone curve and split tone shape a whole video, previewing while they move and saving once (N26).
    @Test func toneCurveAndSplitToneOnAVideo() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "Clip.mov")
        try Self.movie(movie)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(movie)
        await video.settle()
        // A shot change first, so the clip has a change over time.
        video.scope = .shot
        video.previewDraft(exposure: 0.5)
        #expect(video.applyGrade())
        await video.settle()
        let before = try #require(studio.clip?.workingGradeID)
        let keys = studio.recipe?.globalKeyframes.count ?? 0
        let curve = [0, 0.3, 0.55, 0.8, 1.0], shadows = [0, 0.02, 0.05]
        video.shapePreview = VideoStudio.ClipShape(curve: curve, shadowRGB: shadows, highlightRGB: [0, 0, 0])
        video.seek(video.sample)
        await video.settle()
        #expect(video.shape.curve == curve && studio.clip?.workingGradeID == before)
        studio.keepVideoShape(video, label: "Tone Curve")
        await video.settle()
        let recipe = try #require(studio.recipe)
        #expect(studio.clip?.workingGradeID != before && video.shapePreview == nil)
        #expect(recipe.globalOps.curve == curve && recipe.globalOps.shadowRGB == shadows)
        #expect(recipe.globalKeyframes.count == keys && recipe.globalKeyframes.allSatisfy { $0.ops.curve == curve })
        // The shot change keeps its own exposure.
        let first = try #require(video.source?.frameIndex.samples.first).pts
        #expect(abs(recipe.resolved(at: first).globalOps.exposureEV - 0.5) < 1e-9)
        studio.undo()
        #expect(studio.clip?.workingGradeID == before)
    }
}

extension MixedMediaTests {
    /// A saved style previews on a video, is saved only with Keep Style, and Discard leaves the clip as it was (N26).
    @Test func aStyleOnAVideo() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "Clip.mov")
        try Self.movie(movie)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        video.open(movie)
        await video.settle()
        // A warm table saved as a style.
        let cube = try CubeLUT.parse(Data("LUT_3D_SIZE 2\n0.1 0 0\n1 0 0\n0.1 1 0\n1 1 0\n0.1 0 0.9\n1 0 0.9\n0.1 1 0.9\n1 1 0.9\n".utf8),
                                     inputProfile: .sRGB, outputProfile: .sRGB)
        let style = try studio.addStyle(named: "Warm", cube: cube, thumbnail: Data([0xFF, 0xD8, 0xFF, 0xD9]),
                                        details: .init(origin: "grade", start: [], startVersion: ""))
        let before = try #require(studio.clip?.workingGradeID)
        #expect(studio.videoStyleBlocker(video) == nil)
        studio.previewVideoStyle(style, video: video)
        await video.settle()
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        #expect(video.stylePreview?.style.id == style.id && studio.clip?.workingGradeID == before)
        studio.discardVideoStyle(video)
        await video.settle()
        #expect(video.stylePreview == nil && studio.clip?.workingGradeID == before)

        studio.previewVideoStyle(style, video: video)
        studio.setVideoStyleStrength(0.6, video: video)
        studio.keepVideoStyle(video)
        await video.settle()
        let recipe = try #require(studio.recipe)
        #expect(recipe.globalLUT?.sha256 == style.lutSHA256 && abs((recipe.globalLUT?.strength ?? 0) - 0.6) < 1e-9)
        #expect(video.recipe?.globalLUT?.sha256 == style.lutSHA256 && video.stylePreview == nil)
        let kept = try #require(studio.clip?.workingGradeID)
        #expect(try studio.coordinator?.grade(id: kept).label == LiveStyle.label("Warm", strength: 0.6))
    }
}

extension MixedMediaTests {
    /// N26-T01: the same light and the same grade look the same on a photo and on a video frame, within 1 level of 255.
    @Test func oneLookIsTheSameOnPhotoAndVideo() throws {
        let renderer = try ColorRenderer(backend: .cpu)
        // Patches of light from deep shadow to near white, grey and coloured.
        var light: [Float] = []
        for r in [0.004, 0.02, 0.08, 0.2, 0.45, 0.85] as [Float] {
            for g in [0.01, 0.06, 0.25, 0.7] as [Float] {
                for b in [0.005, 0.05, 0.3, 0.8] as [Float] { light += [r, g, b, 1] }
            }
        }
        let count = light.count / 4
        func srgb(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        let photo = light.enumerated().map { $0.offset % 4 == 3 ? 1 : srgb($0.element) }
        // Rec. 709 with a BT.1886 display and zero black: the signal is light to the power 1/2.4.
        let frame = light.enumerated().map { $0.offset % 4 == 3 ? 1 : pow($0.element, 1 / 2.4) }
        let cube = try CubeLUT.parse(Data("LUT_3D_SIZE 2\n0.05 0 0\n0.95 0 0.05\n0 1 0\n1 1 0.05\n0.05 0 0.9\n0.9 0 1\n0 0.95 1\n1 1 0.95\n".utf8),
                                     inputProfile: .sRGB, outputProfile: .sRGB)
        let looks: [(String, OpsV1, Bool)] = [
            ("sliders", OpsV1(exposureEV: 0.3, warmth: 0.2, tint: -0.1, contrast: 1.2, saturation: 1.1), false),
            ("curve and split tone", OpsV1(curve: [0, 0.3, 0.55, 0.8, 1], shadowRGB: [0, 0.02, 0.05],
                                           highlightRGB: [0.04, 0.02, 0], saturation: 0.9), false),
            ("LUT", OpsV1(exposureEV: -0.2), true),
        ]
        for (name, ops, usesLUT) in looks {
            func render(_ pixels: [Float], _ profile: ColorProfile) throws -> [Int] {
                var recipe = RecipeV1(sourceAssetID: ProjectCoordinator.newID(), clipInstanceID: ProjectCoordinator.newID(),
                                      inputProfileID: profile)
                recipe.globalOps = ops
                if usesLUT { recipe.globalLUT = try cube.reference() }
                let out = try renderer.render(pixels, width: count, height: 1, recipe: recipe, lut: usesLUT ? cube : nil,
                                              viewProfile: .sRGB)
                return out.rgba.map { Int((min(1, max(0, $0)) * 255).rounded()) }
            }
            let a = try render(photo, .sRGB), b = try render(frame, .rec709)
            let worst = zip(a, b).enumerated().filter { $0.offset % 4 != 3 }.map { abs($0.element.0 - $0.element.1) }.max() ?? 0
            print("N26-T01 \(name): \(worst) levels")
            #expect(worst <= 1, "\(name): \(worst) levels")
        }
    }
}

extension MixedMediaTests {
    /// N26-T02: 20 photos and 3 videos import together, take one style and export together. A broken file is named
    /// and the rest go on, at import and at export.
    @Test func aMixedSetWorks() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var files: [URL] = []
        for index in 0..<20 {
            let url = root.appending(path: "Photo \(index).png")
            let tone = Float(index) / 20
            var pixels: [Float] = []
            for i in 0..<(48 * 32) {
                let across: Float = Float(i % 48) / 96
                pixels += [0.2 + 0.5 * tone, 0.3 + across, 0.6 - 0.4 * tone, 1]
            }
            try StillMedia.encode(pixels, width: 48, height: 32, preset: .png).write(to: url)
            files.append(url)
        }
        for index in 0..<3 {
            let url = root.appending(path: "Clip \(index).mov")
            try Self.movie(url, frames: 4)
            files.append(url)
        }
        let broken = root.appending(path: "Broken.mov")
        try Data("not a movie".utf8).write(to: broken)
        files.insert(broken, at: 21)

        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        #expect(studio.openFiles(files, video: video))
        await studio.mixedImport?.value
        #expect(studio.clips.count == 23, Comment(rawValue: studio.error ?? studio.status))
        #expect(studio.status == "Imported 20 of 20 photos and 3 of 4 videos")
        #expect(studio.error?.contains("Broken.mov") == true)
        studio.error = nil

        // One style on everything: photos adapt, videos take it as learned.
        let cube = try CubeLUT.parse(Data("LUT_3D_SIZE 2\n0.1 0 0\n1 0 0\n0.1 1 0\n1 1 0\n0.1 0 0.9\n1 0 0.9\n0.1 1 0.9\n1 1 0.9\n".utf8),
                                     inputProfile: .sRGB, outputProfile: .sRGB)
        let style = try studio.addStyle(named: "Warm", cube: cube, thumbnail: Data([0xFF, 0xD8, 0xFF, 0xD9]),
                                        details: .init(origin: "grade", start: [], startVersion: ""))
        let all = Set(studio.clips.map(\.id))
        let styled = try #require(studio.applyToPhotos(all, mode: .useStyle, strength: 0.8, style: BatchStyle(style: style)),
                                  Comment(rawValue: studio.error ?? ""))
        await styled.finished()
        #expect(styled.doneCount == 23 && styled.failedCount == 0 && styled.summary.hasPrefix("Graded 23 of 23 photos and videos"),
                Comment(rawValue: styled.summary))
        let state = try #require(studio.coordinator)
        for clip in try state.clips(projectID: try #require(studio.project).id) {
            #expect(try state.recipe(gradeID: clip.workingGradeID).globalLUT?.sha256 == style.lutSHA256)
        }

        // One photo's original breaks after import; the export names it and writes the other 22.
        try Data("broken".utf8).write(to: files[5])
        let folder = root.appending(path: "Out", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let exported = try #require(studio.exportPhotos(all, to: folder, format: .jpeg, video: video, videoPreset: .reviewH264),
                                    Comment(rawValue: studio.error ?? ""))
        await exported.finished()
        #expect(exported.doneCount == 22 && exported.failedCount == 1,
                Comment(rawValue: exported.summary + "\n" + exported.items.map { "\($0.name): \($0.status)" }.joined(separator: "\n")))
        let written = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(written.filter { $0.hasSuffix(".jpg") }.count == 19 && written.filter { $0.hasSuffix(".mp4") }.count == 3,
                Comment(rawValue: written.sorted().joined(separator: ", ")))
        #expect(exported.items.suffix(3).allSatisfy { $0.output?.pathExtension == "mp4" })
    }
}

extension MixedMediaTests {
    /// N26-T03: during a batch export, opening and grading a photo takes at most twice as long as usual, and the batch
    /// goes on. THEMEGRADE_N26_WORK=1 uses 12-megapixel photos and checks the time; run it in a release build.
    @Test func workGoesOnDuringABatchExport() async throws {
        _ = try await NativeCapabilities.current()
        let timed = ProcessInfo.processInfo.environment["THEMEGRADE_N26_WORK"] != nil
        let (width, height) = timed ? (4000, 3000) : (320, 240)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var files: [URL] = []
        for index in 0..<14 {
            var pixels = [Float](repeating: 1, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let i = 4 * (y * width + x)
                    pixels[i] = Float(x) / Float(width)
                    pixels[i + 1] = Float(y) / Float(height)
                    pixels[i + 2] = Float((x + y + 37 * index) % 255) / 255
                }
            }
            let url = root.appending(path: "Photo \(index).png")
            try StillMedia.encode(pixels, width: width, height: height, preset: .png).write(to: url)
            files.append(url)
        }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStills(files)
        while studio.isImporting || studio.clips.count < files.count { try await Task.sleep(for: .milliseconds(10)) }
        let ids = studio.clips.map(\.id)

        /// Opens a photo, waits for its graded picture, then saves one slider change.
        func openAndGrade(_ id: UUID) async throws -> Double {
            let start = ContinuousClock.now
            studio.selectClip(id)
            await studio.previewTask?.value
            while studio.preview == nil || studio.resultImage == nil || studio.clip?.id != id {
                try await Task.sleep(for: .milliseconds(1))
            }
            studio.edit { $0.exposureEV += 0.2 }
            studio.commitDraft()
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let took = ContinuousClock.now - start
            return Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
        }
        // Photos far apart, so none was read ahead as a neighbour of the one before.
        var usual: [Double] = []
        for index in [0, 3, 6] { usual.append(try await openAndGrade(ids[index])) }

        let folder = root.appending(path: "Out", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let exported = try #require(studio.exportPhotos(Set(ids[8...]), to: folder, format: .png), Comment(rawValue: studio.error ?? ""))
        try await Task.sleep(for: .milliseconds(50))
        var during: [Double] = []
        for index in [1, 4, 7] {
            #expect(exported.isRunning)
            during.append(try await openAndGrade(ids[index]))
        }
        await exported.finished()
        #expect(exported.doneCount == 6 && exported.failedCount == 0 && exported.cancelledCount == 0, Comment(rawValue: exported.summary))
        let a = usual.sorted()[1], b = during.sorted()[1]
        print("N26-T03 \(width) × \(height): open and grade \(a) s usually, \(b) s during a batch export (\(b / a)×)")
        if timed { #expect(b <= 2 * a) }
    }
}

extension MixedMediaTests {
    /// A batch can wait: Pause lets the one in progress finish and holds the rest until Resume (N26).
    @Test func aBatchPausesAndResumes() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try (0..<6).map { index in
            let url = root.appending(path: "Photo \(index).png")
            let level = 0.1 * Float(index + 1)
            let pixels = (0..<(64 * 48)).flatMap { _ in [level, level, level, Float(1)] }
            try StillMedia.encode(pixels, width: 64, height: 48, preset: .png).write(to: url)
            return url
        }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStills(files)
        while studio.isImporting || studio.clips.count < files.count { try await Task.sleep(for: .milliseconds(10)) }
        let folder = root.appending(path: "Out", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let batch = try #require(studio.exportPhotos(Set(studio.clips.map(\.id)), to: folder, format: .jpeg))
        batch.pause()
        try await Task.sleep(for: .milliseconds(400))
        let held = batch.doneCount
        #expect(held <= 1 && batch.isRunning && batch.paused)
        try await Task.sleep(for: .milliseconds(300))
        #expect(batch.doneCount == held)
        batch.resume()
        await batch.finished()
        #expect(batch.doneCount == 6 && !batch.paused, Comment(rawValue: batch.summary + " " + batch.items.map { "\($0.status)" }.joined(separator: ", ")))
    }
}
