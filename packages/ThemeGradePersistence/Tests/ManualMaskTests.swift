import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence
import XCTest

final class ManualMaskTests: XCTestCase {
    func testRotatedManualMaskReopensAtItsExactVariableRateSampleAndOccurrence() throws {
        try withVideo { root, state, project, frame, original in
            let viewport = MaskViewRect(x: 0, y: 0, width: 100, height: 100)
            let receipt = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                   label: "Top left", edits: [topLeftBox], viewport: viewport)
            XCTAssertEqual(receipt.afterRevision, 3)
            let duplicate = try state.addVideoOccurrence(projectID: project.id, expectedRevision: 3, from: frame.clipID)
            let secondClip = try state.clip(id: XCTUnwrap(duplicate.clipID))
            let reopened = try ProjectCoordinator(root: root)
            let mask = try XCTUnwrap(reopened.manualMasks(projectID: project.id, frame: frame).only)
            XCTAssertEqual(mask.label, "Top left")
            XCTAssertEqual(mask.sourceRange.start, try RationalTime(ticks: 23, timescale: 1000))
            XCTAssertEqual(mask.sourceRange.end, try RationalTime(ticks: 63, timescale: 1000))
            XCTAssertEqual(mask.previewMapping.displayBounds, MaskViewRect(x: 37.5, y: 0, width: 25, height: 100))
            XCTAssertEqual(mask.previewMapping.sourcePoint(at: MaskPoint(x: 50, y: 25)), MaskPoint(x: 0.5, y: 0.25))
            XCTAssertNil(mask.previewMapping.sourcePoint(at: MaskPoint(x: 37, y: 25)))
            XCTAssertEqual(mask.plane.littleEndianBytes, Data([255, 255, 0, 0, 0, 0, 0, 0]))

            let otherFrame = frameAt(frame, clip: secondClip, index: 1, pts: frame.pts)
            XCTAssertTrue(try reopened.manualMasks(projectID: project.id, frame: otherFrame).isEmpty)
            let firstClip = try state.clip(id: frame.clipID)
            let firstFrame = frameAt(frame, clip: firstClip, index: 0, pts: try RationalTime(ticks: 3, timescale: 1000))
            XCTAssertTrue(try reopened.manualMasks(projectID: project.id, frame: firstFrame).isEmpty)
            XCTAssertThrowsError(try reopened.manualMasks(
                projectID: project.id, frame: frameAt(frame, clip: firstClip, index: 0, pts: frame.pts)))
            XCTAssertEqual(try Data(contentsOf: root.appending(path: "Fixture.mov")), original)
            try reopened.verifyIntegrity()
        }
    }

    func testPortableProjectRetainsTheExactMaskAndItsAssets() throws {
        try withVideo { root, state, project, frame, _ in
            let viewport = MaskViewRect(x: 0, y: 0, width: 100, height: 100)
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                         label: "Top left", edits: [topLeftBox], viewport: viewport)
            let saved = try XCTUnwrap(state.manualMasks(projectID: project.id, frame: frame).only)
            let bundleURL = root.appending(path: "Masked.themegrade")
            _ = try state.exportProjectBundle(projectID: project.id, to: bundleURL)
            let imported = try ProjectCoordinator(root: root.appending(path: "Imported"))
            _ = try imported.importBundle(from: bundleURL)
            let reloaded = try XCTUnwrap(imported.manualMasks(projectID: project.id, frame: frame).only)
            XCTAssertEqual(reloaded.id, saved.id)
            XCTAssertEqual(reloaded.manifestDigest, saved.manifestDigest)
            XCTAssertEqual(reloaded.previewMapping, saved.previewMapping)
            XCTAssertEqual(reloaded.plane, saved.plane)
            try imported.verifyIntegrity()
        }
    }

    func testSaveRejectsStaleRevisionMappingAndChangedSourceAndRetriesExactly() throws {
        try withVideo { root, state, project, frame, _ in
            let viewport = MaskViewRect(x: 0, y: 0, width: 100, height: 100)
            let commandID = ProjectCoordinator.newID()
            let receipt = try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                   label: "Top left", edits: [topLeftBox], viewport: viewport, commandID: commandID)
            XCTAssertEqual(try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                    label: "Top left", edits: [topLeftBox], viewport: viewport, commandID: commandID),
                           receipt)
            XCTAssertThrowsError(try state.saveManualMask(projectID: project.id, expectedRevision: 2, frame: frame,
                                                          label: "Stale", edits: [topLeftBox], viewport: viewport))
            let duplicate = try state.addVideoOccurrence(projectID: project.id, expectedRevision: 3, from: frame.clipID)
            let secondClip = try state.clip(id: XCTUnwrap(duplicate.clipID))
            let wrongMapping = ManualMaskFrame(clipID: frame.clipID, mappingID: secondClip.mappingID,
                sourceAssetID: frame.sourceAssetID, sourceMediaDigest: frame.sourceMediaDigest,
                frameIndexDigest: frame.frameIndexDigest, orientation: frame.orientation,
                orientedWidth: frame.orientedWidth, orientedHeight: frame.orientedHeight, sampleIndex: frame.sampleIndex, pts: frame.pts)
            XCTAssertThrowsError(try state.saveManualMask(projectID: project.id, expectedRevision: 4, frame: wrongMapping,
                                                          label: "Stale", edits: [topLeftBox], viewport: viewport))
            let source = root.appending(path: "Fixture.mov")
            try Data("Different video content".utf8).write(to: source)
            XCTAssertThrowsError(try state.saveManualMask(projectID: project.id, expectedRevision: 4, frame: frame,
                                                          label: "Stale", edits: [topLeftBox], viewport: viewport,
                                                          previewSourceURL: source))
            XCTAssertEqual(try state.project(id: project.id).revision, 4)
            XCTAssertEqual(try state.manualMasks(projectID: project.id, frame: frame).map(\.label), ["Top left"])
        }
    }

    private var topLeftBox: ManualMaskEdit {
        ManualMaskEdit(operation: .add,
                       shape: .box(from: MaskPoint(x: 0, y: 0), to: MaskPoint(x: 1, y: 0.25)))
    }

    private func frameAt(_ frame: ManualMaskFrame, clip: ClipRecord, index: Int, pts: RationalTime) -> ManualMaskFrame {
        ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: frame.sourceAssetID,
                        sourceMediaDigest: frame.sourceMediaDigest, frameIndexDigest: frame.frameIndexDigest,
                        orientation: frame.orientation, orientedWidth: frame.orientedWidth, orientedHeight: frame.orientedHeight,
                        sampleIndex: index, pts: pts)
    }

    private func withVideo(_ run: (URL, ProjectCoordinator, ProjectRecord, ManualMaskFrame, Data) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ThemeGradeMaskTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let state = try ProjectCoordinator(root: root)
        let theme = try state.createTheme(name: "Video")
        let project = try state.createProject(name: "VFR", themeID: theme.id)
        let url = root.appending(path: "Fixture.mov")
        let original = Data("Stable VFR coordinator fixture source".utf8)
        try original.write(to: url)
        let start = try RationalTime(ticks: 3, timescale: 1000)
        let second = try RationalTime(ticks: 23, timescale: 1000)
        let end = try RationalTime(ticks: 63, timescale: 1000)
        let index = Data("""
            {"schema_version":"1.0.0","samples":[
                {"sample_index":0,"pts":{"ticks":"3","timescale":1000},"duration":{"ticks":"1","timescale":50},
                 "decode_sample_reference":1,"is_sync_sample":true},
                {"sample_index":1,"pts":{"ticks":"23","timescale":1000},"duration":{"ticks":"1","timescale":25},
                 "decode_sample_reference":0,"is_sync_sample":false}
            ]}
            """.utf8)
        let input = VideoAssetInput(url: url, width: 1, height: 4, sourceStart: start, sourceEnd: end,
                                    frameIndex: index, codec: "h264", bitDepth: 8, orientation: 6)
        let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: 1, asset: input, recipe: identity)
        let clip = try state.clip(id: input.clipID)
        let asset = try state.asset(id: input.id)
        let frame = try ManualMaskFrame(clipID: clip.id, mappingID: clip.mappingID, sourceAssetID: asset.id,
                                       sourceMediaDigest: asset.sha256, frameIndexDigest: XCTUnwrap(asset.frameIndexDigest),
                                       orientation: 6, orientedWidth: 1, orientedHeight: 4, sampleIndex: 1, pts: second)
        try run(root, state, project, frame, original)
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
