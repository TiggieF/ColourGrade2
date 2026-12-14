import CoreGraphics
import CoreText
import Foundation
import Testing
import Vision
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

struct ProtectionSuggestionTests {
    // MARK: Coordinate mapping

    @Test func textBlocksJoinWordsAndLinesButKeepSeparateAreasApart() throws {
        // Vision boxes are normalised with the origin at the bottom left.
        let words = [CGRect(x: 0.10, y: 0.80, width: 0.10, height: 0.05),
                     CGRect(x: 0.21, y: 0.80, width: 0.12, height: 0.05),
                     CGRect(x: 0.10, y: 0.735, width: 0.15, height: 0.05),
                     CGRect(x: 0.70, y: 0.10, width: 0.08, height: 0.04)]
        let blocks = ProtectionSuggestionFinder.textBlocks(words, width: 1000, height: 1000)
        try #require(blocks.count == 2)
        // The heading's two words and the line under it become one padded block.
        #expect(blocks[0].contains(words[0]) && blocks[0].contains(words[1]) && blocks[0].contains(words[2]))
        #expect(!blocks[0].intersects(words[3]) && blocks[1].contains(words[3]))
        #expect(abs(blocks[1].minX - (0.70 - 0.01)) < 1e-9 && abs(blocks[1].height - 0.06) < 1e-9)
        let text = try #require(SubjectCandidate(kind: .text, visionBox: blocks[1], confidence: 1))
        #expect(text.bounds == StillReferenceRectangle(690_000, 850_000, 790_000, 910_000))
        // Padding is in pixels, so a wide picture gets even padding on both axes.
        let wide = ProtectionSuggestionFinder.textBlocks([CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.1)],
                                                        width: 2000, height: 1000)
        #expect(abs(wide[0].width * 2000 - (400 + 50)) < 1e-6 && abs(wide[0].height * 1000 - (100 + 50)) < 1e-6)
        // A block over most of the frame, empty and broken boxes are not suggested.
        #expect(ProtectionSuggestionFinder.textBlocks([CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9),
                                                       .zero, CGRect(x: CGFloat.nan, y: 0, width: 0.1, height: 0.1)],
                                                      width: 100, height: 100).isEmpty)
        let suggestion = ProtectionSuggestion(text)
        #expect(suggestion.subject == .brand && suggestion.title == "Text or logo")
        let face = try #require(SubjectCandidate(kind: .face, visionBox: CGRect(x: 0.25, y: 0.6, width: 0.5, height: 0.3),
                                                 confidence: 0.9))
        #expect(ProtectionSuggestion(face).subject == .skin && ProtectionSuggestion(face).title == "Face")
    }

    // MARK: N8-T03 and N8-T04

    @Test func suggestionsRunOnThisMacWithFixedVisionRevisions() {
        let (faces, text) = ProtectionSuggestionFinder.requests()
        #expect(faces.revision == VNDetectFaceRectanglesRequestRevision3)
        #expect(VNDetectFaceRectanglesRequest.supportedRevisions.contains(faces.revision))
        #expect(text.revision == VNDetectTextRectanglesRequestRevision1)
        #expect(VNDetectTextRectanglesRequest.supportedRevisions.contains(text.revision))
        #expect(!text.reportCharacterBoxes)
    }

    @Test func twentyFourMegapixelPhotoIsSuggestedInUnderOneSecondAndMapsBackToSourcePixels() throws {
        let width = 6000, height = 4000
        let drawn = try Self.picture(width: width, height: height, text: [
            ("THEMEGRADE", 360, CGPoint(x: 1200, y: 600)),
            ("Sample caption", 200, CGPoint(x: 600, y: 3000))
        ])
        let small = try ProtectionSuggestionFinder.detectionImage(drawn.image)
        #expect(max(small.width, small.height) == ProtectionSuggestionFinder.detectionEdge)
        #expect(small.width == 1536 && small.height == 1024)
        let clock = ContinuousClock()
        var found: [SubjectCandidate] = []
        var timings: [Duration] = []
        for _ in 0..<3 {
            let start = clock.now
            found = try ProtectionSuggestionFinder.find(in: drawn.image)
            timings.append(clock.now - start)
        }
        print("N8-T04 24 MP suggestion timings: \(timings.map { $0.formatted(.units(allowed: [.milliseconds])) })")
        #expect(timings.allSatisfy { $0 < .seconds(1) })
        let source = MaskViewRect(x: 0, y: 0, width: Double(width), height: Double(height))
        let boxes = found.filter { $0.kind == .text }.map { $0.bounds.displayBounds(in: source) }
        try #require(boxes.count == 2)
        for glyphs in drawn.glyphs {
            // Each drawn line sits inside one suggested box with less than one line height of margin.
            let box = try #require(boxes.first { $0.intersects(glyphs) })
            #expect(box.insetBy(dx: -8, dy: -8).contains(glyphs))
            #expect(box.width < glyphs.width + 2 * glyphs.height && box.height < glyphs.height * 3)
        }
    }

    // MARK: N8-T01

    @MainActor @Test func ignoredSuggestionsSaveNothingAndLeaveTheExportUnchanged() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appendingPathComponent("Library"),
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let photo = try Self.picture(width: 960, height: 640, text: [("THEMEGRADE", 96, CGPoint(x: 180, y: 400)),
                                                                    ("Logo", 64, CGPoint(x: 620, y: 90))])
        studio.importStill(try Self.write(photo.image, named: "Poster", in: folder))
        let state = try #require(studio.coordinator)
        let project = try #require(studio.project)
        let clip = try #require(studio.clip)
        let frame = try state.stillMaskFrame(clipID: clip.id)
        let control = folder.appendingPathComponent("Control.png")
        studio.exportStill(.png, to: control)
        await studio.nativeExport?.task.value
        let revision = try state.project(id: project.id).revision
        let versions = try state.grades(clipID: clip.id).count

        let task = try #require(studio.suggestProtectionAreas())
        #expect(!studio.canSuggestProtection)
        await task.value
        let items = studio.currentProtectionSuggestions
        #expect(items.count == 2 && items.allSatisfy { $0.candidate.kind == .text })
        let source = MaskViewRect(x: 0, y: 0, width: 960, height: 640)
        for glyphs in photo.glyphs {
            #expect(items.contains { $0.bounds.displayBounds(in: source).insetBy(dx: -4, dy: -4).contains(glyphs) })
        }
        studio.dismissProtectionSuggestion(items[0].id)
        #expect(studio.currentProtectionSuggestions.map(\.id) == [items[1].id])

        #expect(try state.project(id: project.id).revision == revision)
        #expect(try state.grades(clipID: clip.id).count == versions)
        #expect(try state.clip(id: clip.id).workingGradeID == clip.workingGradeID)
        #expect(try state.recipe(gradeID: clip.workingGradeID).appearanceLocks.isEmpty)
        #expect(try state.manualMasks(projectID: project.id, frame: frame).isEmpty)
        let output = folder.appendingPathComponent("Ignored.png")
        studio.exportStill(.png, to: output)
        await studio.nativeExport?.task.value
        #expect(studio.error == nil)
        #expect(try Data(contentsOf: output) == Data(contentsOf: control))
        #expect(studio.recipe?.appearanceLocks.isEmpty == true)
    }

    // MARK: N8-T02

    @MainActor @Test func acceptedFaceSuggestionKeepsItsSavedAppearanceAfterAnExposureChange() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = folder.appendingPathComponent("Library")
        var studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let width = 320, height = 240
        let face = (x: 100, y: 60, width: 100, height: 100)
        var rgba = [Float](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let inside = (face.x..<face.x + face.width).contains(x) && (face.y..<face.y + face.height).contains(y)
                let shade = Float(x + y) / Float(width + height)
                rgba[i] = inside ? 0.78 + 0.12 * shade : 0.18 + 0.2 * shade
                rgba[i + 1] = inside ? 0.58 + 0.1 * shade : 0.26
                rgba[i + 2] = inside ? 0.46 : 0.42 - 0.15 * shade
                rgba[i + 3] = 1
            }
        }
        let url = folder.appendingPathComponent("Portrait.png")
        try StillMedia.encode(rgba, width: width, height: height, preset: .png).write(to: url)
        studio.importStill(url)
        // Vision reports the face normalised from the bottom left. A stub stands in for
        // the detector because the test suite has no licensed portrait to detect.
        let vision = CGRect(x: Double(face.x) / Double(width), y: 1 - Double(face.y + face.height) / Double(height),
                            width: Double(face.width) / Double(width), height: Double(face.height) / Double(height))
        let candidates = try [#require(SubjectCandidate(kind: .face, visionBox: vision, confidence: 0.97)),
                              #require(SubjectCandidate(kind: .text, visionBox: CGRect(x: 0.75, y: 0.1, width: 0.2, height: 0.1),
                                                        confidence: 1))]
        await studio.suggestProtectionAreas { _ in candidates }?.value
        let suggestions = studio.currentProtectionSuggestions
        try #require(suggestions.count == 2)
        let accepted = try #require(studio.checkedProtectionSuggestion(suggestions[0].id))
        #expect(accepted.subject == .skin)
        #expect(accepted.bounds == StillReferenceRectangle(312_500, 250_000, 625_000, 666_667))
        let saved = try #require(studio.resultImage)
        try studio.protectSuggestedArea(accepted.bounds, suggestion: accepted)
        let lock = try #require(studio.recipe?.appearanceLocks.first)
        #expect(studio.recipe?.appearanceLocks.count == 1 && studio.protectionLabels[lock.id] == "Skin tones")
        // The other suggestion describes the same pixels and stays usable after this lock.
        #expect(studio.currentProtectionSuggestions.map(\.id) == [suggestions[1].id])
        #expect(studio.protectionSuggestionNotice == nil)

        studio.edit { $0.exposureEV = 1 }
        studio.commitDraft()
        #expect(studio.error == nil)
        let changed = try #require(studio.resultImage)
        let interior = (x: face.x + 3, y: face.y + 3, width: face.width - 6, height: face.height - 6)
        let before = try Self.bytes(saved), after = try Self.bytes(changed)
        var largest = 0
        for y in interior.y..<interior.y + interior.height {
            for x in interior.x..<interior.x + interior.width {
                for channel in 0..<3 {
                    let i = (y * width + x) * 4 + channel
                    largest = max(largest, abs(Int(before[i]) - Int(after[i])))
                }
            }
        }
        #expect(largest == 0)
        let inside = StillReferenceRectangle(325_000, 262_500, 612_500, 654_167)
        let outside = StillReferenceRectangle(700_000, 700_000, 980_000, 980_000)
        let baseline = try #require(ColourScope.read(saved, region: inside))
        #expect(ColourScope.read(changed, region: inside)?.mean == baseline.mean)
        #expect(ColourScope.read(changed, region: outside)?.mean != ColourScope.read(saved, region: outside)?.mean)
        // Changing the grade retires the remaining suggestion.
        #expect(studio.currentProtectionSuggestions.isEmpty && studio.protectionSuggestions == nil)
        #expect(studio.protectionSuggestionNotice == Studio.staleSuggestionNotice)

        let output = folder.appendingPathComponent("Protected.png")
        studio.exportStill(.png, to: output)
        await studio.nativeExport?.task.value
        let decoded = try StillMedia.open(Data(contentsOf: output))
        let exported = try StillMedia.displayImage(decoded.rgba, width: decoded.width, height: decoded.height)
        #expect(ColourScope.read(exported, region: inside)?.mean == baseline.mean)
        // Suggestions are never stored; the lock is an ordinary saved lock.
        studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(studio.recipe?.appearanceLocks.map(\.id) == [lock.id])
        #expect(studio.protectionSuggestions == nil && studio.protectionSuggestionNotice == nil)
    }

    // MARK: N8-T05

    @MainActor @Test func staleSuggestionsAreDiscardedWithAMessage() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appendingPathComponent("Library"),
                            acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let poster = try Self.picture(width: 640, height: 480, text: [("THEMEGRADE", 72, CGPoint(x: 100, y: 300))])
        studio.importStill(try Self.write(poster.image, named: "First", in: folder))
        let first = try #require(studio.clip)

        // A new working grade.
        await studio.suggestProtectionAreas()?.value
        let graded = try #require(studio.currentProtectionSuggestions.first)
        studio.edit { $0.exposureEV = 0.5 }
        studio.commitDraft()
        #expect(studio.protectionSuggestions == nil && studio.currentProtectionSuggestions.isEmpty)
        #expect(studio.protectionSuggestionNotice == Studio.staleSuggestionNotice)
        #expect(studio.checkedProtectionSuggestion(graded.id) == nil)
        #expect(throws: ContractError.self) { try studio.protectSuggestedArea(graded.bounds, suggestion: graded) }
        #expect(studio.recipe?.appearanceLocks.isEmpty == true)

        // A different source between suggestion and accept.
        await studio.suggestProtectionAreas()?.value
        #expect(studio.protectionSuggestionNotice == nil)
        let replaced = try #require(studio.currentProtectionSuggestions.first)
        let other = try Self.picture(width: 640, height: 480, text: [("OTHER", 72, CGPoint(x: 200, y: 120))])
        studio.importStill(try Self.write(other.image, named: "Second", in: folder))
        let second = try #require(studio.clip)
        #expect(second.id != first.id && studio.asset?.sha256 != nil)
        #expect(studio.protectionSuggestions == nil)
        #expect(studio.protectionSuggestionNotice == Studio.staleSuggestionNotice)
        studio.selectClip(first.id)
        #expect(studio.currentProtectionSuggestions.isEmpty && studio.checkedProtectionSuggestion(replaced.id) == nil)

        // A change while Vision is still running.
        let running = try #require(studio.suggestProtectionAreas())
        studio.selectClip(second.id)
        await running.value
        #expect(studio.protectionSuggestionRun == nil && studio.protectionSuggestions == nil)
        #expect(studio.protectionSuggestionNotice == Studio.staleSuggestionNotice)

        // Each part of the binding counts.
        await studio.suggestProtectionAreas()?.value
        let binding = try #require(studio.protectionSuggestionBinding)
        let item = try #require(studio.currentProtectionSuggestions.first)
        #expect(studio.checkedProtectionSuggestion(item.id) == item)
        let changes = [
            ProtectionSuggestionBinding(projectID: UUID(), clipID: binding.clipID, sourceDigest: binding.sourceDigest,
                                        workingGradeID: binding.workingGradeID),
            ProtectionSuggestionBinding(projectID: binding.projectID, clipID: UUID(), sourceDigest: binding.sourceDigest,
                                        workingGradeID: binding.workingGradeID),
            ProtectionSuggestionBinding(projectID: binding.projectID, clipID: binding.clipID,
                                        sourceDigest: String(repeating: "0", count: 64), workingGradeID: binding.workingGradeID),
            ProtectionSuggestionBinding(projectID: binding.projectID, clipID: binding.clipID, sourceDigest: binding.sourceDigest,
                                        workingGradeID: UUID())
        ]
        for stale in changes {
            studio.protectionSuggestionNotice = nil
            studio.protectionSuggestions = ProtectionSuggestionSet(binding: stale, items: [item])
            #expect(studio.currentProtectionSuggestions.isEmpty)
            #expect(studio.checkedProtectionSuggestion(item.id) == nil)
            #expect(studio.protectionSuggestions == nil)
            #expect(studio.protectionSuggestionNotice == Studio.staleSuggestionNotice)
        }
        #expect(studio.recipe?.appearanceLocks.isEmpty == true)
    }

    // MARK: Helpers

    private func makeRoot() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Draws dark text on a light background. Positions are text baselines in Core Graphics
    /// coordinates; the returned glyph rectangles are top-left source pixels.
    static func picture(width: Int, height: Int,
                        text: [(String, CGFloat, CGPoint)]) throws -> (image: CGImage, glyphs: [CGRect]) {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.86, green: 0.83, blue: 0.76, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var glyphs: [CGRect] = []
        for (string, size, origin) in text {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
            let attributes = [kCTFontAttributeName: font,
                              kCTForegroundColorAttributeName: CGColor(srgbRed: 0.06, green: 0.07, blue: 0.12, alpha: 1)]
                as [CFString: Any] as CFDictionary
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attributes))
            context.textPosition = .zero
            let bounds = CTLineGetImageBounds(line, context).offsetBy(dx: origin.x, dy: origin.y)
            context.textPosition = origin
            CTLineDraw(line, context)
            glyphs.append(CGRect(x: bounds.minX, y: CGFloat(height) - bounds.maxY, width: bounds.width, height: bounds.height))
        }
        return (try #require(context.makeImage()), glyphs)
    }

    static func write(_ image: CGImage, named name: String, in folder: URL) throws -> URL {
        let data = try bytes(image)
        let rgba = data.map { Float($0) / 255 }
        let url = folder.appendingPathComponent(name + ".png")
        try StillMedia.encode(rgba, width: image.width, height: image.height, preset: .png).write(to: url)
        return url
    }

    /// Opaque sRGB bytes, four per pixel, top row first.
    static func bytes(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }
}
