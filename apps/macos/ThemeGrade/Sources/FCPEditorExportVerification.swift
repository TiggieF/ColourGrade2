import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeFCPXML
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum FCPEditorExportVerification {
    static func run() -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                guard arguments.count == 5 else {
                    throw ContractError.invalid("Supply a scratch directory, timecoded Rec.709/PCM fixture and reviewed Apple DTD.")
                }
                try await verify(root: URL(filePath: arguments[2]), fixture: URL(filePath: arguments[3]),
                                 dtdURL: URL(filePath: arguments[4]))
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Final Cut return verification failed: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Final Cut verification run loop exited.")
    }

    private static func verify(root: URL, fixture: URL, dtdURL: URL) async throws {
        let folder = root.resolvingSymlinksInPath().standardizedFileURL
        let library = folder.appendingPathComponent("Library")
        let source = try await VideoMedia.inspect(fixture.resolvingSymlinksInPath().standardizedFileURL)
        let dtd = try FCPXMLDTD(bytes: Data(contentsOf: dtdURL))
        guard source.frameIndex.samples.count == 12, !source.frameIndex.isVariableFrameRate,
              source.frameIndex.samples.first?.duration == (try RationalTime(ticks: 1, timescale: 24)),
              source.audio?.sampleRate == 48_000, source.audio?.channels == 1 else {
            throw ContractError.invalid("Use a 12-frame, 24 fps fixture with 48 kHz mono audio and one-hour timecode.")
        }
        let sourceParent = source.url.deletingLastPathComponent()
        let originalXML = Data("""
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10"><resources>
          <format id="r1" frameDuration="1/24s" width="\(source.orientedWidth)" height="\(source.orientedHeight)" colorSpace="1-1-1"/>
          <asset id="r2" start="3600s" duration="1/2s" hasVideo="1" format="r1" hasAudio="1" audioSources="1" audioChannels="1" audioRate="48000">
            <media-rep kind="original-media" src="\(source.url.absoluteString)"/>
          </asset>
        </resources><project name="Repeated cuts"><sequence format="r1" duration="1/3s"><spine>
          <asset-clip ref="r2" start="86401/24s" duration="1/8s" name="Shadows"/>
          <gap offset="1/8s" duration="1/24s"/>
          <asset-clip ref="r2" offset="1/6s" start="10801/3s" duration="1/6s" name="Highlights"/>
        </spine></sequence></project></fcpxml>
        """.utf8)
        let document = try FCPXMLPreflight.read(originalXML, authorizedMediaRoots: [sourceParent], validatingWith: dtd)
        let timeline = try await FCPXMLTimelineMapper.map(document)
        enum SimulatedCrash: Error { case afterRename }
        let state = try ProjectCoordinator(root: library) { checkpoint in
            if checkpoint == .afterEditorPublication { throw SimulatedCrash.afterRename }
        }
        let theme = try state.createTheme(name: "Final Cut fixture")
        let project = try state.createProject(name: "Repeated cuts", themeID: theme.id)
        _ = try state.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision, timeline: timeline)
        for (picture, exposure) in zip(timeline.spine.compactMap(\.picture), [-1.0, 1.0]) {
            let clip = try state.clip(id: picture.clipInstanceID)
            var recipe = try state.recipe(gradeID: clip.workingGradeID)
            recipe.globalOps.exposureEV = exposure
            _ = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                                            clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: recipe)
        }
        let current = try state.project(id: project.id)
        let frozen = try FrozenEditorExport(timeline: timeline, project: current, state: state,
                                            requestedHandles: RationalTime(ticks: 1, timescale: 12)) { _ in nil }
        let target = folder.appendingPathComponent("Returned timeline.fcpxmld", isDirectory: true)
        let stage = try FCPXMLReturnBundleStage(destination: target)
        defer { try? stage.discard() }
        let job = try state.beginFCPXMLReturnExport(projectID: project.id, expectedRevision: current.revision,
                                                   plan: frozen.plan, stage: stage, dependencies: frozen.dependencyDigests)
        let renderer = try ColorRenderer()
        let file = try await frozen.render(in: stage, renderer: renderer, validatingWith: dtd)
        do {
            try state.completeFCPXMLReturnExport(job, bundle: file)
            throw ContractError.invalid("Expected an interruption immediately after publishing the directory.")
        } catch SimulatedCrash.afterRename {}
        guard try state.jobState(job) == .running else {
            throw ContractError.invalid("The interrupted writer committed the job prematurely.")
        }
        let reopened = try ProjectCoordinator(root: library)
        guard try reopened.jobState(job) == .succeeded else {
            throw ContractError.invalid("The verified published bundle did not reconcile on reopen.")
        }
        let returned = try FCPXMLPreflight.read(contentsOf: target, authorizedMediaRoots: [sourceParent], validatingWith: dtd)
        let mapped = try await FCPXMLTimelineMapper.map(returned)
        let manifest = try CanonicalJSON.decode(FCPXMLReturnManifest.self, from: file.manifest)
        let cuts = manifest.occurrences
        guard mapped.spine.map(\.timelineRange) == timeline.spine.map(\.timelineRange), cuts.count == 2,
              cuts[0].binding.handles.beforeSourceLimited, cuts[1].binding.handles.afterSourceLimited,
              cuts.allSatisfy({ $0.frameCount == 6 && $0.linkedAudio?.samples == 12_000 }),
              cuts[0].replacementSHA256 != cuts[1].replacementSHA256,
              cuts[0].binding.gradeID != cuts[1].binding.gradeID,
              try VideoMedia.sourceIdentity(source.url).digest == source.sha256 else {
            throw ContractError.invalid("The published return did not preserve the independent cuts, handle limits or linked audio.")
        }
        let dark = try await firstFrameMean(target.appendingPathComponent(cuts[0].replacementMediaURL.relativePath))
        let bright = try await firstFrameMean(target.appendingPathComponent(cuts[1].replacementMediaURL.relativePath))
        guard bright > dark + 0.1 else {
            throw ContractError.invalid("Decoded replacement pixels do not reflect the separate exposure grades.")
        }
        print("Final Cut return passed: two independent ProRes cuts, six frames and 12,000 PCM samples each, exact cuts and clipped handles.")
        print("Decoded encoded-RGB means: dark \(dark), bright \(bright).")
        print("Recovered a published bundle after interruption between the directory rename and SQLite completion.")
        print(target.path)
    }

    private static func firstFrameMean(_ url: URL) async throws -> Double {
        let source = try await VideoMedia.inspect(url)
        let decoder = try await VideoMedia.openFrameSource(source)
        guard let decoded = try decoder.frame(), !decoded.rgba.isEmpty else {
            throw ContractError.invalid("The first returned ProRes frame could not be decoded.")
        }
        var sum = 0.0
        for index in stride(from: 0, to: decoded.rgba.count, by: 4) {
            sum += Double(decoded.rgba[index]) + Double(decoded.rgba[index + 1]) + Double(decoded.rgba[index + 2])
        }
        return sum / Double(decoded.rgba.count / 4 * 3)
    }
}
