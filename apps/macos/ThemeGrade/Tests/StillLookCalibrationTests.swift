import AppKit
import Foundation
import SwiftUI
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

@MainActor
struct StillLookCalibrationTests {
    @Test func calibratedPhotoKeepsPinsAndReplaysAfterPortableImport() async throws {
        _ = try await NativeCapabilities.current()
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let size = 192
        var seed = UInt64(5009)
        var source = [Float](), target = [Float]()
        for _ in 0..<(size * size) {
            seed = 6364136223846793005 &* seed &+ 1
            let level = 0.2 + Float(seed >> 48) / 100000
            source += [level, level, level, 1]
            target += [level - 0.14, level, level + 0.08, 1]
        }
        let url = root.appending(path: "Neutral.png")
        let ref = root.appending(path: "Teal.png")
        try StillMedia.encode(source, width: size, height: size, preset: .png).write(to: url)
        try StillMedia.encode(target, width: size, height: size, preset: .png).write(to: ref)
        studio.importStill(url)
        studio.importStill(ref, asReference: true)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        try studio.protectStillRegion(StillReferenceRectangle(0, 0, 350_000, 1_000_000))
        let request = try LookCalibration.capture(studio)
        let fit = try await request.fit()
        guard case let .aligned(dx, dy, _, before, after) = fit.method else {
            Issue.record("The identical composition was not recognised.")
            return
        }
        #expect(dx == 0 && dy == 0 && after < before * 0.2)
        let original = try await request.review(fit, settings: .init())
        #expect(original.cube.localContrast == nil)
        var settings = LookCalibration.Settings()
        settings.detailMode = .manual
        settings.manualDetail = .init(shadows: 0.12, midtones: 0.15, highlights: 0.08)
        let review = try await request.review(fit, settings: settings)
        #expect(review.cube.localContrast == settings.manualDetail)
        #expect(review.cube.digest != original.cube.digest)
        #expect(throws: ContractError.self) { try request.apply(original, settings: settings, studio: studio) }
        #expect(studio.recipe == request.base)
        #expect(request.base.appearanceLocks.count == 1)
        #expect(review.recipe.appearanceLocks == request.base.appearanceLocks)
        var softer = LookCalibration.Settings()
        softer.strength = 0.5
        #expect(throws: ContractError.self) { try request.apply(review, settings: softer, studio: studio) }
        #expect(try state.project(id: request.project.id).revision == request.project.revision)
        try request.apply(review, settings: settings, studio: studio)
        #expect(studio.recipe == review.recipe)
        let saved = root.appending(path: "Saved.png")
        studio.exportStill(.png, to: saved)
        await studio.nativeExport?.task.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let beforeImage = try StillMedia.open(url)
        let graded = try StillMedia.open(saved)
        let protected = (size * 80 + 26) * 4
        let outside = (size * 80 + 95) * 4
        for c in 0...2 { #expect(abs(graded.rgba[protected+c] - beforeImage.rgba[protected+c]) < 0.0001) }
        #expect(graded.rgba[outside] < beforeImage.rgba[outside] - 0.1)
        #expect(graded.rgba[outside + 2] > beforeImage.rgba[outside + 2] + 0.06)
        let bundle = root.appending(path: "Saved.themegrade")
        _ = try state.exportProjectBundle(projectID: request.project.id, to: bundle, mediaPolicy: .includeSources)
        let destination = root.appending(path: "Recipient")
        let recipient = try ProjectCoordinator(root: destination)
        let result = try recipient.importBundle(from: bundle)
        #expect(result.linkedAssetIDs.isEmpty)
        let reopened = Studio(root: destination, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        #expect(reopened.recipe == review.recipe)
        let replay = root.appending(path: "Replay.png")
        reopened.exportStill(.png, to: replay)
        await reopened.nativeExport?.task.value
        try #require(reopened.error == nil, Comment(rawValue: reopened.error ?? ""))
        #expect(try Data(contentsOf: replay) == Data(contentsOf: saved))
        try recipient.verifyIntegrity()

        let stale = try LookCalibration.capture(studio)
        let alternative = try await stale.fit(paletteOnly: true)
        let suggestion = try await stale.review(alternative, settings: softer)
        studio.removeReference()
        #expect(throws: ContractError.self) { try stale.apply(suggestion, settings: softer, studio: studio) }
        #expect(studio.recipe == review.recipe)
    }

    /// A warm subject on a cool, varied background, and the same picture with a known look.
    private func scene(_ size: Int) -> (plain: [Float], graded: [Float]) {
        var plain: [Float] = [], graded: [Float] = [], seed = UInt64(77)
        for y in 0..<size {
            for x in 0..<size {
                seed = 6364136223846793005 &* seed &+ 1
                let u = Double(x) / Double(size), v = Double(y) / Double(size), grain = Double(seed >> 48) / 65536 * 0.12
                let subject = u < 0.3 && v < 0.45
                let base = subject ? SIMD3(0.55, 0.38, 0.28) + 0.25 * v + grain
                    : SIMD3(0.12 + 0.5 * u, 0.2 + 0.45 * v, 0.3 + 0.4 * u * v) + 0.06 * sin(40 * u) * sin(30 * v) + grain
                let look = base * base * (3 - 2 * base) * 0.8 + 0.2 * base + SIMD3(-0.03, 0.01, 0.06)
                for (c, into) in [(base, true), (look, false)] {
                    let rgba = [Float(min(1, max(0, c.x))), Float(min(1, max(0, c.y))), Float(min(1, max(0, c.z))), 1]
                    if into { plain += rgba } else { graded += rgba }
                }
            }
        }
        return (plain, graded)
    }

    private func open(_ picture: (plain: [Float], graded: [Float]), _ width: Int, _ height: Int, in root: URL) throws -> Studio {
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let url = root.appending(path: "Plain.png"), reference = root.appending(path: "Graded.png")
        try StillMedia.encode(picture.plain, width: width, height: height, preset: .png).write(to: url)
        try StillMedia.encode(picture.graded, width: width, height: height, preset: .png).write(to: reference)
        studio.importStill(url)
        studio.importStill(reference, asReference: true)
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        return studio
    }

    /// N15-T04 and T06: a kept area's colours hold before the area itself is put back, and its price is the
    /// difference between two separate matches.
    @Test func keepingAnAreasColoursHoldsThemAndShowsTheRealPrice() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let size = 240, picture = scene(size)
        let studio = try open(picture, size, size, in: root)
        let without = try await LookCalibration.capture(studio).fit()
        #expect(without.areas.isEmpty)
        try studio.protectStillRegion(StillReferenceRectangle(20_000, 20_000, 260_000, 400_000))
        try studio.protectStillRegion(StillReferenceRectangle(600_000, 600_000, 950_000, 950_000))
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let request = try LookCalibration.capture(studio)
        let locks = request.base.appearanceLocks.map(\.id)
        let plain = try await request.fit()
        #expect(plain.areas.map(\.id) == locks && plain.areas.allSatisfy { $0.colours == .thisArea })

        let subject = locks[0]
        let exact = try await request.fit(keeping: [subject: .exact]), close = try await request.fit(keeping: [subject: .close])
        func after(_ fit: LookCalibration.Fit) -> Double {
            if case let .aligned(_, _, _, _, after) = fit.method { after } else { .infinity }
        }
        let price = try #require(plain.areas.first).cost, charged = try #require(exact.areas.first)
        #expect(abs(price - (after(exact) - after(plain))) < 1e-9 && abs(charged.cost - price) < 1e-9 && charged.colours == .exact)
        #expect(after(close) <= after(exact) + 0.05)

        // The subject as the table alone leaves it, without putting the protected area back.
        func moved(_ fit: LookCalibration.Fit) throws -> Double {
            let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB, globalLUT: try fit.cube.reference())
            let shown = try ColorRenderer(backend: .cpu).render(picture.plain, width: size, height: size, recipe: recipe, lut: fit.cube, viewProfile: .sRGB).rgba
            var distances: [Float] = []
            for y in 12..<90 { for x in 10..<58 {
                let i = (y * size + x) * 4
                distances.append((0..<3).reduce(0) { max($0, abs(shown[i + $1] - picture.plain[i + $1])) })
            } }
            return Double(distances.sorted()[distances.count * 95 / 100])
        }
        let free = try moved(plain), held = try moved(exact), near = try moved(close)
        #expect(free > 0.04 && held < 0.006 && near < 0.014, "\(free), \(near), \(held)")
        #expect(ProtectedAreaCosts.price(charged).hasPrefix("Keeping its colours exact everywhere costs "))
        let first = try #require(plain.areas.first)
        #expect(ProtectedAreaCosts.price(first).hasPrefix("Keeping its colours exact everywhere would cost "))
        try await drawCosts(plain.areas, studio)
        _ = try await request.review(exact, settings: .init())
    }

    /// N15-T07: none, one and several areas. Set COST_RENDER_DIR to keep the pictures.
    private func drawCosts(_ areas: [LookCalibration.AreaCost], _ studio: Studio) async throws {
        let third = LookCalibration.AreaCost(id: UUIDv7.make(), colours: .exact, cost: 0.24)
        for (name, shown, working) in [("one", Array(areas.prefix(1)), false), ("three", areas + [third], false), ("working", areas, true)] {
            let view = ProtectedAreaCosts(areas: shown, names: studio.protectionLabels,
                                          choices: .constant([third.id: .exact]), isWorking: working)
                .padding(20).background(Desk.panel).preferredColorScheme(.dark).frame(width: 884)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 884, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            for _ in 0..<6 {
                window.setContentSize(CGSize(width: 884, height: host.fittingSize.height))
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
            }
            #expect(host.fittingSize.height < 60 + CGFloat(shown.count) * 34 + 90, "\(host.fittingSize)")
            if let folder = ProcessInfo.processInfo.environment["COST_RENDER_DIR"] {
                let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: image)
                try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appending(path: "cost-\(name).png"))
            }
            window.contentView = nil
            window.close()
        }
    }
}

/// N15-T01 on a real photo, in a release build. Set THEMEGRADE_TEST_AREA_PHOTO to run it.
@MainActor
struct LookCalibrationTimingTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_AREA_PHOTO"] != nil,
                   "Speed test. Set THEMEGRADE_TEST_AREA_PHOTO to a large photo."))
    func planningAroundTwoAreasIsQuick() async throws {
        _ = try await NativeCapabilities.current()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try StillMedia.open(URL(fileURLWithPath: ProcessInfo.processInfo.environment["THEMEGRADE_TEST_AREA_PHOTO"]!), declareSRGB: true).preview()
        let graded = photo.rgba.enumerated().map { i, v in i % 4 == 3 ? v : v * v * (3 - 2 * v) * 0.7 + 0.3 * v + [0.03, 0, -0.02, 0][i % 4] * v }
        let url = root.appending(path: "Photo.png"), reference = root.appending(path: "Graded.png")
        try StillMedia.encode(photo.rgba, width: photo.width, height: photo.height, preset: .png).write(to: url)
        try StillMedia.encode(graded, width: photo.width, height: photo.height, preset: .png).write(to: reference)
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(url)
        studio.importStill(reference, asReference: true)
        try studio.protectStillRegion(StillReferenceRectangle(100_000, 500_000, 250_000, 700_000))
        try studio.protectStillRegion(StillReferenceRectangle(600_000, 600_000, 700_000, 750_000))
        let request = try LookCalibration.capture(studio), clock = ContinuousClock()
        let keeping = Dictionary(uniqueKeysWithValues: request.base.appearanceLocks.map { ($0.id, LookCalibration.AreaColours.exact) })
        var whole: [Duration] = [], fit: LookCalibration.Fit?
        for _ in 0..<20 { whole.append(try await clock.measure { fit = try await request.fit(keeping: keeping) }) }
        whole.sort()
        print("ZZ Full Look Match with two kept areas and their prices: median", whole[10], "95%", whole[18], fit?.areas.map(\.cost) as Any, fit?.method as Any)
        let task = Task { try await request.fit(keeping: keeping) }
        try await Task.sleep(for: .milliseconds(1200))
        let asked = clock.now
        task.cancel()
        _ = try? await task.value
        print("ZZ cancel took", clock.now - asked)
        #expect(clock.now - asked < .milliseconds(500))
    }
}
