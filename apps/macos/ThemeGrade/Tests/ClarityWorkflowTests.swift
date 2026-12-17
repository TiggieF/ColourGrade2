import AppKit
import Foundation
import SwiftUI
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N21-T06 and T07: Make Clearer from the button to the exported file.
@MainActor
@Suite(.serialized) struct ClarityWorkflowTests {
    private nonisolated static let width = 320, height = 224

    private func withStudio(_ run: (Studio, URL) async throws -> Void) async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.createProject("Clarity")
        studio.importStill(try photo("Photo", in: root))
        try #require(studio.photo != nil && studio.error == nil, Comment(rawValue: studio.error ?? ""))
        try await run(studio, root)
    }

    /// Blocks with edges about 1.2 pixels soft. Made once for each seed, because an unoptimised build is slow at it.
    private func photo(_ name: String, in root: URL, seed: Int = 7) throws -> URL {
        let data = try Self.photos[seed] ?? Self.softBlocks(seed)
        Self.photos[seed] = data
        let url = root.appending(path: name + ".png")
        try data.write(to: url)
        return url
    }

    private static var photos: [Int: Data] = [:]

    private static func softBlocks(_ seed: Int) throws -> Data {
        let (w, h) = (width, height), line = (-5...5).map { exp(-Double($0 * $0) / 2.88) }, total = line.reduce(0, +)
        var plane = (0..<w * h).map { 0.06 + 0.06 * Double((($0 % w) / 23 * seed + ($0 / w) / 19 * 13) % 11) }
        for across in [true, false] {
            let before = plane
            before.withUnsafeBufferPointer { source in
                for y in 0..<h {
                    for x in 0..<w {
                        var sum = 0.0
                        for k in 0..<11 {
                            let place = across ? y * w + min(w - 1, max(0, x + k - 5)) : min(h - 1, max(0, y + k - 5)) * w + x
                            sum += source[place] * line[k]
                        }
                        plane[y * w + x] = sum / total
                    }
                }
            }
        }
        let pixels = plane.flatMap { value -> [Float] in
            let v = Float(1.055 * pow(value, 1 / 2.4) - 0.055)
            return [v, v * 0.92, v * 0.8, 1]
        }
        return try StillMedia.encode(pixels, width: w, height: h, preset: .png)
    }

    private func shown(_ studio: Studio) throws -> [UInt8] {
        let image = try #require(studio.resultImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    private func close(_ file: [Float], _ bytes: [UInt8]) -> Bool {
        file.count == bytes.count && zip(file, bytes).enumerated().allSatisfy { $0.offset % 4 == 3 || abs(Double($0.element.0) * 255 - Double($0.element.1)) <= 0.6 }
    }

    @Test func makeClearerSavesOneVersionThatUndoResetAndRemoveTakeBack() async throws {
        try await withStudio { studio, _ in
            let state = try #require(studio.coordinator), clip = try #require(studio.clip)
            let original = try shown(studio), digest = try #require(studio.workingVersion).recipeDigest
            #expect(studio.visibleDetail == nil && studio.clarityUnavailableReason == nil)
            let task = try #require(studio.makeClearer(hasFace: { @Sendable _ in false }))
            // Nothing is saved while it measures, and a second press does nothing.
            #expect(studio.clarityUnavailableReason != nil && studio.versions.count == 1)
            await task.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let detail = try #require(studio.recipe?.detail)
            #expect(detail.sharpness == 1 && detail.texture == 0.5 && (0.8...1.6).contains(detail.blur) && detail.edge == Self.width)
            #expect(studio.versions.count == 2 && studio.workingVersion?.label == "Make Clearer" && studio.clarityNotice == nil)
            #expect(studio.recipe?.globalOps == .identity && studio.clip?.acceptedGradeID != studio.clip?.workingGradeID)
            let clear = try shown(studio)
            #expect(clear != original)

            studio.history(redo: false)
            #expect(try shown(studio) == original && studio.workingVersion?.recipeDigest == digest && studio.visibleDetail == nil)
            studio.history(redo: true)
            #expect(try shown(studio) == clear && studio.recipe?.detail == detail)

            // A slider shows at once and saves once, when it is let go.
            let saved = studio.versions.count
            for value in [0.4, 0.2, 0.0] { studio.setDetail(\.texture, value) }
            let moved = try shown(studio)
            #expect(moved != clear && studio.versions.count == saved && studio.visibleDetail?.texture == 0)
            studio.commitDraft(label: "Texture")
            #expect(try shown(studio) == moved)
            #expect(studio.versions.count == saved + 1 && studio.workingVersion?.label == "Texture")
            // Both at zero is the original picture.
            studio.setDetail(\.sharpness, 0)
            studio.commitDraft(label: "Sharpness")
            #expect(try shown(studio) == original)

            studio.removeClarity()
            #expect(studio.workingVersion?.label == "Remove Clarity" && studio.workingVersion?.recipeDigest == digest)
            await studio.makeClearer(hasFace: { _ in false })?.value
            studio.edit { $0.exposureEV = 0.5 }
            studio.commitDraft(label: "Exposure")
            #expect(studio.recipe?.detail == detail && studio.recipe?.globalOps.exposureEV == 0.5)
            studio.reset()
            #expect(studio.recipe?.detail == nil && studio.workingVersion?.recipeDigest == digest)
            #expect(try shown(studio) == original)
            #expect(try state.grades(clipID: clip.id).count == studio.versions.count)
            try state.verifyIntegrity()
        }
    }

    @Test func facesStartWithLessTextureAndAnotherPhotoStopsTheMeasurement() async throws {
        try await withStudio { studio, root in
            let first = try #require(studio.clip?.id)
            studio.importStill(try photo("Second", in: root, seed: 5))
            let second = try #require(studio.clip?.id)
            try #require(second != first)
            let stopped = try #require(studio.makeClearer(hasFace: { @Sendable _ in false }))
            studio.selectClip(first)
            await stopped.value
            #expect(studio.clarityRun == nil && studio.recipe?.detail == nil && studio.versions.count == 1 && studio.error == nil)
            studio.selectClip(second)
            #expect(studio.recipe?.detail == nil && studio.versions.count == 1)
            await studio.makeClearer(hasFace: { _ in true })?.value
            #expect(studio.recipe?.detail?.texture == 0.2 && studio.clarityNotice?.contains("face") == true)
            studio.selectClip(first)
            #expect(studio.clarityNotice == nil)
            // When the search for faces fails, the gentler start is used.
            await studio.makeClearer(hasFace: { _ in throw ContractError.invalid("No answer") })?.value
            #expect(studio.recipe?.detail?.texture == 0.2 && studio.error == nil)
        }
        #expect(try !Studio.showsFace(StillMedia.displayImage([Float](repeating: 0.5, count: 64 * 64 * 4), width: 64, height: 64)))
    }

    @Test func aProtectedPlaceKeepsItsPixels() async throws {
        try await withStudio { studio, _ in
            let state = try #require(studio.coordinator)
            try studio.protectStillRegion(StillReferenceRectangle(250_000, 0, 600_000, 700_000), subject: .skin)
            let before = try shown(studio)
            await studio.makeClearer(hasFace: { _ in false })?.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let after = try shown(studio)
            func same(_ columns: Range<Int>, _ rows: Range<Int>) -> Bool {
                rows.allSatisfy { y in columns.allSatisfy { x in (0..<3).allSatisfy { after[4 * (y * Self.width + x) + $0] == before[4 * (y * Self.width + x) + $0] } } }
            }
            #expect(same(82..<190, 0..<154) && !same(210..<320, 0..<224))

            // Protecting a place that is already clearer keeps it clearer when Clarity is taken off.
            try studio.protectStillRegion(StillReferenceRectangle(700_000, 200_000, 950_000, 800_000), subject: .brand)
            let clear = try shown(studio)
            studio.removeClarity()
            let plain = try shown(studio)
            var moved = 0
            for y in 50..<174 { for x in 228..<300 { for c in 0..<3 where plain[4 * (y * Self.width + x) + c] != clear[4 * (y * Self.width + x) + c] { moved += 1 } } }
            #expect(moved == 0)
            try state.verifyIntegrity()
        }
    }

    @Test func reopeningExportingMatchingAndCopyingBehave() async throws {
        try await withStudio { studio, root in
            let first = try #require(studio.clip?.id)
            await studio.makeClearer(hasFace: { _ in false })?.value
            let detail = try #require(studio.recipe?.detail), clear = try shown(studio)

            let again = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
            #expect(try shown(again) == clear && again.recipe?.detail == detail)

            studio.exportStill(.png, to: root.appending(path: "Out.png"))
            await studio.nativeExport?.task.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            #expect(try close(StillMedia.open(root.appending(path: "Out.png")).rgba, clear))
            let folder = root.appending(path: "Exports", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await studio.exportPhotos([first], to: folder, format: .png)?.finished()
            #expect(try close(StillMedia.open(folder.appending(path: "Photo-graded.png")).rgba, clear))

            // A .cube can't hold it, and the message says how to go on.
            let cube = root.appending(path: "Look.cube")
            studio.exportLUT(to: cube)
            #expect(studio.error?.contains("Clarity") == true && !FileManager.default.fileExists(atPath: cube.path))
            studio.error = nil

            // A match changes the colours and leaves the clearer photo as it is.
            studio.facets = [.exposure]
            studio.importStill(try photo("Target", in: root, seed: 3), asReference: true)
            studio.fitSelectedReference(run: { _, payload, _ in
                #expect(payload["base_recipe"]?["detail"] != nil)
                return try matchReply(OpsV1(exposureEV: 0.5))
            })
            while let task = studio.analysis?.task { await task.value }
            studio.keepMatch()
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            #expect(studio.recipe?.detail == detail && studio.recipe?.globalOps.exposureEV == 0.5 * studio.strength)

            // Sharpening belongs to the photo it was measured on, so a copied grade leaves it out.
            studio.copyGrade()
            studio.importStill(try photo("Second", in: root, seed: 5))
            studio.pasteGrade()
            #expect(studio.error == nil && studio.recipe?.detail == nil && studio.recipe?.globalOps.exposureEV == 0.5 * studio.strength)
            try #require(studio.coordinator).verifyIntegrity()
        }
    }

    /// Set CLARITY_RENDER_DIR to keep the pictures.
    @Test func everyControlHasItsOwnName() async throws {
        try await withStudio { studio, _ in
            let start = try await draw("1-start", ClaritySection(studio: studio))
            #expect(start == ["Make Clearer"], "\(start)")
            await studio.makeClearer(hasFace: { _ in true })?.value
            let on = try await draw("2-on", ClaritySection(studio: studio))
            for name in ["Remove", "Sharpness", "Texture"] { #expect(on.contains(name), "\(name) is missing: \(on)") }
            #expect(!on.contains("") && Set(on).count == on.count, "\(on)")
        }
    }

    private func draw(_ name: String, _ view: some View) async throws -> [String] {
        let voiceOver = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if NSApplication.shared.responds(to: voiceOver) {
            NSApplication.shared.perform(voiceOver, with: NSNumber(value: true), with: "AXEnhancedUserInterface" as NSString)
        }
        let host = NSHostingView(rootView: VStack(alignment: .leading, spacing: 15) { view }.padding(16)
            .environment(WorkspaceUI()).background(Desk.panel))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 330, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        for _ in 0..<6 {
            window.setContentSize(CGSize(width: 330, height: host.fittingSize.height))
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        if let folder = ProcessInfo.processInfo.environment["CLARITY_RENDER_DIR"] {
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appending(path: name + ".png"))
        }
        let names = PhotoAreaWorkflowTests.controls(in: host).map(\.name)
        window.contentView = nil
        window.close()
        return names
    }
}
