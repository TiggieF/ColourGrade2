import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
@testable import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

/// N13: video timecode, protected areas on the photo and export settings.
/// Video warmth, tint and contrast are in `DraftRecoveryTests`; video thumbnails in `MediaThumbnailTests`.
@MainActor
struct ParityAndExportTests {
    // MARK: - N13-T01

    private func index(count: Int, duration: (Int64, Int32), start: Int64 = 0) throws -> VideoFrameIndex {
        let (ticks, scale) = duration
        return VideoFrameIndex(samples: try (0..<count).map { n in
            VideoFrameSample(sampleIndex: n, pts: try RationalTime(ticks: start + Int64(n) * ticks, timescale: scale),
                             duration: try RationalTime(ticks: ticks, timescale: scale),
                             decodeSampleReference: n, isSyncSample: n == 0)
        })
    }

    @Test func timecodeCountsFramesAt24_25_2997And60() throws {
        // 24 fps, just over an hour: the last frame is four frames past one hour.
        let film = try index(count: 24 * 3600 + 5, duration: (1000, 24000))
        #expect(VideoTimecode.nominalRate(film) == 24)
        #expect(VideoTimecode.label(at: 0, in: film) == "00:00:00:00")
        #expect(VideoTimecode.label(at: 23, in: film) == "00:00:00:23")
        #expect(VideoTimecode.label(at: 24, in: film) == "00:00:01:00")
        #expect(VideoTimecode.label(at: 24 * 3600 + 4, in: film) == "01:00:00:04")
        #expect(VideoTimecode.label(at: 24 * 3600 + 5, in: film) == nil)

        let pal = try index(count: 250, duration: (1, 25))
        #expect(VideoTimecode.nominalRate(pal) == 25)
        #expect(VideoTimecode.label(at: 24, in: pal) == "00:00:00:24")
        #expect(VideoTimecode.label(at: 249, in: pal) == "00:00:09:24")

        // 29.97 counts in 30s and keeps to the clock: no two frames share a label.
        let ntsc = try index(count: 1800, duration: (1001, 30000))
        #expect(VideoTimecode.nominalRate(ntsc) == 30)
        #expect(VideoTimecode.label(at: 29, in: ntsc) == "00:00:00:29")
        #expect(VideoTimecode.label(at: 30, in: ntsc) == "00:00:01:00")
        #expect(VideoTimecode.label(at: 1798, in: ntsc) == "00:00:59:29")
        #expect(VideoTimecode.label(at: 1799, in: ntsc) == "00:01:00:00")
        let labels = (0..<1800).compactMap { VideoTimecode.label(at: $0, in: ntsc, rate: 30) }
        #expect(Set(labels).count == 1800)

        let fast = try index(count: 120, duration: (10, 600))
        #expect(VideoTimecode.nominalRate(fast) == 60)
        #expect(VideoTimecode.label(at: 59, in: fast) == "00:00:00:59")
        #expect(VideoTimecode.label(at: 119, in: fast) == "00:00:01:59")
        #expect(VideoTimecode.nominalRate(try index(count: 10, duration: (1001, 60000))) == 60)
    }

    @Test func timecodeStartsAtTheClipsFirstFrameAndCoversVariableRate() throws {
        // A clip whose first frame sits at one hour still starts at zero.
        let late = try index(count: 48, duration: (1, 24), start: 24 * 3600)
        #expect(VideoTimecode.label(at: 0, in: late) == "00:00:00:00")
        #expect(VideoTimecode.label(at: 47, in: late) == "00:00:01:23")

        // Mostly 30 fps with a few 60 fps frames: counted at 30, every frame labelled.
        var samples: [VideoFrameSample] = []
        var elapsed: Int64 = 0  // in sixtieths of a second
        for n in 0..<40 {
            let step: Int64 = n % 8 == 7 ? 1 : 2
            samples.append(VideoFrameSample(sampleIndex: n, pts: try RationalTime(ticks: elapsed, timescale: 60),
                                            duration: try RationalTime(ticks: step, timescale: 60),
                                            decodeSampleReference: n, isSyncSample: n == 0))
            elapsed += step
        }
        let variable = VideoFrameIndex(samples: samples)
        #expect(variable.isVariableFrameRate && VideoTimecode.nominalRate(variable) == 30)
        #expect((0..<40).allSatisfy { VideoTimecode.label(at: $0, in: variable) != nil })
        #expect(VideoTimecode.label(at: 8, in: variable) == "00:00:00:07")
    }

    // MARK: - N13-T04

    @Test func aDragOnTheViewerBecomesTheMatchingSourceBox() throws {
        // A 2:1 photo in a 400 × 300 viewer sits 200 points tall with 50 points above and below.
        let viewport = MaskViewRect(x: 0, y: 0, width: 400, height: 300)
        let mapping = try MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: 200, orientedSourceHeight: 100)
        let box = StillReferenceRectangle.dragged(from: MaskPoint(x: 100, y: 100), to: MaskPoint(x: 300, y: 200),
                                                  using: mapping)
        #expect(box == StillReferenceRectangle(250_000, 250_000, 750_000, 750_000))
        // Dragging up and to the left gives the same box.
        #expect(StillReferenceRectangle.dragged(from: MaskPoint(x: 300, y: 200), to: MaskPoint(x: 100, y: 100),
                                                using: mapping) == box)
        // A drag that leaves the photo stops at its edge; one that starts outside it draws nothing.
        #expect(StillReferenceRectangle.dragged(from: MaskPoint(x: 200, y: 150), to: MaskPoint(x: 900, y: 900),
                                                using: mapping) == StillReferenceRectangle(500_000, 500_000, 1_000_000, 1_000_000))
        #expect(StillReferenceRectangle.dragged(from: MaskPoint(x: 200, y: 20), to: MaskPoint(x: 300, y: 200),
                                                using: mapping) == nil)
        // The rectangle drawn while dragging is held inside the photo too.
        let drawn = ProtectedAreasOnPhoto.visible(from: CGPoint(x: 200, y: 150), to: CGPoint(x: 900, y: 10),
                                                  in: mapping.displayBounds)
        #expect(drawn == CGRect(x: 200, y: 50, width: 200, height: 100))
    }

    @Test func protectedAreasAreOutlinedWhereTheyWereDrawn() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let studio = Studio(root: folder.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.importStill(try photo("Areas", in: folder))
        let drawn = [StillReferenceRectangle(100_000, 200_000, 400_000, 600_000),
                     StillReferenceRectangle(550_000, 100_000, 900_000, 850_000)]
        try studio.protectStillRegion(drawn[0], subject: .skin)
        try studio.protectStillRegion(drawn[1], subject: .brand)
        let areas = studio.protectedAreasOnPhoto
        #expect(areas.map(\.number) == [1, 2] && areas.map(\.label) == ["Skin tones", "Brand colour"])
        // The outline comes from the saved mask's raster, so it may grow by up to one raster cell.
        for (area, box) in zip(areas, drawn) {
            let cell = 1_000_000 / 48 + 1
            for (shown, wanted) in zip(area.box.boundsPPM, box.boundsPPM) { #expect(abs(shown - wanted) <= cell) }
        }
        // A photo without protected areas shows none; removing one removes its outline.
        try studio.removeStillProtection(areas[0].id)
        #expect(studio.protectedAreasOnPhoto.map(\.label) == ["Brand colour"])
        #expect(studio.protectedAreasOnPhoto.first?.number == 1)
    }

    // MARK: - N13-T05

    @Test func jpegQualityIsUsedAndRecordedAndExportAgainNeverReplacesAFile() async throws {
        _ = try await NativeCapabilities.current()
        let folder = try makeRoot()
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferences = try #require(UserDefaults(suiteName: "ThemeGradeTests-\(UUID().uuidString)"))
        let studio = Studio(root: folder.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        studio.exportPreferences = preferences
        studio.importStill(try photo("Detail", in: folder))
        let state = try #require(studio.coordinator)
        #expect(studio.jpegExportQuality == 0.95)

        func export(_ preset: StillExportPreset, to name: String) async throws -> (URL, Double?) {
            let target = folder.appending(path: name)
            studio.exportStill(preset, to: target)
            let ticket = try #require(studio.nativeExport?.ticket)
            await studio.nativeExport?.task.value
            #expect(try state.jobState(ticket) == .succeeded, Comment(rawValue: studio.error ?? ""))
            // The snapshot names its encoding settings by digest; the quality is recorded there.
            let snapshot = try #require(try JSONSerialization.jsonObject(with: state.jobInput(ticket)) as? [String: Any])
            let digest = try #require(snapshot["encoding_settings_digest"] as? String)
            let settings = try #require(try JSONSerialization.jsonObject(with: state.artifact(digest: digest)) as? [String: Any])
            #expect(settings.keys.contains("image_quality"))
            return (target, settings["image_quality"] as? Double)
        }
        preferences.set(0.8, forKey: Preference.jpegQuality)
        let (low, lowQuality) = try await export(.jpeg, to: "Low.jpg")
        preferences.set(0.95, forKey: Preference.jpegQuality)
        let (high, highQuality) = try await export(.jpeg, to: "High.jpg")
        let (_, pngQuality) = try await export(.png, to: "Lossless.png")
        #expect(lowQuality == 0.8 && highQuality == 0.95 && pngQuality == nil)
        let lowSize = try #require(try FileManager.default.attributesOfItem(atPath: low.path)[.size] as? Int)
        let highSize = try #require(try FileManager.default.attributesOfItem(atPath: high.path)[.size] as? Int)
        #expect(lowSize < highSize)
        // Out-of-range settings are held to 50–100% in whole percent.
        preferences.set(0.123, forKey: Preference.jpegQuality)
        #expect(studio.jpegExportQuality == 0.5)
        preferences.set(0.876, forKey: Preference.jpegQuality)
        #expect(studio.jpegExportQuality == 0.88)

        // Export Again: same format and folder, a new name each time, nothing replaced.
        #expect(!studio.canExportAgain)
        studio.lastStillExport = .init(preset: .jpeg, background: nil, folder: folder)
        #expect(studio.canExportAgain)
        let highBytes = try Data(contentsOf: high)
        for expected in ["Detail-graded.jpg", "Detail-graded 2.jpg"] {
            studio.exportAgain()
            await studio.nativeExport?.task.value
            #expect(FileManager.default.fileExists(atPath: folder.appending(path: expected).path),
                    Comment(rawValue: studio.error ?? expected))
        }
        #expect(try Data(contentsOf: high) == highBytes)
        let again = try StillMedia.open(Data(contentsOf: folder.appending(path: "Detail-graded 2.jpg")))
        #expect(again.width == 64 && again.height == 48)
        // A folder that has gone away can't be exported to again.
        studio.lastStillExport = .init(preset: .jpeg, background: nil, folder: folder.appending(path: "Gone"))
        #expect(!studio.canExportAgain)
    }

    // MARK: - Helpers

    private func makeRoot() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A 64 × 48 photo with fine detail, so JPEG quality changes the file size.
    private func photo(_ name: String, in root: URL) throws -> URL {
        let url = root.appending(path: name + ".png")
        var pixels: [Float] = []
        for y in 0..<48 {
            for x in 0..<64 {
                let noise = Float((x * 7919 + y * 104_729) % 97) / 97
                pixels += [0.2 + 0.6 * noise, Float(x) / 64, Float(y) / 48, 1]
            }
        }
        try StillMedia.encode(pixels, width: 64, height: 48, preset: .png).write(to: url)
        return url
    }
}
