import AppKit
import Foundation
import SwiftUI
import Testing
import ThemeGradeContracts
import ThemeGradeCore
@testable import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N18: grading one part of a photo, from adding an area to exporting it.
@MainActor
@Suite(.serialized) struct PhotoAreaWorkflowTests {
    private static let width = 96, height = 64

    private func withStudio(_ run: (Studio, URL) async throws -> Void) async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.findAreas = { _, size in try Self.found(size) }
        studio.createProject("Areas")
        studio.importStill(try photo("Photo", in: root))
        try #require(studio.photo != nil && studio.error == nil, Comment(rawValue: studio.error ?? ""))
        try await run(studio, root)
    }

    private func photo(_ name: String, in root: URL) throws -> URL {
        var pixels: [Float] = []
        for y in 0..<Self.height {
            for x in 0..<Self.width { pixels += [0.25 + Float(x) / 240, 0.42, 0.62 - Float(y) / 160, 1] }
        }
        let url = root.appending(path: name + ".png")
        try StillMedia.encode(pixels, width: Self.width, height: Self.height, preset: .png).write(to: url)
        return url
    }

    /// Sky in the top half, a subject in the middle and two people at its sides.
    private nonisolated static func found(_ size: MaskRasterSize) throws -> FoundAreas {
        func box(_ x: Range<Double>, _ y: Range<Double>) throws -> MaskPlane {
            try MaskPlane(size: size, samples: (0..<size.width * size.height).map { i in
                let at = ((Double(i % size.width) + 0.5) / Double(size.width), (Double(i / size.width) + 0.5) / Double(size.height))
                return x.contains(at.0) && y.contains(at.1) ? 65535 : 0
            })
        }
        return try FoundAreas(size: size, sky: box(0..<1, 0..<0.5), subject: box(0.3..<0.7, 0.4..<0.9),
                              people: [box(0.3..<0.5, 0.4..<0.9), box(0.5..<0.7, 0.4..<0.9)])
    }

    private func shown(_ studio: Studio) throws -> [UInt8] {
        let image = try #require(studio.resultImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    private func export(_ studio: Studio, to url: URL) async throws -> [Float] {
        studio.exportStill(.png, to: url)
        await studio.nativeExport?.task.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        return try StillMedia.open(url).rgba
    }

    // MARK: - N18-T01 and T02

    @Test func aFadingLineChangesOnlyItsOwnPartAndNothingIsSavedEarly() async throws {
        try await withStudio { studio, _ in
            let state = try #require(studio.coordinator), clip = try #require(studio.clip)
            let before = try shown(studio), revision = try #require(studio.project).revision
            studio.addArea(.line)
            #expect(studio.selectedArea?.name == "Fading Line" && studio.selectedArea?.isPending == true && studio.showsAreaTint)
            #expect(studio.draft == nil && studio.visibleOps == .identity)
            #expect(try state.project(id: clip.projectID).revision == revision && shown(studio) == before)

            studio.edit { $0.exposureEV = -0.5 }
            studio.edit { $0.exposureEV = -1 }
            #expect(studio.error == nil && studio.draft?.localLayers.count == 1 && studio.draft?.globalOps == .identity)
            #expect(studio.visibleOps.exposureEV == -1 && !studio.showsAreaTint && !studio.canReviewStillGrade)
            let live = try shown(studio)
            studio.commitDraft(label: "Exposure")
            #expect(studio.error == nil && studio.recipe?.localLayers.count == 1 && studio.versions.count == 2)
            #expect(studio.workingVersion?.label == "Fading Line · Exposure")
            // Letting go changes nothing on screen, and the saved picture is the previewed one.
            #expect(try shown(studio) == live && studio.canReviewStillGrade)

            // Full at the top, gone below the end of the line, never brighter on the way down at the same column.
            for x in [3, 48, 92] {
                let drop = (0..<Self.height).map { y in (0..<3).map { Int(before[4 * (y * Self.width + x) + $0]) - Int(live[4 * (y * Self.width + x) + $0]) } }
                #expect(drop[2].allSatisfy { $0 > 12 })
                for y in 37..<Self.height { #expect(drop[y] == [0, 0, 0]) }
                let green = drop.map { $0[1] }
                #expect(zip(green, green.dropFirst()).allSatisfy { $0 >= $1 })
            }
            #expect(try state.grades(clipID: clip.id).count == 2)
            try state.verifyIntegrity()
        }
    }

    // MARK: - N18-T05

    @Test func anAreaCanBeUndoneMovedReopenedAndExported() async throws {
        try await withStudio { studio, root in
            let original = try shown(studio)
            studio.addArea(.oval)
            studio.edit { $0.warmth = 0.6 }
            studio.commitDraft(label: "Warmth")
            let warm = try shown(studio), id = try #require(studio.selectedAreaID)
            try #require(warm != original)
            studio.history(redo: false)
            #expect(try shown(studio) == original && studio.selectedAreaID == nil && studio.areaItems.isEmpty)
            studio.history(redo: true)
            #expect(try shown(studio) == warm && studio.areaItems.map(\.name) == ["Oval"])

            // Moving shows at once, saves once, and keeps the adjustments.
            studio.selectArea(id)
            let digest = try #require(studio.recipe?.localLayers.first?.maskRevisionDigest), versions = studio.versions.count
            for step in [0.35, 0.3, 0.25] { studio.reshapeArea { $0.start = MaskPoint(x: step, y: 0.4); $0.end = MaskPoint(x: step + 0.2, y: 0.7) } }
            let moving = try shown(studio)
            #expect(moving != warm && studio.versions.count == versions && !studio.canReviewStillGrade)
            studio.commitAreaShape()
            #expect(studio.error == nil && studio.versions.count == versions + 1 && studio.workingVersion?.label == "Oval · Shape")
            #expect(try shown(studio) == moving && studio.recipe?.localLayers.first?.ops.warmth == 0.6)
            #expect(studio.recipe?.localLayers.first?.maskRevisionDigest != digest)
            // Moving away and back again saves nothing.
            studio.reshapeArea { $0.softness = 0.9 }
            studio.reshapeArea { $0.softness = 0.5 }
            studio.commitAreaShape()
            #expect(studio.versions.count == versions + 1)
            #expect(try shown(studio) == moving)

            // Another session sees the same picture, and can still move the area.
            let again = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
            #expect(try shown(again) == moving && again.areaItems.map(\.name) == ["Oval"])
            again.selectArea(id)
            #expect(again.shownArea?.area?.start == MaskPoint(x: 0.25, y: 0.4) && again.canReshapeArea)

            let file = try await export(studio, to: root.appending(path: "Out.png"))
            for (i, value) in moving.enumerated() where i % 4 != 3 { #expect(abs(Double(file[i]) * 255 - Double(value)) <= 0.6) }

            // A project backup carries the area and how it was made.
            let state = try #require(studio.coordinator), project = try #require(studio.project)
            let bundle = root.appending(path: "Areas.themegrade")
            _ = try state.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)
            let other = Studio(root: root.appending(path: "Other"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
            let restored = try #require(other.coordinator).importBundle(from: bundle)
            other.refreshLibrary()
            other.selectProject(try #require(restored.projectID))
            #expect(try shown(other) == moving, Comment(rawValue: other.error ?? ""))
            other.selectArea(other.areaItems.first?.id)
            #expect(other.shownArea?.area == again.shownArea?.area)
            try state.verifyIntegrity()
        }
    }

    @Test func aProtectedPartKeepsItsLook() async throws {
        try await withStudio { studio, _ in
            let state = try #require(studio.coordinator)
            try studio.protectStillRegion(StillReferenceRectangle(250_000, 0, 600_000, 700_000), subject: .skin)
            let before = try shown(studio)
            studio.addArea(.line)
            studio.edit { $0.exposureEV = -1.5 }
            let live = try shown(studio)
            studio.commitDraft(label: "Exposure")
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let after = try shown(studio)
            #expect(after == live && after != before)
            for y in 0..<44 { for x in 25..<57 { for c in 0..<3 { #expect(after[4 * (y * Self.width + x) + c] == before[4 * (y * Self.width + x) + c]) } } }

            // Protecting a part an area already changed keeps both as they are until the protection goes.
            try studio.protectStillRegion(StillReferenceRectangle(700_000, 0, 950_000, 300_000), subject: .brand)
            studio.selectArea(studio.areaItems.first?.id)
            #expect(studio.areaTouchesProtection && !studio.canReshapeArea)
            let versions = studio.versions.count
            studio.edit { $0.exposureEV = 1 }
            #expect(studio.draft == nil && studio.error == nil)
            studio.removeArea(try #require(studio.areaItems.first?.id))
            #expect(studio.versions.count == versions && studio.areaNotice == Studio.protectedAreaNotice)
            try studio.removeStillProtection(try #require(studio.recipe?.appearanceLocks.last?.id))
            studio.selectArea(studio.areaItems.first?.id)
            studio.edit { $0.exposureEV = -0.5 }
            studio.commitDraft(label: "Exposure")
            #expect(studio.error == nil && studio.recipe?.localLayers.first?.ops.exposureEV == -0.5)
            try state.verifyIntegrity()
        }
    }

    // MARK: - N18-T03 and T04, the app's side

    @Test func foundPartsAreOfferedOnlyWhenThePhotoHasThem() async throws {
        try await withStudio { studio, root in
            await studio.addArea(.sky)?.value
            #expect(studio.selectedArea?.name == "Sky" && studio.shownArea?.plane.share == 0.5)
            studio.edit { $0.saturation = 1.4 }
            studio.commitDraft(label: "Saturation")
            // The photo was searched once; a second area is immediate.
            #expect(studio.addArea(.person) == nil && studio.foundPeople == 2)
            #expect(abs((studio.shownArea?.plane.share ?? 0) - 0.2) < 0.02)
            studio.setAreaShape { $0.person = 2 }
            #expect(abs((studio.shownArea?.plane.centre?.x ?? 0) - 0.6) < 0.02)
            studio.edit { $0.exposureEV = 0.4 }
            studio.commitDraft(label: "Exposure")
            studio.addArea(.sky)
            #expect(studio.areaItems.map(\.name) == ["Sky", "Person", "Sky 2"])
            studio.setAreaShape { $0.inverted = true }
            #expect(studio.shownArea?.plane.share == 0.5 && studio.shownArea?.area?.inverted == true)
            // Choosing another row keeps the added one; Remove drops it without saving anything.
            let versions = studio.versions.count
            studio.selectArea(nil)
            #expect(studio.areaItems.count == 3)
            studio.removeArea(try #require(studio.areaItems.last?.id))
            #expect(studio.areaItems.count == 2 && studio.versions.count == versions)

            // A line can keep to the sky. It stops at the horizon.
            studio.addArea(.line)
            studio.reshapeArea { $0.end = MaskPoint(x: 0.5, y: 1) }
            studio.setAreaShape { $0.limit = .sky }
            let plane = try #require(studio.shownArea?.plane)
            #expect(plane.coverage(at: MaskPoint(x: 0.5, y: 0.45)) > 0.4 && plane.coverage(at: MaskPoint(x: 0.5, y: 0.55)) == 0)

            // Another photo starts clean, and says so when there is no sky.
            studio.findAreas = { _, size in FoundAreas(size: size) }
            studio.importStill(try photo("Second", in: root))
            #expect(studio.areaItems.isEmpty && studio.selectedAreaID == nil)
            for kind in [PhotoArea.Kind.sky, .subject, .person, .background] {
                await studio.addArea(kind)?.value
                #expect(studio.areaItems.isEmpty && studio.areaNotice == kind.missing)
            }
            try #require(studio.coordinator).verifyIntegrity()
        }
    }

    @Test func eachAreaHasItsOwnAdjustmentsAndReset() async throws {
        try await withStudio { studio, _ in
            studio.edit { $0.contrast = 1.2 }
            studio.commitDraft(label: "Contrast")
            studio.addArea(.oval)
            #expect(studio.visibleOps == .identity)
            studio.edit { $0.tint = 0.3 }
            studio.commitDraft(label: "Tint")
            studio.editArea { $0.opacity = 0.5 }
            studio.commitDraft(label: "Amount")
            #expect(studio.recipe?.localLayers.first?.opacity == 0.5 && studio.workingVersion?.label == "Oval · Amount")
            studio.reset()
            #expect(studio.recipe?.globalOps.contrast == 1.2 && studio.recipe?.localLayers.first?.ops == .identity)
            #expect(studio.recipe?.localLayers.first?.opacity == 1 && studio.workingVersion?.label == "Oval · Reset")
            studio.selectArea(nil)
            #expect(studio.visibleOps.contrast == 1.2)
            // Esc during a drag puts an area's slider back.
            studio.selectArea(studio.areaItems.first?.id)
            let still = try shown(studio)
            studio.edit { $0.exposureEV = 2 }
            studio.cancelDraft()
            #expect(try shown(studio) == still && studio.draft == nil)
            studio.removeArea(try #require(studio.selectedAreaID))
            #expect(studio.recipe?.localLayers.isEmpty == true && studio.workingVersion?.label == "Remove Oval")
        }
    }

    @Test func aPhotoHoldsEightAreas() async throws {
        try await withStudio { studio, _ in
            for n in 0..<8 {
                studio.addArea(n.isMultiple(of: 2) ? .line : .oval)
                studio.edit { $0.exposureEV = 0.05 }
                studio.commitDraft(label: "Exposure")
            }
            #expect(studio.error == nil && studio.recipe?.localLayers.count == 8 && Set(studio.areaItems.map(\.name)).count == 8)
            #expect(studio.addAreaUnavailableReason == "A photo can have up to 8 areas.")
            studio.addArea(.line)
            #expect(studio.areaItems.count == 8 && studio.areaNotice == studio.addAreaUnavailableReason)
        }
    }

    // MARK: - N18-T07

    private static func read(_ object: NSObject, _ name: String) -> Any? {
        object.responds(to: NSSelectorFromString(name)) ? object.value(forKey: name) : nil
    }

    static func controls(in root: NSObject) -> [(role: String, name: String)] {
        let wanted: Set<NSAccessibility.Role> = [.button, .slider, .textField, .checkBox, .popUpButton, .menuButton, .radioButton]
        var found: [(String, String)] = []
        if let role = read(root, "accessibilityRole") as? String, wanted.contains(NSAccessibility.Role(rawValue: role)) {
            let texts = [read(root, "accessibilityLabel"), read(root, "accessibilityTitle"),
                         (read(root, "accessibilityTitleUIElement") as? NSObject).flatMap { read($0, "accessibilityLabel") ?? read($0, "accessibilityValue") }]
            found.append((role, texts.compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""))
        }
        return found + (read(root, "accessibilityChildren") as? [NSObject] ?? []).flatMap { controls(in: $0) }
    }

    /// Set AREA_RENDER_DIR to keep the pictures.
    private func draw(_ name: String, width: CGFloat, height: CGFloat? = nil, _ view: some View) async throws -> [String] {
        let voiceOver = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if NSApplication.shared.responds(to: voiceOver) {
            NSApplication.shared.perform(voiceOver, with: NSNumber(value: true), with: "AXEnhancedUserInterface" as NSString)
        }
        let host = NSHostingView(rootView: view.environment(WorkspaceUI()).background(Desk.panel))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height ?? 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        for _ in 0..<6 {
            window.setContentSize(CGSize(width: width, height: height ?? host.fittingSize.height))
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let names = Self.controls(in: host).map(\.name)
        if let folder = ProcessInfo.processInfo.environment["AREA_RENDER_DIR"] {
            try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appending(path: name + ".png"))
        }
        window.contentView = nil
        window.close()
        return names
    }

    @Test func everyAreaControlHasItsOwnName() async throws {
        try await withStudio { studio, _ in
            @MainActor func panel(_ name: String) async throws -> [String] {
                let item = studio.selectedArea
                let names = try await draw(name, width: 330, VStack(alignment: .leading, spacing: 15) {
                    AreaList(studio: studio)
                    if let item { AreaShapeControls(studio: studio, item: item, showsExactPosition: true) }
                }.padding(16))
                #expect(!names.contains("") && Set(names).count == names.count, "\(name): \(names)")
                return names
            }
            #expect(try await panel("1-none").contains("Grade Whole Photo"))
            studio.addArea(.line)
            let line = try await panel("2-line")
            for name in ["Grade Fading Line", "Remove Fading Line", "Show on Photo", "Invert", "Middle Across", "Middle Down", "Fade Length", "Angle"] {
                #expect(line.contains(name), "\(name) is missing: \(line)")
            }
            studio.edit { $0.exposureEV = -1 }
            studio.commitDraft(label: "Exposure")
            await studio.addArea(.person)?.value
            #expect(try await panel("3-person").contains("Who"))
            studio.addArea(.oval)
            let oval = try await panel("4-oval")
            for name in ["Edge Softness", "Width", "Height"] { #expect(oval.contains(name), "\(name) is missing: \(oval)") }

            // Handles and tint on the photo. They are for a pointer, so the controls above stand in for VoiceOver.
            for id in studio.areaItems.map(\.id) {
                studio.selectArea(id)
                let chosen = try #require(studio.shownArea), image = try #require(studio.resultImage)
                let name = try #require(studio.selectedArea?.name)
                let handles = try await draw("5-photo-\(name)", width: 480, height: 320, ZStack {
                    Image(decorative: image, scale: 1).resizable()
                    AreaOnPhoto(studio: studio, area: chosen.area, plane: chosen.plane, imageWidth: image.width, imageHeight: image.height)
                })
                #expect(handles.isEmpty)
            }
        }
    }
}

/// N18-T06. Set THEMEGRADE_TEST_AREA_PHOTO to a photo with sky to time areas on this Mac.
@MainActor
@Suite(.serialized) struct PhotoAreaTimingTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_AREA_PHOTO"] != nil,
                   "Speed test. Set THEMEGRADE_TEST_AREA_PHOTO to a large photo."))
    func areasAreQuickOnAFullSizePhoto() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["THEMEGRADE_TEST_AREA_PHOTO"])
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .metal) })
        studio.createProject("Timing")
        await studio.startStillImport(URL(fileURLWithPath: path))?.value
        let asset = try #require(studio.asset, Comment(rawValue: studio.error ?? ""))
        let clock = ContinuousClock()
        func seconds(_ run: () throws -> Void) rethrows -> Double { try clock.measure(run) / .seconds(1) }
        func quantile(_ values: [Double], _ q: Double) -> Double { values.sorted()[Int((Double(values.count - 1) * q).rounded())] }

        let whole = (1...40).map { n in seconds { studio.edit { $0.exposureEV = -Double(n) / 400 } } }
        studio.commitDraft(label: "Exposure")
        var start = clock.now
        await studio.addArea(.sky)?.value
        let first = (clock.now - start) / .seconds(1)
        try #require(studio.selectedArea?.name == "Sky", Comment(rawValue: studio.areaNotice ?? studio.error ?? ""))
        studio.foundAreas = nil
        studio.pendingArea = nil
        start = clock.now
        await studio.addArea(.sky)?.value
        let again = (clock.now - start) / .seconds(1)

        let touch = seconds { studio.edit { $0.exposureEV = -0.01 } }
        let slides = (1...40).map { n in seconds { studio.edit { $0.exposureEV = -Double(n) / 40 } } }
        let letGo = seconds { studio.commitDraft(label: "Exposure") }
        studio.addArea(.line)
        studio.edit { $0.warmth = 0.2 }
        studio.commitDraft(label: "Warmth")
        let drags = (1...40).map { n in seconds { studio.reshapeArea { $0.end = MaskPoint(x: 0.5, y: 0.4 + Double(n) / 100) } } }
        let drop = seconds { studio.commitAreaShape() }
        #expect(studio.error == nil)
        print("AREA TIMING \(asset.width)x\(asset.height): whole photo slider median \(quantile(whole, 0.5)), find \(first), again \(again), first touch \(touch),",
              "slider median \(quantile(slides, 0.5)) p95 \(quantile(slides, 0.95)), let go \(letGo),",
              "drag median \(quantile(drags, 0.5)) p95 \(quantile(drags, 0.95)), drop \(drop)")
        #expect(again < 1 && quantile(slides, 0.95) < 0.1 && quantile(drags, 0.95) < 0.1)
    }
}
