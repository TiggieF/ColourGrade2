import Foundation
import ThemeGradeContracts
import ThemeGradeFCPXML
import XCTest
@testable import ThemeGradePersistence

final class FCPXMLProjectImportTests: XCTestCase {
    @MainActor
    func testNativeTimelineImportKeepsRepeatedCutsAndOriginalXMLAcrossPortableReplay() async throws {
        let environment = ProcessInfo.processInfo.environment
        let dtdPath = try XCTUnwrap(environment["THEMEGRADE_TEST_FCPXML_DTD"], skipping: "Reviewed Apple schema required.")
        let ffmpeg = try XCTUnwrap([environment["THEMEGRADE_FFMPEG"], "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
            .compactMap { $0 }.first(where: FileManager.default.isExecutableFile(atPath:)), skipping: "FFmpeg fixture generator required.")
        let dtd = try FCPXMLDTD(bytes: Data(contentsOf: URL(fileURLWithPath: dtdPath)))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appendingPathComponent("Source.mov")
        try makeMovie(ffmpeg: ffmpeg, at: movie)
        let originalMovie = try Data(contentsOf: movie)
        let xml = Data("""
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10"><resources>
          <format id="r1" frameDuration="1/24s" width="32" height="32" colorSpace="1-1-1"/>
          <asset id="r2" start="3600s" duration="1/4s" hasVideo="1" format="r1">
            <media-rep kind="original-media" src="\(movie.absoluteString)"/>
          </asset>
        </resources><project name="Two independent cuts"><sequence format="r1" duration="5/24s"><spine>
          <asset-clip ref="r2" start="86401/24s" duration="1/12s" name="First"/>
          <gap offset="1/12s" duration="1/24s"/>
          <asset-clip ref="r2" offset="1/8s" start="21601/6s" duration="1/12s" name="Second"/>
        </spine></sequence></project></fcpxml>
        """.utf8)
        let document = try FCPXMLPreflight.read(xml, authorizedMediaRoots: [folder], validatingWith: dtd)
        let timeline = try await FCPXMLTimelineMapper.map(document)
        enum Fault: Error { case beforeCommit }
        var failCommit = false
        let state = try ProjectCoordinator(root: folder.appendingPathComponent("Library")) { checkpoint in
            if failCommit && checkpoint == .beforeCommandCommit { throw Fault.beforeCommit }
        }
        let theme = try state.createTheme(name: "Fixture")
        let project = try state.createProject(name: "Final Cut cuts", themeID: theme.id)
        let commandID = UUIDv7.make()
        failCommit = true
        XCTAssertThrowsError(try state.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision,
                                                          timeline: timeline, commandID: commandID)) {
            XCTAssertTrue($0 is Fault)
        }
        XCTAssertNil(try state.importedFCPXMLTimeline(projectID: project.id))
        for item in timeline.spine {
            if let clipID = item.picture?.clipInstanceID { XCTAssertThrowsError(try state.clip(id: clipID)) }
        }
        XCTAssertEqual(try state.project(id: project.id).revision, project.revision)

        failCommit = false
        var changedMovie = originalMovie
        changedMovie.append(0)
        try changedMovie.write(to: movie)
        XCTAssertThrowsError(try state.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision,
                                                          timeline: timeline, commandID: commandID))
        XCTAssertNil(try state.importedFCPXMLTimeline(projectID: project.id))
        try originalMovie.write(to: movie)
        let result = try state.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision,
                                                  timeline: timeline, commandID: commandID)
        let replay = try state.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision,
                                                  timeline: timeline, commandID: commandID)
        XCTAssertEqual(result.bindings, replay.bindings)
        XCTAssertEqual(try state.project(id: project.id).revision, project.revision + 1)

        let saved = try XCTUnwrap(state.importedFCPXMLTimeline(projectID: project.id))
        XCTAssertEqual(saved.validatedDTDSHA256, dtd.sha256)
        XCTAssertEqual(saved.items.map(\.timelineRange), timeline.spine.map(\.timelineRange))
        XCTAssertNil(saved.items[1].clipInstanceID)
        XCTAssertEqual(try state.artifact(digest: saved.originalXMLSHA256), xml)
        let firstID = try XCTUnwrap(saved.items[0].clipInstanceID)
        let lastID = try XCTUnwrap(saved.items[2].clipInstanceID)
        let first = try state.clip(id: firstID)
        let last = try state.clip(id: lastID)
        XCTAssertNotEqual(first.id, last.id)
        XCTAssertNotEqual(first.workingGradeID, last.workingGradeID)
        XCTAssertEqual(first.sourceAssetID, last.sourceAssetID)
        XCTAssertEqual(first.mappingID, saved.items[0].mappingVersionID)
        XCTAssertEqual(last.mappingID, saved.items[2].mappingVersionID)
        XCTAssertEqual(try state.clipSourceRange(clipID: first.id), timeline.spine[0].picture?.sourceRange)
        XCTAssertEqual(try state.clipSourceRange(clipID: last.id), timeline.spine[2].picture?.sourceRange)
        XCTAssertEqual(try Data(contentsOf: movie), originalMovie)

        let bundle = folder.appendingPathComponent("Cuts.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: bundle)
        let reopened = try ProjectCoordinator(root: folder.appendingPathComponent("Portable"))
        _ = try reopened.importBundle(from: bundle)
        XCTAssertEqual(try reopened.importedFCPXMLTimeline(projectID: project.id), saved)
        XCTAssertEqual(try reopened.artifact(digest: saved.originalXMLSHA256), xml)
        XCTAssertEqual(try reopened.clipSourceRange(clipID: last.id), timeline.spine[2].picture?.sourceRange)
        try reopened.verifyIntegrity()
    }

    private func makeMovie(ffmpeg executable: String, at path: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=blue:s=32x32:r=24",
                             "-frames:v", "6", "-threads", "1", "-c:v", "libx264",
                             "-vf", "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709",
                             "-x264-params", "colorprim=bt709:transfer=bt709:colormatrix=bt709", "-pix_fmt", "yuv420p",
                             "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-color_range", "tv",
                             "-movflags", "+write_colr", "-timecode", "01:00:00:00", path.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
}

private func XCTUnwrap<T>(_ value: T?, skipping message: String) throws -> T {
    guard let value else { throw XCTSkip(message) }
    return value
}
