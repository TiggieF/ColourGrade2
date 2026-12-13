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
        let dtd = try FCPXMLDTD(contentsOf: URL(fileURLWithPath: dtdPath))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let editorBundle = folder.appendingPathComponent("Cuts.fcpxmld", isDirectory: true)
        try FileManager.default.createDirectory(at: editorBundle, withIntermediateDirectories: true)
        let movie = editorBundle.appendingPathComponent("Source.mov")
        try makeMovie(ffmpeg: ffmpeg, at: movie)
        let originalMovie = try Data(contentsOf: movie)
        let audio = editorBundle.appendingPathComponent("Score.wav")
        let soundtrack = Process()
        soundtrack.executableURL = URL(fileURLWithPath: ffmpeg)
        soundtrack.arguments = ["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
                                "-t", "1", "-c:a", "pcm_s16le", audio.path]
        try soundtrack.run()
        soundtrack.waitUntilExit()
        XCTAssertEqual(soundtrack.terminationStatus, 0)
        let originalAudio = try Data(contentsOf: audio)
        let xml = Data("""
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10"><resources>
          <format id="r1" frameDuration="1/24s" width="32" height="32" colorSpace="1-1-1"/>
          <asset id="r2" start="3600s" duration="1/4s" hasVideo="1" format="r1">
            <media-rep kind="original-media" src="Source.mov"/>
          </asset>
          <asset id="r3" duration="1s" hasAudio="1" audioChannels="1" audioRate="48000">
            <media-rep kind="original-media" src="Score.wav"/>
          </asset>
        </resources><project name="Two independent cuts"><sequence format="r1" duration="5/24s"><spine>
          <asset-clip ref="r2" start="86401/24s" duration="1/12s" name="First">
            <asset-clip ref="r3" lane="-1" offset="86401/24s" start="0s" duration="1/24s" audioRole="music"/>
          </asset-clip>
          <gap offset="1/12s" duration="1/24s"/>
          <asset-clip ref="r2" offset="1/8s" start="21601/6s" duration="1/12s" name="Second"/>
        </spine></sequence></project></fcpxml>
        """.utf8)
        let editorXML = editorBundle.appendingPathComponent("Info.fcpxml")
        try xml.write(to: editorXML)
        let document = try FCPXMLPreflight.read(contentsOf: editorBundle, validatingWith: dtd)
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

        let linked = try ProjectCoordinator(root: folder.appendingPathComponent("Library"))
        let restored = try await linked.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd)
        XCTAssertEqual(restored.spine.map { $0.picture?.clipInstanceID }, [firstID, nil, lastID])
        XCTAssertEqual(restored.spine.compactMap { $0.picture?.sourceFrames }, [1..<3, 4..<6])
        XCTAssertEqual(restored.spine.map(\.timelineRange), saved.items.map(\.timelineRange))
        XCTAssertEqual(restored.spine[0].connectedAudio.first?.asset.originalMedia, .requiresRelink(original: "Score.wav"))
        let authorized = try await linked.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd,
                                                                  authorizingOriginalBundle: editorBundle)
        let stage = try FCPXMLReturnBundleStage(destination: folder.appendingPathComponent("Return.fcpxmld"))
        defer { try? stage.discard() }
        var grades = [UUID: FCPXMLReturnGrade]()
        for clip in [first, last] {
            let grade = try linked.grade(id: clip.workingGradeID)
            grades[clip.id] = try FCPXMLReturnGrade(gradeID: grade.id, recipeSHA256: grade.recipeDigest,
                                                    requestedHandles: RationalTime(ticks: 0, timescale: 1))
        }
        let plan = try FCPXMLReturnPlan(timeline: authorized, exportVersion: 1, grades: grades)
        let ticket = try linked.beginFCPXMLReturnExport(projectID: project.id, expectedRevision: project.revision + 1,
                                                       plan: plan, stage: stage)
        XCTAssertThrowsError(try linked.finishJob(ticket, output: Data("Not a published return".utf8)))
        XCTAssertNil(try linked.jobOutput(ticket))
        XCTAssertEqual(try linked.jobState(ticket), .running)
        XCTAssertEqual(try linked.finishFailedFCPXMLReturnExport(ticket, reason: "Test cleanup"), .failed)
        let originalAudioURL = audio.resolvingSymlinksInPath().standardizedFileURL
        XCTAssertEqual(authorized.spine[0].connectedAudio.first?.asset.originalMedia,
                       .authorizedLocal(original: "Score.wav", url: originalAudioURL))
        try (originalAudio + Data([0])).write(to: audio)
        do {
            _ = try await linked.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd,
                                                        authorizingOriginalBundle: editorBundle)
            XCTFail("Changed connected-audio bytes must invalidate the selected original.")
        } catch let error as PersistenceError {
            guard case .conflict = error else { throw error }
        }
        try originalAudio.write(to: audio)
        try (xml + Data("\n".utf8)).write(to: editorXML)
        do {
            _ = try await linked.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd,
                                                        authorizingOriginalBundle: editorBundle)
            XCTFail("The authorized bundle must contain the exact original XML.")
        } catch let error as PersistenceError {
            guard case .conflict = error else { throw error }
        }
        try xml.write(to: editorXML)

        let bundle = folder.appendingPathComponent("Cuts.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: bundle)
        let reopened = try ProjectCoordinator(root: folder.appendingPathComponent("Portable"))
        _ = try reopened.importBundle(from: bundle)
        XCTAssertEqual(try reopened.importedFCPXMLTimeline(projectID: project.id), saved)
        XCTAssertEqual(try reopened.artifact(digest: saved.originalXMLSHA256), xml)
        XCTAssertEqual(try reopened.clipSourceRange(clipID: last.id), timeline.spine[2].picture?.sourceRange)
        try reopened.verifyIntegrity()
        do {
            _ = try await reopened.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd)
            XCTFail("A portable project with linked originals must wait for an explicit relink.")
        } catch let error as PersistenceError {
            guard case .missing = error else { throw error }
        }

        let relocated = folder.appendingPathComponent("Verified relink.mov")
        try originalMovie.write(to: relocated)
        _ = try reopened.relinkAsset(projectID: project.id, expectedRevision: reopened.project(id: project.id).revision,
                                     assetID: first.sourceAssetID, url: relocated)
        let portable = try await reopened.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd)
        XCTAssertEqual(portable.spine.map { $0.picture?.clipInstanceID }, [firstID, nil, lastID])
        XCTAssertEqual(portable.spine.compactMap { $0.picture?.sourceFrames }, [1..<3, 4..<6])
        XCTAssertEqual(portable.document.originalXML, xml)
        guard case let .authorizedLocal(original, resolved) = portable.document.assets["r2"]?.originalMedia else {
            return XCTFail("The approved local file should replace the unresolved relative reference.")
        }
        XCTAssertEqual(original, "Source.mov")
        XCTAssertEqual(resolved.path, relocated.resolvingSymlinksInPath().path)
        try changedMovie.write(to: relocated)
        do {
            _ = try await reopened.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd)
            XCTFail("Changed source bytes must invalidate the saved timeline.")
        } catch let error as PersistenceError {
            guard case .missing = error else { throw error }
        }

        let includedBundle = folder.appendingPathComponent("Cuts with originals.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: includedBundle, mediaPolicy: .includeSources)
        let included = try ProjectCoordinator(root: folder.appendingPathComponent("Portable with originals"))
        _ = try included.importBundle(from: includedBundle)
        try FileManager.default.removeItem(at: movie)
        let managed = try await included.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd)
        XCTAssertEqual(managed.spine.map { $0.picture?.clipInstanceID }, [firstID, nil, lastID])
        XCTAssertEqual(managed.spine.compactMap { $0.picture?.sourceFrames }, [1..<3, 4..<6])
        XCTAssertEqual(managed.pictureSources["r2"]?.nativeSource?.url.lastPathComponent, ContentDigest.sha256(originalMovie))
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
